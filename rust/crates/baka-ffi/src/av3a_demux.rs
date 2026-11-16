//! Sparse MP4 indexing; Media3 retains original-source I/O and scheduling.
use baka_av3a_container::range::{RangeProbe, RangeRequest, RangeTrack};

pub(crate) struct Demux {
    probe: Option<RangeProbe>,
    track: Option<RangeTrack>,
    pending: Option<RangeRequest>,
}
impl Demux {
    pub(crate) fn new(length: i64) -> Result<Self, String> {
        let length = usize::try_from(length).map_err(|_| "AV3A needs a known file length")?;
        Ok(Self {
            probe: Some(RangeProbe::new(length).map_err(|e| e.to_string())?),
            track: None,
            pending: None,
        })
    }
    pub(crate) fn request(&mut self) -> Result<Vec<i64>, String> {
        if let Some(request) = &self.pending {
            return Ok(vec![request.bytes.start as i64, request.bytes.len() as i64]);
        }
        let Some(probe) = self.probe.as_mut() else {
            return Ok(Vec::new());
        };
        if let Some(request) = probe.next_request().map_err(|e| e.to_string())? {
            let result = vec![request.bytes.start as i64, request.bytes.len() as i64];
            self.pending = Some(request);
            Ok(result)
        } else {
            self.track = Some(
                self.probe
                    .take()
                    .unwrap()
                    .into_track()
                    .map_err(|e| e.to_string())?,
            );
            Ok(Vec::new())
        }
    }
    pub(crate) fn accept(&mut self, bytes: &[u8]) -> Result<(), String> {
        let request = self.pending.as_ref().ok_or("No AV3A metadata request")?;
        self.probe
            .as_mut()
            .ok_or("AV3A index already complete")?
            .accept(request, bytes)
            .map_err(|e| e.to_string())?;
        self.pending = None;
        Ok(())
    }
    fn track(&self) -> Result<&RangeTrack, String> {
        self.track
            .as_ref()
            .ok_or_else(|| "AV3A index incomplete".into())
    }
    pub(crate) fn info(&self) -> Result<Vec<i64>, String> {
        let track = self.track()?;
        let info = track.info();
        Ok(vec![
            i64::from(info.sample_rate),
            i64::from(info.channels),
            ticks_us(track.duration_ticks(), info.timescale)?,
            track.packet_count() as i64,
        ])
    }
    pub(crate) fn range(&self, index: i32) -> Result<Vec<i64>, String> {
        let track = self.track()?;
        let index = usize::try_from(index).map_err(|_| "Invalid AV3A packet index")?;
        if index == track.packet_count() {
            return Ok(Vec::new());
        }
        let range = track
            .packet_range(index)
            .ok_or("AV3A packet index out of range")?;
        if range.len() > super::av3a_decoder::MAX_PACKET {
            return Err("AV3A packet byte limit".into());
        }
        Ok(vec![range.start as i64, range.len() as i64])
    }
    pub(crate) fn time(&self, index: i32, bytes: &[u8]) -> Result<i64, String> {
        let track = self.track()?;
        let index = usize::try_from(index).map_err(|_| "Invalid AV3A packet index")?;
        let packet = track
            .validate_packet(index, bytes)
            .map_err(|e| e.to_string())?;
        ticks_us(packet.dts, track.info().timescale)
    }
}
fn ticks_us(ticks: u64, timescale: u32) -> Result<i64, String> {
    if timescale == 0 {
        return Err("Invalid AV3A timescale".into());
    }
    i64::try_from(u128::from(ticks) * 1_000_000 / u128::from(timescale))
        .map_err(|_| "AV3A timestamp overflow".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn index_limits_pending_requests_and_invalid_operations() {
        for length in [-1, 0, 512 * 1024 * 1024 + 1] {
            assert!(Demux::new(length).is_err());
        }
        let mut d = Demux::new(10000).unwrap();
        assert!(d.info().is_err());
        assert!(d.accept(&[]).is_err());
        let request = d.request().unwrap();
        assert_eq!(request, d.request().unwrap());
        assert!(d.accept(&[0]).is_err());
        assert_eq!(request, d.request().unwrap());
        assert!(d.range(-1).is_err());
        assert!(ticks_us(u64::MAX, 1).is_err());
        assert!(ticks_us(1, 0).is_err());
        assert_eq!(ticks_us(1024, 48000).unwrap(), 21333);
    }

    #[test]
    #[ignore = "requires caller-supplied AV3A MP4 fixture"]
    fn local_sparse_index_and_packets() {
        let root = std::path::PathBuf::from(std::env::var_os("BAKA_AV3A_VALIDATION_ROOT").unwrap());
        let source = std::fs::read(root.join("mode-matrix/bed-10-240000-nn1.mp4")).unwrap();
        let mut d = Demux::new(source.len() as i64).unwrap();
        loop {
            let request = d.request().unwrap();
            if request.is_empty() {
                break;
            }
            let start = request[0] as usize;
            d.accept(&source[start..start + request[1] as usize])
                .unwrap();
        }
        let info = d.info().unwrap();
        assert_eq!(&info[..2], &[48000, 12]);
        assert_eq!(info[3], 8);
        for index in 0..8 {
            let range = d.range(index).unwrap();
            let start = range[0] as usize;
            let packet = &source[start..start + range[1] as usize];
            assert_eq!(
                d.time(index, packet).unwrap(),
                i64::from(index) * 1024 * 1_000_000 / 48000
            );
            assert!(d.time(index, &packet[..packet.len() - 1]).is_err());
        }
        assert!(d.range(8).unwrap().is_empty());
        assert!(d.range(9).is_err());
    }
}
