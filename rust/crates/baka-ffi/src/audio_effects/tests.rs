use super::*;
#[test]
fn durable_roundtrip_failure_and_corrupt_restore() {
    let dir = tempfile::tempdir().unwrap();
    let mut s = Store::default();
    execute(
        &mut s,
        Command::Open {
            directory: dir.path().into(),
        },
    )
    .unwrap();
    let mut p = Preferences::default();
    p.hall_enabled = true;
    execute(
        &mut s,
        Command::Set {
            preferences: p.clone(),
        },
    )
    .unwrap();
    let mut r = Store::default();
    execute(
        &mut r,
        Command::Open {
            directory: dir.path().into(),
        },
    )
    .unwrap();
    assert_eq!(r.saved.preferences, p);
    std::fs::remove_file(dir.path().join("effects.json")).unwrap();
    std::fs::create_dir(dir.path().join("effects.json")).unwrap();
    p.room_size = 0.2;
    assert!(execute(&mut s, Command::Set { preferences: p }).is_err());
    assert_eq!(s.saved.preferences.room_size, 0.9);
    std::fs::remove_dir(dir.path().join("effects.json")).unwrap();
    std::fs::write(dir.path().join("effects.json"), b"broken").unwrap();
    let mut r = Store::default();
    execute(
        &mut r,
        Command::Open {
            directory: dir.path().into(),
        },
    )
    .unwrap();
    assert!(r.restore_error);
    assert_eq!(
        std::fs::read(dir.path().join("effects.json")).unwrap(),
        b"broken"
    );
}
#[test]
fn strict_import_and_export() {
    let p = Preferences::default();
    for format in ["json", "autoeq"] {
        let s = preset::export(&p, format).unwrap();
        let r = preset::parse("Test", &s).unwrap();
        assert_eq!(r.bands, p.bands);
        assert_eq!(r.preamp_db, p.preamp_db)
    }
    for text in [
        "Preamp: -4 dB\nFilter 1: ON PK Fc 1000 Hz Gain 6 dB Q 1\nJunk",
        "Preamp: NaN dB",
        "{}",
    ] {
        assert!(preset::parse("Test", text).is_err())
    }
    assert!(preset::parse("Test", &" ".repeat(65537)).is_err());
    assert!(preset::builtins().iter().all(|p| p.validate().is_ok()));
}
#[test]
fn failed_import_is_atomic() {
    let d = tempfile::tempdir().unwrap();
    let mut s = Store::default();
    execute(
        &mut s,
        Command::Open {
            directory: d.path().into(),
        },
    )
    .unwrap();
    assert!(
        execute(
            &mut s,
            Command::Import {
                name: "Bad".into(),
                text: "Filter 1: ON PK Fc 1000 Hz Gain 4 dB Q 1\nBad".into()
            }
        )
        .is_err()
    );
    assert!(s.saved.presets.is_empty());
    assert_eq!(s.saved.preferences, Preferences::default());
}
#[test]
fn pcm_bypass_response_and_segmentation() {
    let mut p = Preferences::default();
    let src: Vec<f32> = (0..16000).map(|i| (i as f32 * 0.1).sin() * 0.1).collect();
    let mut s = dsp::Session::new(96000, 2, p.clone()).unwrap();
    let mut out = src.clone();
    s.process(&mut out, &p);
    assert_eq!(out, src);
    p.equalizer_enabled = true;
    p.preamp_db = -6.;
    p.bands[2].gain_db = 6.;
    let response = dsp::response(&p, 48000);
    let center = response
        .iter()
        .min_by(|a, b| (a[0] - 1000.).abs().total_cmp(&(b[0] - 1000.).abs()))
        .unwrap();
    assert!(center[1].abs() < 0.1);
    let mut a = dsp::Session::new(48000, 2, p.clone()).unwrap();
    let mut b = dsp::Session::new(48000, 2, p.clone()).unwrap();
    let mut whole = src.clone();
    let mut parts = src.clone();
    a.process(&mut whole, &p);
    for chunk in parts.chunks_mut(158) {
        b.process(chunk, &p)
    }
    assert_eq!(whole, parts);
    assert_ne!(whole, src);
}
#[test]
fn effects_stable_and_independent_for_all_rates() {
    for rate in [8000, 44100, 48000, 96000, 192000, 384000] {
        for effect in 0..4 {
            let mut p = Preferences::default();
            match effect {
                0 => p.hall_enabled = true,
                1 => p.reverb_enabled = true,
                2 => p.compressor_enabled = true,
                _ => p.loudness_enabled = true,
            };
            let mut s = dsp::Session::new(rate, 1, p.clone()).unwrap();
            let mut out = vec![0.7; rate as usize / 2];
            out[0] = 8.;
            s.process(&mut out, &p);
            assert!(out.iter().all(|v| v.is_finite() && v.abs() <= 1.));
            assert!(out.iter().skip(1).any(|v| (*v - 0.7).abs() > 0.01));
        }
    }
}
#[test]
fn all_filter_types_and_pre_post_gain() {
    for kind in [
        Filter::Peaking,
        Filter::LowShelf,
        Filter::HighShelf,
        Filter::LowPass,
        Filter::HighPass,
    ] {
        let mut p = Preferences::default();
        p.equalizer_enabled = true;
        p.bands[0].r#type = kind;
        p.bands[0].gain_db = 8.;
        assert!(dsp::response(&p, 48000).iter().all(|v| v[1].is_finite()));
    }
    let mut p = Preferences::default();
    p.equalizer_enabled = true;
    p.preamp_db = -6.;
    p.postamp_db = -6.;
    assert!(
        dsp::response(&p, 48000)
            .iter()
            .all(|v| (v[1] + 12.).abs() < 1e-8)
    );
}

#[test]
fn live_updates_keep_bypass_exact_and_compressor_matches_reference_parameters() {
    let mut p = Preferences::default();
    p.compressor_enabled = true;
    let mut session = dsp::Session::new(48000, 2, p.clone()).unwrap();
    let mut loud = vec![0.7; 96000];
    session.process(&mut loud, &p);
    let input_db = 20. * 0.7_f64.log10();
    let expected = 10f64.powf((-15. + (input_db + 15.) / 3. + 5.) / 20.);
    assert!((loud.last().unwrap() - expected as f32).abs() < 0.001);
    p.compressor_enabled = false;
    p.equalizer_enabled = true;
    p.preamp_db = -6.;
    let mut changed = vec![0.2; 9600];
    session.process(&mut changed, &p);
    assert!((changed.last().unwrap() - 0.2 * 10f32.powf(-6. / 20.)).abs() < 0.0001);
    p.equalizer_enabled = false;
    let original = vec![0.123456; 100];
    let mut bypass = original.clone();
    session.process(&mut bypass, &p);
    assert_eq!(bypass, original);
}
#[test]
fn loudness_targets_change_real_level_and_silence_is_not_amplified() {
    let rate = 8000;
    let source: Vec<f32> = (0..rate * 8)
        .map(|i| (2. * std::f64::consts::PI * 1000. * i as f64 / rate as f64).sin() as f32 * 0.1)
        .collect();
    let mut levels = vec![];
    for target in [-14, -16, -18] {
        let mut p = Preferences::default();
        p.loudness_enabled = true;
        p.target_lufs = target;
        let mut session = dsp::Session::new(rate, 1, p.clone()).unwrap();
        let mut out = source.clone();
        session.process(&mut out, &p);
        let energy = out[out.len() - rate as usize..]
            .iter()
            .map(|v| (*v as f64).powi(2))
            .sum::<f64>()
            / rate as f64;
        levels.push(10. * energy.log10());
        let mut silence = vec![0.; rate as usize];
        session.process(&mut silence, &p);
        assert!(silence.iter().all(|v| *v == 0.));
    }
    assert!((levels[0] - levels[1] - 2.).abs() < 0.1);
    assert!((levels[1] - levels[2] - 2.).abs() < 0.1);
}
#[test]
fn selected_import_restores_and_reexports_without_losing_filters() {
    let d = tempfile::tempdir().unwrap();
    let mut store = Store::default();
    execute(
        &mut store,
        Command::Open {
            directory: d.path().into(),
        },
    )
    .unwrap();
    let mut p = Preferences::default();
    p.preamp_db = -5.;
    p.postamp_db = 2.;
    p.bands[0].enabled = false;
    let text = preset::export(&p, "json").unwrap();
    assert!(preset::export(&p, "autoeq").is_err());
    execute(
        &mut store,
        Command::Import {
            name: "Custom".into(),
            text,
        },
    )
    .unwrap();
    assert_eq!(store.saved.preferences.bands, p.bands);
    execute(
        &mut store,
        Command::SelectPreset {
            id: "builtin.original".into(),
        },
    )
    .unwrap();
    execute(
        &mut store,
        Command::SelectPreset {
            id: "imported-1".into(),
        },
    )
    .unwrap();
    assert_eq!(store.saved.preferences.postamp_db, 2.);
    let mut restored = Store::default();
    execute(
        &mut restored,
        Command::Open {
            directory: d.path().into(),
        },
    )
    .unwrap();
    assert_eq!(restored.saved.presets.len(), 1);
    assert_eq!(restored.saved.preferences, store.saved.preferences);
    assert_eq!(preset::builtins().len(), 38);
}
#[test]
fn strict_preference_limits_and_unknown_json_fields() {
    let mut p = Preferences::default();
    p.bands = vec![p.bands[0].clone(); 16];
    assert!(p.validate().is_ok());
    p.bands.push(p.bands[0].clone());
    assert!(p.validate().is_err());
    p = Preferences::default();
    p.bands[0].q = f64::NAN;
    assert!(p.validate().is_err());
    let mut raw = json!({"op":"set","preferences":Preferences::default()});
    raw["preferences"]["unknown"] = json!(true);
    assert!(serde_json::from_value::<Command>(raw).is_err());
}

#[test]
fn catalog_storage_limit_is_atomic() {
    let d = tempfile::tempdir().unwrap();
    let mut s = Store::default();
    execute(
        &mut s,
        Command::Open {
            directory: d.path().into(),
        },
    )
    .unwrap();
    let mut excessive = s.saved.clone();
    let mut preset = preset::builtins().remove(0);
    preset.name = "a".repeat(600000);
    excessive.presets.push(preset);
    assert_eq!(
        persist(&mut s, excessive).unwrap_err(),
        "audio_effects_storage_limit"
    );
    assert!(s.saved.presets.is_empty());
    assert!(!d.path().join("effects.json").exists());
}
#[test]
fn sixteen_extreme_filters_remain_finite_across_live_reconfiguration() {
    for rate in [8000, 48000, 384000] {
        let mut p = Preferences::default();
        p.equalizer_enabled = true;
        p.preamp_db = 24.;
        p.postamp_db = 24.;
        p.bands = vec![
            Band {
                r#type: Filter::Peaking,
                frequency_hz: 20000.,
                gain_db: 24.,
                q: 20.,
                enabled: true
            };
            16
        ];
        let mut session = dsp::Session::new(rate, 2, p.clone()).unwrap();
        let mut source: Vec<f32> = (0..16000).map(|i| (i as f32 * 0.1).sin() * 0.8).collect();
        session.process(&mut source, &p);
        assert!(source.iter().all(|v| v.is_finite() && v.abs() <= 1.));
        p.bands.iter_mut().for_each(|b| {
            b.r#type = Filter::LowShelf;
            b.frequency_hz = 20.;
            b.q = 0.1;
            b.gain_db = -24.;
        });
        session.process(&mut source, &p);
        assert!(source.iter().all(|v| v.is_finite() && v.abs() <= 1.));
    }
}

#[test]
fn toggled_delays_do_not_replay_stale_audio() {
    for hall in [true, false] {
        let mut p = Preferences::default();
        p.hall_enabled = hall;
        p.reverb_enabled = !hall;
        let mut session = dsp::Session::new(48000, 1, p.clone()).unwrap();
        let mut impulse = vec![0.; 4800];
        impulse[0] = 0.5;
        session.process(&mut impulse, &p);
        let on = p.clone();
        p.hall_enabled = false;
        p.reverb_enabled = false;
        let mut dry_silence = vec![0.; 48000];
        session.process(&mut dry_silence, &p);
        assert!(dry_silence.iter().all(|v| *v == 0.));
        let mut resumed = vec![0.; 4800];
        session.process(&mut resumed, &on);
        assert!(resumed.iter().all(|v| *v == 0.));
    }
}

#[test]
fn retried_import_reuses_identity_while_changed_same_name_remains_distinct() {
    let d = tempfile::tempdir().unwrap();
    let mut s = Store::default();
    execute(
        &mut s,
        Command::Open {
            directory: d.path().into(),
        },
    )
    .unwrap();
    let mut p = Preferences::default();
    let text = preset::export(&p, "json").unwrap();
    for _ in 0..2 {
        execute(
            &mut s,
            Command::Import {
                name: "Retry".into(),
                text: text.clone(),
            },
        )
        .unwrap();
    }
    assert_eq!(s.saved.presets.len(), 1);
    assert_eq!(s.saved.presets[0].id, "imported-1");
    p.preamp_db = -2.;
    execute(
        &mut s,
        Command::Import {
            name: "Retry".into(),
            text: preset::export(&p, "json").unwrap(),
        },
    )
    .unwrap();
    assert_eq!(s.saved.presets.len(), 2);
    assert_eq!(s.saved.preferences.preamp_db, -2.);
}
#[test]
fn response_supports_actual_sample_rate_and_bounds_nyquist() {
    let mut s = Store::default();
    let result = execute(
        &mut s,
        Command::Response {
            sample_rate: Some(8000),
        },
    )
    .unwrap();
    assert_eq!(result["sampleRate"], 8000);
    assert!(
        result["points"].as_array().unwrap().last().unwrap()[0]
            .as_f64()
            .unwrap()
            <= 3920.00001
    );
    assert!(
        execute(
            &mut s,
            Command::Response {
                sample_rate: Some(0)
            }
        )
        .is_err()
    );
}

#[test]
fn all_effects_enabled_avoids_hard_clipping_and_is_chunk_invariant() {
    const RATE: u32 = 48_000;
    let mut p = Preferences::default();
    p.equalizer_enabled = true;
    p.bands[0].gain_db = 5.;
    p.bands[2].gain_db = 3.;
    p.hall_enabled = true;
    p.reverb_enabled = true;
    p.compressor_enabled = true;
    p.loudness_enabled = true;

    let source: Vec<f32> = (0..RATE as usize * 2)
        .map(|i| {
            let phase = 2. * std::f64::consts::PI * 997. * i as f64 / RATE as f64;
            (phase.sin() * 0.98) as f32
        })
        .collect();
    let mut whole = source.clone();
    let mut one_session = dsp::Session::new(RATE, 2, p.clone()).unwrap();
    one_session.process(&mut whole, &p);
    let peak = whole.iter().map(|sample| sample.abs()).fold(0., f32::max);
    assert!(
        whole
            .iter()
            .all(|sample| sample.is_finite() && sample.abs() < 0.999_999)
    );
    assert!(peak <= 10_f32.powf(-1. / 20.) + 1e-6);
    assert!(whole.iter().any(|sample| sample.abs() > 0.5));

    let mut segmented = source;
    let mut chunked_session = dsp::Session::new(RATE, 2, p.clone()).unwrap();
    for chunk in segmented.chunks_mut(514) {
        chunked_session.process(chunk, &p);
    }
    assert_eq!(whole, segmented);
}
