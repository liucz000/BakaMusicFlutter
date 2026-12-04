//! Large-frame FLAC -> seekable PCM WAV. No complete-file download or Dart PCM copies.
//! Each GET owns a decoder and a bounded HTTP read window. Dropping its response
//! cancels pending origin I/O and unblocks the backpressured decoding worker.
use super::*;
use std::io::{self, Read, Seek, SeekFrom};
use symphonia::core::{
    codecs::audio::AudioDecoderOptions,
    common::Limit,
    formats::{
        FormatOptions, SeekMode, SeekTo, TrackType,
        probe::{Hint, Probe},
    },
    io::{MediaSource, MediaSourceStream},
    meta::MetadataOptions,
    units::Timestamp,
};
use tokio::sync::mpsc;

#[path = "flac_pcm_bytes.rs"]
mod pcm_bytes;

pub(super) const WINDOW: u64 = 256 * 1024;
pub(super) type Chunk = io::Result<Bytes>;

#[derive(Clone)]
pub(super) struct Layout {
    rate: u32,
    channels: u16,
    bits: u16,
    samples: u64,
    source_total: u64,
    data_len: u64,
    header: Vec<u8>,
}

impl Layout {
    fn parse(probe: &[u8], source_total: u64, force: bool) -> Result<Option<Self>> {
        if probe.get(..4) != Some(b"fLaC") {
            return Ok(None);
        }
        if probe.len() < 42 || probe[4] & 127 != 0 || probe[5..8] != [0, 0, 34] {
            return Err("Invalid FLAC STREAMINFO".into());
        }
        let max_frame = u32::from_be_bytes([0, probe[15], probe[16], probe[17]]);
        let packed = u64::from_be_bytes(probe[18..26].try_into().unwrap());
        let rate = (packed >> 44) as u32;
        let channels = ((packed >> 41) & 7) as u16 + 1;
        // Small frames fit the platform input buffer, including multichannel FLAC.
        if !force && max_frame != 0 && max_frame <= 32768 {
            return Ok(None);
        }
        let bits = ((packed >> 36) & 31) as u16 + 1;
        let samples = packed & 0xf_ffff_ffff;
        // Preserve discrete integer PCM channels. Never silently
        // reduce bit depth or advertise a guessed duration for unknown lengths.
        if rate == 0 || ![8, 16, 24, 32].contains(&bits) || samples == 0 {
            return Err("Unsupported FLAC PCM layout or unknown sample count".into());
        }
        let header_len = if channels > 2 { 68u64 } else { 44 };
        let data_len = samples
            .checked_mul(u64::from(channels) * u64::from(bits / 8))
            .filter(|n| *n < u64::from(u32::MAX) - (header_len - 8))
            .ok_or("FLAC PCM exceeds RIFF size limit")?;
        let align = channels * (bits / 8);
        let mut header = Vec::with_capacity(header_len as usize);
        header.extend_from_slice(b"RIFF");
        header.extend_from_slice(
            &((header_len - 8) as u32 + data_len as u32 + (data_len % 2) as u32).to_le_bytes(),
        );
        header.extend_from_slice(b"WAVEfmt ");
        header.extend_from_slice(&(if channels > 2 { 40u32 } else { 16 }).to_le_bytes());
        header.extend_from_slice(&(if channels > 2 { 0xfffeu16 } else { 1 }).to_le_bytes());
        header.extend_from_slice(&channels.to_le_bytes());
        header.extend_from_slice(&rate.to_le_bytes());
        header.extend_from_slice(&(rate * u32::from(align)).to_le_bytes());
        header.extend_from_slice(&align.to_le_bytes());
        header.extend_from_slice(&bits.to_le_bytes());
        if channels > 2 {
            // Match the FLAC decoder's ascending speaker-bit channel order.
            let mask: u32 = match channels {
                3 => 0x7,
                4 => 0x33,
                5 => 0x37,
                6 => 0x3f,
                7 => 0x70f,
                8 => 0x63f,
                _ => unreachable!(),
            };
            header.extend_from_slice(&22u16.to_le_bytes());
            header.extend_from_slice(&bits.to_le_bytes());
            header.extend_from_slice(&mask.to_le_bytes());
            header.extend_from_slice(&[
                1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
            ]);
        }
        header.extend_from_slice(b"data");
        header.extend_from_slice(&(data_len as u32).to_le_bytes());
        Ok(Some(Self {
            rate,
            channels,
            bits,
            samples,
            source_total,
            data_len,
            header,
        }))
    }

    fn total(&self) -> u64 {
        self.header.len() as u64 + self.data_len + self.data_len % 2
    }
    fn align(&self) -> u64 {
        u64::from(self.channels) * u64::from(self.bits / 8)
    }
}

#[derive(Clone, Copy)]
pub(super) enum PlaybackPolicy {
    Platform { software_flac: bool },
    Darwin,
    Ios,
}

impl MediaProxy {
    /// Playback-only preparation, AFTER encrypted source resolution. Downloads
    /// deliberately never call this method and retain their original container.
    pub async fn prepare_playback(&self, source: Value) -> Result<Value> {
        self.prepare_playback_with_policy(source, true).await
    }

    /// One codec policy for local originals and resolved online containers.
    pub async fn prepare_playback_with_policy(
        &self,
        source: Value,
        software_flac: bool,
    ) -> Result<Value> {
        let policy = if cfg!(target_os = "ios") {
            PlaybackPolicy::Ios
        } else if cfg!(target_os = "macos") {
            PlaybackPolicy::Darwin
        } else {
            PlaybackPolicy::Platform { software_flac }
        };
        self.prepare_playback_for_policy(source, policy).await
    }

    /// Explicit Darwin policy also lets host tests exercise platform preparation.
    pub async fn prepare_apple_playback(&self, source: Value) -> Result<Value> {
        self.prepare_playback_for_policy(source, PlaybackPolicy::Darwin)
            .await
    }

    /// Explicit iOS policy is also exercised by host codec/Range regressions.
    pub async fn prepare_ios_playback(&self, source: Value) -> Result<Value> {
        self.prepare_playback_for_policy(source, PlaybackPolicy::Ios)
            .await
    }

    pub(super) async fn prepare_playback_for_policy(
        &self,
        source: Value,
        policy: PlaybackPolicy,
    ) -> Result<Value> {
        let mut prepared = self.prepare_playback_inner(source, policy).await?;
        if let Some(fallback) = prepared.get_mut("compatibilitySource") {
            if let Some(info) = fallback.get_mut("audioInfo").and_then(Value::as_object_mut) {
                info.remove("nativePcmFallback");
            }
            let owned_pcm = fallback["url"]
                .as_str()
                .and_then(|raw| Url::parse(raw).ok())
                .is_some_and(|url| {
                    if url.host_str() != Some("127.0.0.1") || url.port() != Some(self.port) {
                        return false;
                    }
                    let token = url
                        .path()
                        .strip_prefix("/stream/")
                        .and_then(|p| p.split('.').next());
                    let sessions = self
                        .shared
                        .sessions
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    token.and_then(|t| sessions.get(t)).is_some_and(|entry| {
                        matches!(
                            entry.session.decoder,
                            Decoder::Ac4(_)
                                | Decoder::Eac3(_)
                                | Decoder::Dtsx(_)
                                | Decoder::Flac(_)
                                | Decoder::Vorbis(_)
                                | Decoder::Alac(_)
                        )
                    })
                });
            if owned_pcm {
                fallback["audioInfo"]["nativePcmFallback"] = serde_json::json!(true);
            }
        }
        Ok(prepared)
    }

    async fn prepare_playback_inner(&self, source: Value, policy: PlaybackPolicy) -> Result<Value> {
        let ios = matches!(policy, PlaybackPolicy::Ios);
        // Pro is a quality tier, not a codec. Discover its actual bytes even
        // when a CDN uses a generic or misleading filename extension.
        let native_pro = ios
            && source["quality"].as_str().is_some_and(|quality| {
                matches!(quality.to_ascii_lowercase().as_str(), "atmos_pro" | "vivid")
            });
        let apple = matches!(policy, PlaybackPolicy::Darwin | PlaybackPolicy::Ios);
        let software_flac = match policy {
            PlaybackPolicy::Darwin | PlaybackPolicy::Ios => true,
            PlaybackPolicy::Platform { software_flac } => software_flac,
        };
        // Established system-first candidates retain lazy native discovery.
        // Only sources without useful codec/container metadata need sniffing.
        // Already prepared PCM must never be rediscovered using encoded codec
        // metadata. This also keeps restored/retained sources idempotent.
        if ios
            && let Some(session) = source["url"]
                .as_str()
                .and_then(|s| Url::parse(s).ok())
                .and_then(|url| self.alac_parent(&url))
        {
            match session.decoder {
                Decoder::Ac4(_) => return self.prepare_ac4_primary(source, None, true).await,
                Decoder::Av3a(_) => return Ok(source),
                Decoder::Eac3(_) if native_pro => return self.prepare_eac3_primary(source).await,
                _ => {}
            }
        }
        let codec = [
            &source["codec"],
            &source["audioCodec"],
            &source["audioInfo"]["codec"],
        ]
        .iter()
        .filter_map(|value| value.as_str())
        .map(str::trim)
        .find(|s| !s.is_empty())
        .unwrap_or("")
        .to_ascii_lowercase();
        let codec = codec
            .strip_prefix("audio/")
            .unwrap_or(&codec)
            .replace(['-', '_', ' ', '.'], "");
        let raw = source["url"].as_str().ok_or("Missing media URL")?;
        let src = Url::parse(raw).map_err(|_| "Invalid media URL")?;
        let path = src.path().to_ascii_lowercase();
        if native_pro && src.scheme() == "file" {
            return self.prepare_ios_local_playback(source).await;
        }
        let av3a_hint = codec == "av3a"
            || (codec.is_empty()
                && (path.ends_with(".av3a")
                    || source["quality"]
                        .as_str()
                        .is_some_and(|s| s.eq_ignore_ascii_case("av3a"))));
        if ios && av3a_hint {
            return self.prepare_av3a_playback(source).await;
        }
        let ac4_hint = matches!(codec.as_str(), "ac4" | "ajoc" | "ac4ajoc")
            || (codec.is_empty() && path.ends_with(".ac4"));
        if ios && ac4_hint {
            return self.prepare_ac4_primary(source, None, true).await;
        }
        // A generic Dolby quality hint cannot override an identified codec's
        // native-only policy. E-AC-3 retains its system-first compatibility path.
        let source = if ios && codec.is_empty() {
            // Resolve unknown input magic before interpreting a broad Dolby
            // quality hint; it may actually contain AC-4 or AV3A.
            source
        } else {
            self.prepare_eac3_playback(source).await?
        };
        if source["compatibilitySource"]["playbackDecoder"] == "rust-eac3-pcm" {
            return if native_pro {
                self.prepare_eac3_primary(source).await
            } else {
                Ok(source)
            };
        }
        if matches!(codec.as_str(), "dts" | "dtsx") || source["quality"] == "dts" {
            if source["playbackDecoder"] == "baka-dtsx-rust" {
                return Ok(source);
            }
            return self.prepare_dtsx_playback(source).await;
        }
        if codec == "alac" {
            let mut source = source;
            source["codec"] = serde_json::json!("alac");
            return self
                .prepare_alac_playback(source, !apple || native_pro)
                .await;
        }
        if matches!(codec.as_str(), "ac4" | "ajoc" | "ac4ajoc") {
            return if apple {
                Ok(self
                    .prepare_ac4(source.clone(), None)
                    .await
                    .unwrap_or(source))
            } else {
                Ok(source)
            };
        }
        if matches!(codec.as_str(), "aac" | "mp4a" | "mp3" | "av3a") {
            return Ok(source);
        }
        // Legacy direct Apple-file callers retain their encoded file primary.
        // Original playback admission uses the shared loopback path below.
        if apple && src.scheme() == "file" {
            if ios {
                return self.prepare_ios_local_playback(source).await;
            }
            return Ok(self
                .prepare_ac4(source.clone(), None)
                .await
                .unwrap_or(source));
        }
        if !matches!(src.scheme(), "http" | "https") || src.host_str().is_none() {
            return Ok(source);
        }
        // Known non-FLAC containers need no extra request. For opaque URLs,
        // inspect actual magic rather than trusting quality labels or CDN MIME.
        if !native_pro
            && [".mp3", ".m3u8", ".mpd", ".wav", ".aac"]
                .iter()
                .any(|ext| path.ends_with(ext))
        {
            return self.prepare_eac3_playback(source).await;
        }
        if !ios
            && [".m4a", ".mp4"].iter().any(|ext| path.ends_with(ext))
            && source["quality"]
                .as_str()
                .is_some_and(|quality| matches!(quality, "96k" | "128k" | "192k" | "320k"))
        {
            return Ok(source);
        }
        let headers = source_headers(&source)?;
        let probe = tokio::time::timeout(
            Duration::from_secs(5),
            fetch(&self.shared.client, &src, &headers, 0, 42, MAX_LAYOUT),
        )
        .await;
        let (probe, total) = match probe {
            Ok(Ok(value)) => value,
            _ if !path.ends_with(".flac") => return self.prepare_eac3_playback(source).await,
            _ => return Err("FLAC header request failed or timed out".into()),
        };
        if probe.get(4..8) == Some(b"ftyp") {
            let parent = self.alac_parent(&src);
            let codec = super::probe::mp4_codec(
                self.shared.clone(),
                src.clone(),
                headers.clone(),
                total,
                ios,
            )
            .await?;
            if let Some(codec) = codec {
                let mut source = source;
                match codec {
                    super::probe::Codec::Dtsx => {
                        source["codec"] = serde_json::json!("dtsx");
                        return self.prepare_dtsx_playback(source).await;
                    }
                    super::probe::Codec::Alac(layout) => {
                        source["codec"] = serde_json::json!("alac");
                        return self.prepare_alac_layout(
                            source,
                            src,
                            headers,
                            layout,
                            !apple || native_pro,
                            parent,
                        );
                    }
                    super::probe::Codec::Eac3 => {
                        source["codec"] = serde_json::json!("eac3");
                        source["audioInfo"]["codec"] = serde_json::json!("eac3");
                        let prepared = self.prepare_eac3_playback(source).await?;
                        return if native_pro {
                            self.prepare_eac3_primary(prepared).await
                        } else {
                            Ok(prepared)
                        };
                    }
                    super::probe::Codec::Av3a if ios => {
                        return self.prepare_av3a_playback(source).await;
                    }
                    super::probe::Codec::Av3a => return Ok(source),
                }
            }
        }
        if ios && probe.get(..2) == Some(&[0xff, 0xf2]) {
            return self.prepare_av3a_playback(source).await;
        }
        // Reuse the existing opaque-source probe; do not add an extra startup
        // round trip to FLAC/Vorbis sources that are already supported here.
        if apple
            && (probe.get(4..8) == Some(b"ftyp")
                || probe
                    .get(..2)
                    .is_some_and(|h| h == [0xac, 0x40] || h == [0xac, 0x41]))
        {
            if ios {
                let prepared = self
                    .prepare_ac4_primary(source, Some((probe, total)), false)
                    .await?;
                return if prepared["playbackDecoder"] == "baka-ac4-rust" {
                    Ok(prepared)
                } else {
                    self.prepare_eac3_playback(prepared).await
                };
            }
            return Ok(self
                .prepare_ac4(source.clone(), Some((probe, total)))
                .await
                .unwrap_or(source));
        }
        if probe.get(..4) == Some(b"OggS") {
            return self
                .prepare_vorbis(source, src, headers, total, apple)
                .await;
        }
        let mut source = source;
        if probe.get(..4) == Some(b"fLaC") && probe.len() >= 42 {
            let packed = u64::from_be_bytes(probe[18..26].try_into().unwrap());
            source["audioInfo"] = serde_json::json!({
                "codec":"flac", "sourceChannels": ((packed >> 41) & 7) + 1,
                "sampleRate": packed >> 44, "sourceBits": ((packed >> 36) & 31) + 1,
                "decoder":"platform", "processing":"none", "outputVerified":false,
                "layoutEvidence":"codec-default", "spatialOutput":"unverified"
            });
        }
        let Some(layout) = Layout::parse(&probe, total, native_pro)? else {
            return self.prepare_eac3_playback(source).await;
        };
        let mut decoded = source.clone();
        decoded
            .as_object_mut()
            .ok_or("Invalid media source")?
            .remove("compatibilitySource");
        decoded["audioInfo"]["decoder"] = serde_json::json!("rust-flac-pcm");
        decoded["audioInfo"]["pcmChannels"] = serde_json::json!(layout.channels);
        decoded["audioInfo"]["pcmBits"] = serde_json::json!(layout.bits);
        let session = Arc::new(Session {
            src,
            headers,
            total: layout.total(),
            mime: "audio/wav",
            decoder: Decoder::Flac(layout),
            policy: Mutex::new(None),
        });
        let mut prepared = self.register(decoded, session, "wav")?;
        prepared["playbackDecoder"] = serde_json::json!("rust-flac-pcm");
        if software_flac {
            Ok(prepared)
        } else {
            // Keep platform playback primary; only a renderer rejection opens
            // the exact same Rust decoder session used by the forced policy.
            source["compatibilitySource"] = prepared;
            Ok(source)
        }
    }
}

pub(super) struct RemoteReader {
    shared: Arc<Shared>,
    session: Arc<Session>,
    runtime: tokio::runtime::Handle,
    sender: mpsc::Sender<Chunk>,
    total: u64,
    position: u64,
    window_start: u64,
    window: Vec<u8>,
    retained_prefix: Option<Vec<u8>>,
    retained_prefix_response: Option<reqwest::Response>,
    response: Option<reqwest::Response>,
    expected_etag: Option<HeaderValue>,
    cancellation: Option<baka_dtsx_stream::Cancellation>,
    received_bytes: Arc<std::sync::atomic::AtomicU64>,
}

impl RemoteReader {
    pub(super) fn new(
        shared: Arc<Shared>,
        session: Arc<Session>,
        runtime: tokio::runtime::Handle,
        sender: mpsc::Sender<Chunk>,
        total: u64,
    ) -> Self {
        Self {
            shared,
            session,
            runtime,
            sender,
            total,
            position: 0,
            window_start: 0,
            window: Vec::new(),
            retained_prefix: None,
            retained_prefix_response: None,
            response: None,
            expected_etag: None,
            cancellation: None,
            received_bytes: Arc::new(std::sync::atomic::AtomicU64::new(0)),
        }
    }

    pub(super) fn pin_etag(&mut self, etag: Option<HeaderValue>) {
        self.expected_etag = etag;
    }

    /// Transfer an unread response validated by upstream for 0..WINDOW-1.
    /// Admission headers and discovery bytes then belong to the same entity.
    pub(super) fn reuse_initial_response(&mut self, response: reqwest::Response) {
        self.response = Some(response);
    }

    pub(super) fn pin_cancellation(&mut self, token: baka_dtsx_stream::Cancellation) {
        self.cancellation = Some(token);
    }

    pub(super) fn received_bytes(&self) -> Arc<std::sync::atomic::AtomicU64> {
        self.received_bytes.clone()
    }

    /// Discovery may revisit the header after a tail-moov seek. Retain only
    /// bytes already received, bounded by WINDOW; never initiate extra I/O.
    pub(super) fn retain_prefix(&mut self) {
        self.retained_prefix = Some(Vec::new());
    }
}

impl Read for RemoteReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.sender.is_closed() || self.cancellation.as_ref().is_some_and(|c| c.is_cancelled()) {
            return Err(io::Error::other("PCM request cancelled"));
        }
        if out.is_empty() || self.position >= self.total {
            return Ok(0);
        }
        if let Some(prefix) = &self.retained_prefix {
            if self.position < prefix.len() as u64 {
                let offset = self.position as usize;
                let n = out.len().min(prefix.len() - offset);
                out[..n].copy_from_slice(&prefix[offset..offset + n]);
                self.position += n as u64;
                return Ok(n);
            }
            if self.position == prefix.len() as u64 && self.retained_prefix_response.is_some() {
                self.window.clone_from(prefix);
                self.window_start = 0;
                self.response = self.retained_prefix_response.take();
            }
        }
        if self.position < self.window_start
            || self.position >= self.window_start + self.window.len() as u64
        {
            // Continue the same Range body at the cache edge. A seek outside
            // buffered data replaces it; backwards seeks within the cache do
            // not issue another request. WINDOW bounds memory, not first read.
            if self.position != self.window_start + self.window.len() as u64
                || self.response.is_none()
            {
                if self.window_start == 0 && self.retained_prefix.is_some() {
                    self.retained_prefix_response = self.response.take();
                }
                self.response = None;
                self.window.clear();
                self.window_start = self.position;
            }
            let start = self.window_start;
            let size = WINDOW.min(self.total - start);
            let runtime = self.runtime.clone();
            let cancellation = self.cancellation.clone();
            let chunk = runtime.block_on(async {
                tokio::select! {
                    biased;
                    _ = self.sender.closed() => Err(io::Error::other("PCM request cancelled")),
                    _ = async {
                        if let Some(token) = cancellation {
                            while !token.is_cancelled() {
                                tokio::time::sleep(Duration::from_millis(5)).await;
                            }
                        } else {
                            std::future::pending::<()>().await;
                        }
                    } => Err(io::Error::other("PCM worker cancelled")),
                    result = tokio::time::timeout(Duration::from_secs(15), async {
                        let admission = self.session.admission()?;
                        let read = async {
                            if self.response.is_none() {
                                let client = self.session.client(&self.shared.client);
                                let (response, total, skip) = upstream(&client,
                                    &self.session.src, &self.session.headers, start, start + size - 1).await?;
                                if total != self.total || skip != 0 {
                                    return Err("PCM origin changed length or ignored Range".to_owned());
                                }
                                if self.expected_etag.as_ref().is_some_and(|etag| response.headers().get("etag") != Some(etag)) {
                                    return Err("PCM origin entity changed".to_owned());
                                }
                                self.response = Some(response);
                            }
                            // Read::read may return a short read. Publish the
                            // first available bytes rather than waiting for a
                            // complete 256 KiB window on a slow connection.
                            loop {
                                let chunk = self.response.as_mut().unwrap().chunk().await
                                    .map_err(|_| "PCM range read failed")?
                                    .ok_or("Truncated PCM range")?;
                                if !chunk.is_empty() {
                                    return Ok(chunk);
                                }
                            }
                        };
                        match admission {
                            Some(request) => request.run(read).await,
                            None => read.await,
                        }
                    }) => result.map_err(|_| io::Error::other("PCM range read timed out"))?
                        .map_err(io::Error::other),
                }
            });
            let chunk = match chunk {
                Ok(chunk) => chunk,
                Err(error) => {
                    self.response = None;
                    return Err(error);
                }
            };
            let n = (size as usize - self.window.len()).min(chunk.len());
            self.received_bytes
                .fetch_add(chunk.len() as u64, std::sync::atomic::Ordering::Relaxed);
            self.window.extend_from_slice(&chunk[..n]);
            if self.window_start == 0 {
                if let Some(prefix) = &mut self.retained_prefix {
                    prefix.extend_from_slice(&self.window[prefix.len()..]);
                }
            }
            if self.window.len() == size as usize {
                self.response = None;
            }
        }
        let offset = (self.position - self.window_start) as usize;
        let n = out.len().min(self.window.len() - offset);
        out[..n].copy_from_slice(&self.window[offset..offset + n]);
        self.position += n as u64;
        Ok(n)
    }
}

impl Seek for RemoteReader {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let position = match from {
            SeekFrom::Start(n) => i128::from(n),
            SeekFrom::Current(n) => i128::from(self.position) + i128::from(n),
            SeekFrom::End(n) => i128::from(self.total) + i128::from(n),
        };
        if position < 0 || position > i128::from(self.total) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "FLAC seek out of bounds",
            ));
        }
        self.position = position as u64;
        Ok(self.position)
    }
}
impl MediaSource for RemoteReader {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        Some(self.total)
    }
}

pub(super) async fn stream(
    shared: Arc<Shared>,
    session: Arc<Session>,
    layout: Layout,
    start: u64,
    end: u64,
) -> Result<Body> {
    let header_len = layout.header.len() as u64;
    // Header/RIFF-pad requests do not need a decoder or upstream connection.
    if end < header_len {
        return Ok(Body::from(
            layout.header[start as usize..=end as usize].to_vec(),
        ));
    }
    if start >= header_len + layout.data_len {
        return Ok(Body::from(vec![0]));
    }
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM workers busy; retry after cancelling the previous request")?;
    let (sender, mut receiver) = mpsc::channel::<Chunk>(2);
    let runtime = tokio::runtime::Handle::current();
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let reader = RemoteReader::new(
            shared,
            session,
            runtime,
            sender.clone(),
            layout.source_total,
        );
        if let Err(error) = decode(reader, &layout, start, end, &sender) {
            #[cfg(debug_assertions)]
            eprintln!("PCM stream [{start}-{end}] failed: {error}");
            let _ = sender.blocking_send(Err(error));
        }
    });
    let body = async_stream::stream! {
        while let Some(chunk) = receiver.recv().await {
            yield chunk;
        }
    };
    Ok(Body::from_stream(body))
}

fn decode(
    reader: RemoteReader,
    layout: &Layout,
    start: u64,
    end: u64,
    sender: &mpsc::Sender<Chunk>,
) -> io::Result<()> {
    let header_len = layout.header.len() as u64;
    let send = |bytes: Vec<u8>| {
        sender
            .blocking_send(Ok(Bytes::from(bytes)))
            .map_err(|_| io::Error::other("PCM request cancelled"))
    };
    if start < header_len {
        send(layout.header[start as usize..].to_vec())?;
    }
    let stream = MediaSourceStream::new(Box::new(reader), Default::default());
    let mut hint = Hint::new();
    hint.with_extension("flac");
    let mut probe = Probe::default();
    probe.register_format::<symphonia::default::formats::FlacReader>();
    let mut format = probe
        .probe(
            &hint,
            stream,
            FormatOptions::default(),
            MetadataOptions::default()
                .limit_tag_bytes(Limit::Maximum(64 * 1024))
                .limit_visual_bytes(Limit::Maximum(0)),
        )
        .map_err(io::Error::other)?;
    let track = format
        .default_track(TrackType::Audio)
        .ok_or_else(|| io::Error::other("No FLAC track"))?;
    let id = track.id;
    let params = track
        .codec_params
        .as_ref()
        .and_then(|params| params.audio())
        .ok_or_else(|| io::Error::other("Missing FLAC codec parameters"))?;
    if params.sample_rate != Some(layout.rate)
        || params.bits_per_sample != Some(u32::from(layout.bits))
        || params.channels.as_ref().map(|channels| channels.count())
            != Some(layout.channels as usize)
        || track.num_frames != Some(layout.samples)
    {
        return Err(io::Error::other("FLAC layout changed since probe"));
    }
    let mut decoder = symphonia::default::get_codecs()
        .make_audio_decoder(params, &AudioDecoderOptions::default())
        .map_err(io::Error::other)?;
    let mut cursor = start.max(header_len);
    let pcm_end = end.min(header_len + layout.data_len - 1);
    let sample = (cursor - header_len) / layout.align();
    if sample > 0 {
        format
            .seek(
                SeekMode::Accurate,
                SeekTo::Timestamp {
                    ts: Timestamp::new(i64::try_from(sample).map_err(io::Error::other)?),
                    track_id: id,
                },
            )
            .map_err(io::Error::other)?;
        decoder.reset();
    }
    let mut buffer = Vec::<i32>::new();
    while cursor <= pcm_end {
        if sender.is_closed() {
            return Err(io::Error::other("PCM request cancelled"));
        }
        let packet = format
            .next_packet()
            .map_err(io::Error::other)?
            .ok_or_else(|| {
                io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "FLAC ended before declared PCM length",
                )
            })?;
        if packet.track_id != id {
            continue;
        }
        let decoded = decoder.decode(&packet).map_err(io::Error::other)?;
        decoded.copy_to_vec_interleaved(&mut buffer);
        let timestamp = u64::try_from(packet.pts.get()).map_err(io::Error::other)?;
        let packet_start = header_len + timestamp * layout.align();
        let packet_end = packet_start + buffer.len() as u64 * u64::from(layout.bits / 8);
        if packet_end <= cursor {
            continue;
        }
        if packet_start > cursor {
            return Err(io::Error::other("FLAC seek left a PCM gap"));
        }
        let next = packet_end.min(pcm_end + 1);
        send(pcm_bytes::range(
            &buffer,
            layout.bits,
            (cursor - packet_start) as usize,
            (next - packet_start) as usize,
        ))?;
        cursor = next;
    }
    if end >= header_len + layout.data_len {
        send(vec![0])?;
    }
    Ok(())
}
