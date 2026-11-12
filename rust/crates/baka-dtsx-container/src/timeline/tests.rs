use super::*;
use crate::{DtsConfig, Edit, Sample};

fn index(count: usize, scale: u32) -> Mp4Index {
    let duration = (1024 * u64::from(scale) / 48000) as u32;
    Mp4Index {
        track_id: 1,
        timescale: scale,
        movie_timescale: 1000,
        sample_rate_hz: 48000,
        channels: 6,
        config: DtsConfig::parse(&[1, 0, 0, 0, 0, 15, 128, 0]).unwrap(),
        edit: None,
        media_duration_ticks: count as u64 * u64::from(duration),
        source_bytes: 0,
        moov_range: 0..0,
        samples: (0..count)
            .map(|i| Sample {
                offset: 0,
                size: 4,
                dts: i as u64 * u64::from(duration),
                pts: i as i64 * i64::from(duration),
                duration,
                is_sync: i == 0,
            })
            .collect(),
    }
}
fn edit(index: &mut Mp4Index, start: u64, duration: u64) {
    index.edit = Some(Edit {
        media_time: start,
        duration_movie_ticks: duration,
    });
    for packet in &mut index.samples {
        packet.pts -= start as i64;
    }
}

#[test]
fn exact_units_and_seek_grid_across_timescales() {
    for scale in [24000, 48000, 90000, 96000] {
        let t = PcmTimeline::from_index(&index(3, scale)).unwrap();
        assert_eq!(t.source_range(), 0..3072);
        assert_eq!(t.duration_us(), 64000);
        assert_eq!(
            t.seek_target(1025).unwrap(),
            SeekTarget::Sample {
                decoder_sample: 1025,
                packet_index: 1,
                offset_in_packet: 1
            }
        );
        assert_eq!(t.seek_target(3072).unwrap(), SeekTarget::End);
        assert!(t.seek_target(3073).is_err());
    }
}

#[test]
fn edit_inside_packet_clips_both_ends_without_new_audio() {
    let mut index = index(3, 48000);
    edit(&mut index, 1537, 1);
    let t = PcmTimeline::from_index(&index).unwrap();
    assert_eq!(t.source_range(), 1537..1585);
    assert_eq!(t.sample_frames(), 48);
    assert_eq!(t.present(0, 1024).unwrap(), None);
    assert_eq!(
        t.present(1024, 1024).unwrap(),
        Some(PresentationSpan {
            source_offset: 513,
            frames: 48,
            first_sample: 0
        })
    );
    assert_eq!(t.present(2048, 1024).unwrap(), None);
    assert_eq!(
        t.seek_target(7).unwrap(),
        SeekTarget::Sample {
            decoder_sample: 1544,
            packet_index: 1,
            offset_in_packet: 520
        }
    );
}

#[test]
fn fractional_boundaries_are_rounded_once_as_one_interval() {
    let mut index = index(3, 90000);
    index.movie_timescale = 1001;
    edit(&mut index, 1, 7);
    let t = PcmTimeline::from_index(&index).unwrap();
    // Start 0.5333 samples, end 336.1976: select sample instants [1,337).
    assert_eq!(t.source_range(), 1..337);
    assert_eq!(t.sample_frames(), 336);
    let mut samples = 0;
    for start in (0..3072).step_by(7) {
        if let Some(span) = t.present(start as u64, 7.min(3072 - start)).unwrap() {
            assert_eq!(span.first_sample, samples);
            samples += span.frames as u64;
        }
    }
    assert_eq!(samples, 336);
}

#[test]
fn rounded_movie_duration_does_not_append_samples() {
    let mut index = index(10045, 48000);
    edit(&mut index, 0, 214294);
    let t = PcmTimeline::from_index(&index).unwrap();
    assert_eq!(t.source_range(), 0..10286080);
    assert_eq!(t.duration_us(), 214293333);
    assert_eq!(t.sample_at_time_us(214294000), t.sample_frames());
    assert_eq!(t.sample_at_time_us(u64::MAX), t.sample_frames());
}

#[test]
fn microseconds_do_not_accumulate_per_packet_rounding() {
    let t = PcmTimeline::from_index(&index(10045, 48000)).unwrap();
    for sample in [0, 1, 1023, 1024, 5016 * 1024 + 37, 10286080] {
        let us = sample * 1_000_000 / 48000;
        assert_eq!(t.sample_at_time_us(us), sample);
    }
    assert_eq!(t.sample_at_time_us(1), 1);
}

#[test]
fn zero_length_and_fully_trimmed_presentation_have_stable_eof() {
    let mut index = index(3, 48000);
    edit(&mut index, 123, 0);
    let t = PcmTimeline::from_index(&index).unwrap();
    assert_eq!(t.sample_frames(), 0);
    assert_eq!(t.seek_target(0).unwrap(), SeekTarget::End);
    assert_eq!(t.present(0, 3072).unwrap(), None);
    assert_eq!(t.present(3072, 0).unwrap(), None);
    assert!(t.present(3073, 0).is_err());
    assert!(t.present(u64::MAX, 1).is_err());
}

#[test]
fn composition_offsets_and_inconsistent_packet_times_are_rejected() {
    let mut i = index(3, 48000);
    i.samples[1].pts += 1;
    assert!(matches!(
        PcmTimeline::from_index(&i),
        Err(Error::Unsupported(_))
    ));
    i.samples[1].pts -= 1;
    i.samples[1].duration -= 1;
    assert!(PcmTimeline::from_index(&i).is_err());
    i.samples[1].duration += 1;
    i.samples[1].dts += 1;
    assert!(PcmTimeline::from_index(&i).is_err());
    i.samples[1].dts -= 1;
    i.media_duration_ticks += 1;
    assert!(PcmTimeline::from_index(&i).is_err());
}

#[test]
fn unsupported_rates_zero_scales_and_outside_edits_fail() {
    let mut i = index(3, 48000);
    for scale in [0, 1000] {
        i.timescale = scale;
        assert!(PcmTimeline::from_index(&i).is_err());
    }
    i.timescale = 48000;
    i.sample_rate_hz = 44100;
    assert!(PcmTimeline::from_index(&i).is_err());
    i.sample_rate_hz = 48000;
    i.config.frame_duration_ticks = 2048;
    assert!(PcmTimeline::from_index(&i).is_err());
    i.config.frame_duration_ticks = 1024;
    i.movie_timescale = 0;
    assert!(PcmTimeline::from_index(&i).is_err());
    i.movie_timescale = 1000;
    edit(&mut i, 3073, 1);
    assert!(PcmTimeline::from_index(&i).is_err());
}
