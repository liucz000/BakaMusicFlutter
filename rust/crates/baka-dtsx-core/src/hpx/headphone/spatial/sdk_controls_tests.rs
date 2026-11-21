//! Opt-in replay of original SDK public controls during actual spatial fades.
use super::*;
use crate::hpx::{
    device::DeviceProcessor,
    loudness::{LoudnessProcessor, LoudnessProfile},
};

#[test]
#[ignore = "requires local licensed active spatial control captures"]
fn private_sdk_spatial_controls_pcm() {
    replay_spatial_chain(true);
}
#[test]
#[ignore = "requires local licensed active multichannel control captures"]
fn private_sdk_multichannel_controls_pcm() {
    multichannel::replay_multichannel(true);
}

#[derive(Default)]
pub(super) struct Controls {
    device: Vec<(usize, Option<DeviceProfile>, DeviceControls)>,
    loudness: Vec<(usize, LcEvent)>,
}
#[derive(Clone, Copy)]
enum LcEvent {
    Internal(LoudnessUpdate),
    Target(i32),
}
impl Controls {
    pub(super) fn load(dir: &std::path::Path, inner: &mut HeadphoneProcessor) -> Self {
        let read = |name: &str| std::fs::read(dir.join(name)).unwrap();
        let models: [DeviceProfile; 3] = std::array::from_fn(|i| {
            DeviceProfile::from_bytes(&read(&format!("device-{i}.profile"))).unwrap()
        });
        let device: Vec<_> = read("device.events")
            .as_chunks::<36>()
            .0
            .iter()
            .map(|r| {
                let w = words(&r[8..]);
                let model = (w[0] != u32::MAX).then(|| models[w[0] as usize].clone());
                (
                    u64::from_le_bytes(r[..8].try_into().unwrap()) as usize,
                    model,
                    DeviceControls::from_q30(w[1..].try_into().unwrap()).unwrap(),
                )
            })
            .collect();
        assert_eq!(device[0].0, 0);
        inner.device = Some(DeviceProcessor::new(
            device[0].1.clone().unwrap(),
            device[0].2,
        ));
        inner.loudness = Some(Box::new(LoudnessProcessor::new(
            LoudnessProfile::from_bytes(&read("loudness.profile")).unwrap(),
        )));
        let raw = read("lc.events");
        let applied = read("output.f32.lc-applied");
        assert_eq!(raw.len(), applied.len());
        let mut loudness = Vec::new();
        for (r, a) in raw
            .as_chunks::<36>()
            .0
            .iter()
            .zip(applied.as_chunks::<36>().0.iter())
        {
            assert_eq!(&r[..12], &a[..12]);
            let frame = u64::from_le_bytes(r[..8].try_into().unwrap()) as usize;
            let w = words(&a[8..]);
            if w[0] == 3 {
                loudness.push((
                    frame,
                    LcEvent::Target(i32::from_le_bytes(r[12..16].try_into().unwrap())),
                ));
            } else {
                loudness.push((
                    frame,
                    LcEvent::Internal(LoudnessUpdate::from_words(w.try_into().unwrap()).unwrap()),
                ));
            }
        }
        Self { device, loudness }
    }
    pub(super) fn processor(&self, p: &mut SpatialProcessor, frame: usize) {
        for (_, model, controls) in self.device.iter().filter(|r| r.0 == frame) {
            if let Some(model) = model {
                p.set_device_profile(model.clone()).unwrap();
            }
            p.set_device_controls(*controls).unwrap();
        }
        for &(_, update) in self.loudness.iter().filter(|r| r.0 == frame) {
            match update {
                LcEvent::Internal(update) => p.update_loudness(update).unwrap(),
                LcEvent::Target(target) => p.set_loudness_target_db(target).unwrap(),
            }
        }
    }
    pub(super) fn renderer(&self, p: &mut SpatialRenderer, frame: usize) {
        for (_, model, controls) in self.device.iter().filter(|r| r.0 == frame) {
            if let Some(model) = model {
                p.set_device_profile(model.clone()).unwrap();
            }
            p.set_device_controls(*controls).unwrap();
        }
        for &(_, update) in self.loudness.iter().filter(|r| r.0 == frame) {
            match update {
                LcEvent::Internal(update) => p.update_loudness(update).unwrap(),
                LcEvent::Target(target) => p.set_loudness_target_db(target).unwrap(),
            }
        }
    }
}
