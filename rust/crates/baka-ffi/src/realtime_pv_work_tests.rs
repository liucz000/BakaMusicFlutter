//! Full-frame equivalence for skipping overwritten glyph calculations.
use super::*;
use crate::realtime_pv_audio::Observation;

fn geometry(count: usize) -> glyph::Geometry {
    let mut values = vec![100., 1000., 300.];
    for i in 0..count {
        values.extend_from_slice(&[
            i as f64 * 30.,
            12.,
            28.,
            100.,
            0.,
            i as f64,
            count as f64,
            1.,
            0.,
        ]);
    }
    glyph::Geometry::parse(&values, count).unwrap()
}

fn fixture() -> Plan {
    Plan::new(&json!({"seed":"discarded-work", "lines":[
        {"text":"a\u{301}👩‍💻字ABC", "start":1_000_000, "duration":3_000_000,
         "words":[{"text":"a\u{301}👩‍💻字ABC","start":1_000_000,"duration":3_000_000}]},
        {"text":"background", "start":2_000_000, "duration":3_000_000, "bg":true},
        {"text":"replacement", "start":4_000_000, "duration":2_000_000}
    ]}))
    .unwrap()
}

fn assert_frames_equal(plan: &Plan, times: &[f64], reduced: bool) {
    let mut expected = vec![f64::NAN; SLOTS * plan.stride];
    let mut actual = vec![-123.; SLOTS * plan.stride];
    let audio = Observation {
        available: true,
        bpm: 120.,
        confidence: 0.8,
        energy: 0.7,
        pulse: 0.4,
        beat: 12,
    };
    for &time in times {
        let count = plan.frame_impl::<false>(time, reduced, audio, &mut expected);
        assert_eq!(
            plan.frame_with_audio(time, reduced, audio, &mut actual),
            count
        );
        let difference = expected
            .iter()
            .zip(&actual)
            .position(|(a, b)| a.to_bits() != b.to_bits());
        assert_eq!(
            difference, None,
            "time={time}, reduced={reduced}, entrance={}, hold={}, exit={}",
            plan.cuts[0].entrance, plan.cuts[0].hold, plan.cuts[0].exit
        );
    }
}

#[test]
fn skipping_discarded_work_preserves_complete_frame_bits() {
    let mut plan = fixture();
    for cut in &mut plan.cuts {
        cut.geometry = geometry(cut.shapes.len());
    }
    // Every entrance (including unaffected generic/graphic recipes), hold and
    // exit, with concurrent BG, an outgoing voice, scene retention and seeks.
    for entrance in 0..motion::ENTRANCES.len() {
        for hold in 0..recipes::HOLDS.len() {
            for exit in 0..recipes::EXITS.len() {
                for cut in &mut plan.cuts {
                    cut.entrance = entrance;
                    cut.hold = hold;
                    cut.exit = exit;
                    cut.morph = false;
                    cut.graphics = graphics::KEYS.contains(&motion::ENTRANCES[entrance]);
                }
                assert_frames_equal(
                    &plan,
                    &[
                        0., 1_000_000., 1_120_000., 2_300_000., 4_010_000., 7_000_000., 1_500_000.,
                    ],
                    false,
                );
            }
        }
    }
}

#[test]
fn skipping_discarded_work_preserves_morph_reduced_and_unshaped_frames() {
    let mut plan = fixture();
    for entrance in 0..motion::ENTRANCES.len() {
        for shaped in [false, true] {
            for morph in [false, true] {
                for cut in &mut plan.cuts {
                    cut.entrance = entrance;
                    cut.hold = 4;
                    cut.morph = morph;
                    cut.geometry = if shaped {
                        geometry(cut.shapes.len())
                    } else {
                        glyph::Geometry::default()
                    };
                }
                for reduced in [false, true] {
                    assert_frames_equal(
                        &plan,
                        &[
                            1_010_000., 2_010_000., 4_010_000., 4_210_000., 4_500_000., 1_050_000.,
                        ],
                        reduced,
                    );
                }
            }
        }
    }
}

#[test]
#[ignore = "manual host timing; not a device benchmark"]
fn discarded_glyph_work_measurement() {
    for count in [24, 192] {
        let mut plan = Plan::new(&json!({"seed":"work-benchmark", "lines":[
            {"text":"A".repeat(count),"start":0,"duration":30_000_000}
        ]}))
        .unwrap();
        plan.cuts[0].geometry = geometry(count);
        plan.cuts[0].hold = 4; // wave: identical sin/cos work was performed twice
        for entrance in ["riseMask", "waveIn", "cylinder", "pop"] {
            plan.cuts[0].entrance = motion::ENTRANCES
                .iter()
                .position(|key| *key == entrance)
                .unwrap();
            let mut samples = [Vec::new(), Vec::new()];
            let mut frame = vec![0.; SLOTS * plan.stride];
            let run = |reference: bool, frame: &mut [f64]| {
                for i in 0..2000 {
                    let time = std::hint::black_box(500_000. + i as f64 * 16667.);
                    let plan = std::hint::black_box(&plan);
                    let output = std::hint::black_box(&mut *frame);
                    if reference {
                        plan.frame_impl::<false>(time, false, Observation::default(), output);
                    } else {
                        plan.frame_with_audio(time, false, Observation::default(), output);
                    }
                }
                std::hint::black_box(&*frame);
            };
            for _ in 0..3 {
                run(true, &mut frame);
                run(false, &mut frame);
            }
            for sample in 0..7 {
                for index in if sample % 2 == 0 { [0, 1] } else { [1, 0] } {
                    let started = std::time::Instant::now();
                    run(index == 0, &mut frame);
                    samples[index].push(started.elapsed());
                }
            }
            samples.iter_mut().for_each(|sample| sample.sort());
            eprintln!(
                "PV full frames: glyphs={count} entrance={entrance} frames=2000 original={:?} skip={:?}",
                samples[0][3], samples[1][3]
            );
        }
    }
}
