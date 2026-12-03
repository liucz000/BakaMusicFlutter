//! Bounded codec discovery shared by every finite MP4 playback source.
use super::flac::{Chunk, RemoteReader};
use super::*;
use std::io::{self, Read, Seek, SeekFrom};
use symphonia::core::{
    codecs::audio::well_known::{CODEC_ID_ALAC, CODEC_ID_EAC3},
    common::Limit,
    formats::{
        FormatOptions,
        probe::{Hint, Probe},
    },
    io::{MediaSource, MediaSourceStream},
    meta::MetadataOptions,
};
use tokio::sync::mpsc;

struct BoundedReader {
    inner: RemoteReader,
    remaining: u64,
}
impl Read for BoundedReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 && !out.is_empty() {
            return Err(io::Error::other("MP4 discovery exceeds byte limit"));
        }
        let len = out.len().min(self.remaining as usize);
        let n = self.inner.read(&mut out[..len])?;
        self.remaining -= n as u64;
        Ok(n)
    }
}
impl Seek for BoundedReader {
    fn seek(&mut self, offset: SeekFrom) -> io::Result<u64> {
        self.inner.seek(offset)
    }
}
impl MediaSource for BoundedReader {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        self.inner.byte_len()
    }
}

pub(super) async fn mp4_codec(
    shared: Arc<Shared>,
    src: Url,
    headers: HeaderMap,
    total: u64,
) -> Result<Option<&'static str>> {
    let permit = shared
        .flac_workers
        .clone()
        .try_acquire_owned()
        .map_err(|_| "PCM discovery workers busy")?;
    let session = Arc::new(Session {
        src,
        headers,
        total,
        decoder: Decoder::Relay,
        mime: "audio/mp4",
        policy: Mutex::new(None),
    });
    let runtime = tokio::runtime::Handle::current();
    let (sender, receiver) = mpsc::channel::<Chunk>(2);
    let codec = tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let reader = || BoundedReader {
            inner: RemoteReader::new(
                shared.clone(),
                session.clone(),
                runtime.clone(),
                sender.clone(),
                total,
            ),
            remaining: MAX_LAYOUT,
        };
        if baka_dtsx_container::Mp4Index::read(&mut reader(), Default::default()).is_ok() {
            return Some("dtsx");
        }
        let mut probe = Probe::default();
        probe.register_format::<symphonia::default::formats::IsoMp4Reader>();
        let mut hint = Hint::new();
        hint.with_extension("m4a");
        let format = probe
            .probe(
                &hint,
                MediaSourceStream::new(Box::new(reader()), Default::default()),
                FormatOptions::default(),
                MetadataOptions::default()
                    .limit_tag_bytes(Limit::Maximum(64 * 1024))
                    .limit_visual_bytes(Limit::Maximum(0)),
            )
            .ok()?;
        for track in format.tracks() {
            let Some(params) = track.codec_params.as_ref().and_then(|p| p.audio()) else {
                continue;
            };
            if params.codec == CODEC_ID_ALAC {
                return Some("alac");
            }
            if params.codec == CODEC_ID_EAC3 {
                return Some("eac3");
            }
        }
        None
    })
    .await
    .map_err(|_| "MP4 discovery worker failed")?;
    drop(receiver);
    Ok(codec)
}
