//! Original audio download integrity behavior, now evaluated before native publication.
use reqwest::header::HeaderMap;
use std::path::{Path, PathBuf};

static CONTENT_RANGE: std::sync::LazyLock<regex::Regex> =
    std::sync::LazyLock::new(|| regex::Regex::new(r"(?i)^bytes\s+(\d+)-(\d+)/(\d+)$").unwrap());

pub struct Plan {
    pub start: u64,
    pub body: Option<u64>,
    pub total: Option<u64>,
}
pub fn invalid(message: &str) -> String {
    format!("audio_download_integrity: {message}")
}
fn header<'a>(headers: &'a HeaderMap, name: &str) -> Result<Option<&'a str>, String> {
    headers
        .get(name)
        .map(|v| v.to_str().map_err(|_| invalid("invalid response header")))
        .transpose()
}
pub fn plan(status: u16, headers: &HeaderMap, existing: u64) -> Result<Plan, String> {
    // A previous finalize failure can leave a complete partial. The error body
    // describes the range failure, not media, and must never be appended.
    if status == 416 && existing > 0 {
        let range = header(headers, "content-range")?.unwrap_or("");
        if range
            .trim()
            .strip_prefix("bytes */")
            .and_then(|n| n.parse::<u64>().ok())
            == Some(existing)
        {
            return Ok(Plan {
                start: existing,
                body: Some(0),
                total: Some(existing),
            });
        }
    }
    if !matches!(status, 200 | 206) {
        return Err(invalid(&format!(
            "unexpected response status: HTTP {status}"
        )));
    }
    if let Some(content_type) = header(headers, "content-type")? {
        let kind = content_type
            .split(';')
            .next()
            .unwrap_or("")
            .trim()
            .to_ascii_lowercase();
        if !kind.is_empty()
            && !kind.starts_with("audio/")
            && !matches!(
                kind.as_str(),
                "video/mp4"
                    | "video/ogg"
                    | "video/mp2t"
                    | "video/webm"
                    | "application/download"
                    | "application/force-download"
                    | "application/mp4"
                    | "application/octet-stream"
                    | "application/ogg"
                    | "application/vnd.ms-asf"
                    | "application/x-binary"
                    | "application/x-flac"
            )
        {
            return Err(invalid("unexpected media content type"));
        }
    }
    let length = header(headers, "content-length")?
        .map(|v| {
            v.trim()
                .parse::<i64>()
                .ok()
                .filter(|n| *n >= 0)
                .map(|n| n as u64)
                .ok_or_else(|| invalid("invalid content length"))
        })
        .transpose()?;
    if status == 200 {
        return Ok(Plan {
            start: 0,
            body: length,
            total: length,
        });
    }
    let range =
        header(headers, "content-range")?.ok_or_else(|| invalid("missing content range"))?;
    let capture = CONTENT_RANGE
        .captures(range.trim())
        .ok_or_else(|| invalid("invalid content range"))?;
    let number = |i: usize| {
        capture[i]
            .parse::<i64>()
            .ok()
            .filter(|n| *n >= 0)
            .map(|n| n as u64)
            .ok_or_else(|| invalid("content range overflow"))
    };
    let (start, end, total) = (number(1)?, number(2)?, number(3)?);
    if start != existing || end < start || total <= end {
        return Err(invalid("content range mismatch"));
    }
    let size = end - start + 1;
    if length.is_some_and(|n| n != size) {
        return Err(invalid("content length mismatch"));
    }
    Ok(Plan {
        start,
        body: Some(size),
        total: Some(total),
    })
}
pub fn complete(plan: &Plan, received: u64, size: u64) -> Result<(), String> {
    if plan.body.is_some_and(|n| n != received)
        || plan.start.checked_add(received) != Some(size)
        || plan.total.is_some_and(|n| n != size)
    {
        return Err(invalid("downloaded length mismatch"));
    }
    Ok(())
}
pub fn part_path(path: &Path, task_id: &str) -> Result<PathBuf, String> {
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("invalid audio filename")?;
    if baka_core::download::JobId::parse(task_id).is_ok() {
        return Ok(path.with_file_name(format!(".{name}.{task_id}.part")));
    }
    let hash = task_id.encode_utf16().fold(0u32, |hash, code| {
        hash.wrapping_mul(31).wrapping_add(code as u32) & 0x7fffffff
    });
    Ok(path.with_file_name(format!(".{name}.{hash:016x}.part")))
}
fn starts(bytes: &[u8], signature: &[u8], offset: usize) -> bool {
    bytes.get(offset..offset.saturating_add(signature.len())) == Some(signature)
}
pub fn extension(bytes: &[u8]) -> Option<&'static str> {
    if bytes.len() < 4 {
        return None;
    }
    let id3 = bytes.starts_with(b"ID3");
    let id3_end = if id3 && bytes.len() >= 10 {
        10 + ((bytes[6] as usize & 127) << 21)
            + ((bytes[7] as usize & 127) << 14)
            + ((bytes[8] as usize & 127) << 7)
            + (bytes[9] as usize & 127)
    } else {
        0
    };
    if bytes.starts_with(b"fLaC") || (id3_end > 0 && starts(bytes, b"fLaC", id3_end)) {
        return Some("flac");
    }
    if bytes.starts_with(b"RIFF") && starts(bytes, b"WAVE", 8) {
        return Some("wav");
    }
    if bytes.starts_with(b"OggS") {
        return Some("ogg");
    }
    if [b"ftyp", b"styp", b"moof"]
        .iter()
        .any(|signature| starts(bytes, *signature, 4))
    {
        return Some("m4a");
    }
    if bytes[0] == 0x47 && (bytes.len() < 189 || bytes[188] == 0x47) {
        return Some("ts");
    }
    if bytes.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]) {
        return Some("webm");
    }
    if bytes.starts_with(&[
        0x30, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11, 0xa6, 0xd9, 0x00, 0xaa, 0x00, 0x62, 0xce,
        0x6c,
    ]) {
        return Some("wma");
    }
    if id3
        || (bytes[0] == 255
            && bytes[1] & 0xe0 == 0xe0
            && bytes[1] & 0x18 != 0x08
            && bytes[1] & 6 != 0)
    {
        return Some("mp3");
    }
    if bytes.starts_with(b"ADIF") || (bytes[0] == 255 && bytes[1] & 0xf6 == 0xf0) {
        return Some("aac");
    }
    None
}
fn family(extension: &str) -> &str {
    match extension {
        "mflac" => "flac",
        "mgg" | "opus" => "ogg",
        "mmp4" | "m4s" | "mp4" | "m4b" | "m4r" => "m4a",
        _ => extension,
    }
}
pub fn corrected_path(path: &Path, bytes: &[u8]) -> Result<PathBuf, String> {
    let detected = extension(bytes).ok_or_else(|| invalid("unrecognized media signature"))?;
    let requested = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    Ok(if family(&requested) == detected {
        path.to_owned()
    } else if matches!(
        family(&requested),
        "mp3" | "flac" | "ogg" | "aac" | "wav" | "m4a" | "ts" | "webm" | "wma"
    ) {
        path.with_extension(detected)
    } else {
        // A template produces a name, not necessarily a path with an extension.
        // Preserve title punctuation such as "(feat. ChiliChill)".
        let mut name = path.as_os_str().to_os_string();
        name.push(format!(".{detected}"));
        PathBuf::from(name)
    })
}

#[cfg(test)]
#[path = "integrity_tests.rs"]
mod tests;
