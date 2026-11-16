use super::*;

fn duration(b: BoxRef<'_>, n: u64) -> Result<Vec<u8>> {
    let version = *b.body.first().ok_or("apple_truncated_duration")?;
    if version > 1 {
        return Err("apple_invalid_duration_version".into());
    }
    let at = match b.kind {
        b"mvhd" | b"mdhd" => {
            if version == 1 {
                24
            } else {
                16
            }
        }
        b"tkhd" => {
            if version == 1 {
                28
            } else {
                20
            }
        }
        _ => return Err("apple_invalid_duration_box".into()),
    };
    let mut body = b.body.to_vec();
    if version == 1 {
        bytes(&body, at, 8)?;
        body[at..at + 8].copy_from_slice(&n.to_be_bytes());
    } else {
        let n = u32::try_from(n).map_err(|_| "apple_duration_limit")?;
        bytes(&body, at, 4)?;
        body[at..at + 4].copy_from_slice(&n.to_be_bytes());
    }
    Ok(atom(b.kind, body))
}
fn table(kind: &[u8], entries: &[u32]) -> Vec<u8> {
    full(kind, entries.iter().flat_map(|n| n.to_be_bytes()).collect())
}
pub(in crate::apple) fn header(init: &Init, fragments: &[Fragment]) -> Result<(Vec<u8>, u64)> {
    let samples: Vec<_> = fragments.iter().flat_map(|f| f.samples.iter()).collect();
    if samples.is_empty() || samples.len() > 2_000_000 {
        return Err("apple_track_sample_limit".into());
    }
    let size = samples
        .iter()
        .try_fold(0u64, |a, s| a.checked_add(s.size as u64))
        .ok_or("apple_track_size_limit")?;
    let ticks = samples
        .iter()
        .try_fold(0u64, |a, s| a.checked_add(s.duration as u64))
        .ok_or("apple_track_duration_limit")?;
    let movie = u64::try_from(
        (ticks as u128 * init.movie_scale as u128 + init.scale as u128 / 2) / init.scale as u128,
    )
    .map_err(|_| "apple_duration_limit")?;
    let root = child(&init.moov, b"moov")?;
    let trak = child(root.body, b"trak")?;
    let mdia = child(trak.body, b"mdia")?;
    let minf = child(mdia.body, b"minf")?;
    let stbl = child(minf.body, b"stbl")?;
    let mut runs: Vec<u32> = vec![];
    for s in &samples {
        let n = runs.len();
        if n > 0 && runs[n - 1] == s.duration {
            runs[n - 2] += 1;
        } else {
            runs.extend([1, s.duration]);
        }
    }
    let stts = table(b"stts", &[vec![runs.len() as u32 / 2], runs].concat());
    let stsz = table(
        b"stsz",
        &[
            vec![0, samples.len() as u32],
            samples.iter().map(|s| s.size).collect(),
        ]
        .concat(),
    );
    let stsc = table(b"stsc", &[1, 1, 1, 1]);
    let build = |base: u64| -> Result<Vec<u8>> {
        let mut offsets = vec![samples.len() as u32];
        let mut pos = base;
        for s in &samples {
            offsets.push(u32::try_from(pos).map_err(|_| "apple_mp4_size_limit")?);
            pos += s.size as u64;
        }
        let stbl = atom(
            b"stbl",
            cat([
                child(stbl.body, b"stsd")?.bytes.to_vec(),
                stts.clone(),
                stsz.clone(),
                stsc.clone(),
                table(b"stco", &offsets),
            ]),
        );
        let mut minf_parts = boxes(minf.body)?
            .into_iter()
            .filter(|b| b.kind != b"stbl")
            .map(|b| b.bytes.to_vec())
            .collect::<Vec<_>>();
        minf_parts.push(stbl);
        let mut mdia_parts = vec![duration(child(mdia.body, b"mdhd")?, ticks)?];
        mdia_parts.extend(
            boxes(mdia.body)?
                .into_iter()
                .filter(|b| !matches!(b.kind, b"mdhd" | b"minf"))
                .map(|b| b.bytes.to_vec()),
        );
        mdia_parts.push(atom(b"minf", cat(minf_parts)));
        let mut trak_parts = vec![duration(child(trak.body, b"tkhd")?, movie)?];
        trak_parts.extend(
            boxes(trak.body)?
                .into_iter()
                .filter(|b| !matches!(b.kind, b"tkhd" | b"mdia"))
                .map(|b| b.bytes.to_vec()),
        );
        trak_parts.push(atom(b"mdia", cat(mdia_parts)));
        Ok(atom(
            b"moov",
            cat([
                duration(child(root.body, b"mvhd")?, movie)?,
                atom(b"trak", cat(trak_parts)),
            ]),
        ))
    };
    let probe = build(0)?;
    let base = (init.ftyp.len() + probe.len() + 8) as u64;
    if base + size > u32::MAX as u64 || base > MAX_INIT {
        return Err("apple_mp4_size_limit".into());
    }
    let mut header = init.ftyp.clone();
    header.extend(build(base)?);
    header.extend(&((size + 8) as u32).to_be_bytes());
    header.extend(b"mdat");
    Ok((header, base + size))
}
