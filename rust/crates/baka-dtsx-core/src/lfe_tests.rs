use super::*;

#[derive(Default)]
struct Writer(Vec<bool>);
impl Writer {
    fn bits(&mut self, value: u32, width: u8) {
        for i in (0..width).rev() {
            self.0.push(value & (1 << i) != 0);
        }
    }
    fn uint(&mut self, value: u32, alphabet: u32) {
        assert!(value < alphabet);
        let short = alphabet.ilog2() as u8;
        let short_count = (1 << (short + 1)) - alphabet;
        if value < short_count {
            self.bits(value, short);
        } else {
            self.bits(value + short_count, short + 1);
        }
    }
    fn golomb(&mut self, value: u32, resolution: u8, k: u8) {
        assert!(value < 1 << resolution);
        if k + 1 >= resolution {
            self.bits(value, resolution);
        } else {
            self.bits(value & ((1 << k) - 1), k);
            self.0
                .extend(std::iter::repeat_n(false, (value >> k) as usize));
            if value >> k != ((1 << resolution) - 1) >> k {
                self.0.push(true);
            }
        }
    }
    fn bytes(&self) -> Vec<u8> {
        self.0
            .chunks(8)
            .map(|bits| {
                bits.iter()
                    .enumerate()
                    .fold(0, |v, (i, &b)| v | (u8::from(b) << (7 - i)))
            })
            .collect()
    }
}

fn mapped(value: i32) -> u32 {
    if value < 0 {
        value.unsigned_abs() * 2 - 1
    } else {
        value as u32 * 2
    }
}

fn payload(
    resolution: u8,
    savings: u8,
    dbnorm: u8,
    lar: [i16; 2],
    k: u8,
    values: [i32; 16],
) -> Writer {
    let mut w = Writer::default();
    w.uint(u32::from((resolution - 8) / 2), 3);
    w.bits(u32::from(if savings == 0 { 0 } else { savings - 1 }), 2);
    w.bits(u32::from(dbnorm), 6);
    let effective = if savings != 0 {
        for index in lar {
            w.uint(mapped(i32::from(index)), 255);
        }
        resolution - savings
    } else if dbnorm > 45 {
        resolution - 4
    } else {
        resolution
    };
    if savings != 0 || dbnorm < 61 {
        w.uint(u32::from(k), u32::from(effective));
        for value in values {
            w.golomb(mapped(value), effective, k);
        }
    }
    w
}

#[test]
fn uniform_codes_cover_every_symbol_and_short_long_boundary() {
    for alphabet in [1, 3, 4, 5, 6, 8, 10, 12, 255] {
        let mut w = Writer::default();
        for value in 0..alphabet {
            w.uint(value, alphabet);
        }
        let data = w.bytes();
        let mut b = Bits::new(&data, 0);
        for value in 0..alphabet {
            assert_eq!(uniform(&mut b, alphabet), Ok(value));
        }
        assert_eq!(b.position, w.0.len());
    }
    // Alphabet 3's complete codebook is 0, 10, 11.
    assert_eq!(uniform(&mut Bits::new(&[0b0110_0000], 0), 3), Ok(0));
    assert_eq!(uniform(&mut Bits::new(&[0b1000_0000], 0), 3), Ok(1));
    assert_eq!(uniform(&mut Bits::new(&[0b1100_0000], 0), 3), Ok(2));
}

#[test]
fn golomb_extremes_and_unterminated_maximum_quotient() {
    for resolution in 4..=12 {
        for k in 0..resolution {
            let max = (1 << resolution) - 1;
            for value in [0, 1, (1 << k) - 1, 1 << k, max / 2, max - 1, max] {
                let mut w = Writer::default();
                w.golomb(value, resolution, k);
                let data = w.bytes();
                let mut b = Bits::new(&data, 0);
                assert_eq!(golomb(&mut b, resolution, k), Ok(value));
                assert_eq!(b.position, w.0.len());
            }
        }
    }
    // n=16,k=1,value=7: remainder 1, quotient 0001. Maximum 15: 1 + seven zeros.
    assert_eq!(golomb(&mut Bits::new(&[0b1000_1000], 0), 4, 1), Ok(7));
    let mut bits = Bits::new(&[0b1000_0000], 0);
    assert_eq!(golomb(&mut bits, 4, 1), Ok(15));
    assert_eq!(bits.position, 8);
}

#[test]
fn all_resolutions_modes_and_gain_boundaries() {
    let mut pcm = [0.0; LFE_SAMPLES];
    for resolution in [8, 10, 12] {
        for savings in [0, 2, 3, 4] {
            for dbnorm in [0, 1, 2, 3, 45, 46, 60, 61, 62, 63] {
                let w = payload(resolution, savings, dbnorm, [-127, 127], 0, [-1; 16]);
                let f = LfeDecoder::new()
                    .decode_into(&w.bytes(), 0, &mut pcm)
                    .unwrap();
                let mode = if savings > 0 {
                    LfeMode::Predictive
                } else if dbnorm <= 45 {
                    LfeMode::Absolute
                } else if dbnorm <= 60 {
                    LfeMode::Reduced
                } else {
                    LfeMode::Synthetic
                };
                assert_eq!(
                    (f.mode, f.resolution, f.savings, f.dbnorm),
                    (mode, resolution, savings, dbnorm)
                );
                assert_eq!(f.encoded_bits, w.0.len());
                assert!(pcm.iter().all(|v| v.is_finite()));
                if matches!(mode, LfeMode::Absolute | LfeMode::Reduced) {
                    let effective = resolution - if mode == LfeMode::Reduced { 4 } else { 0 };
                    let expected = -4.48_f64
                        / (2.0_f64.powf(f64::from(dbnorm) / 3.0)
                            * 2.0_f64.powi(i32::from(effective) - 1));
                    assert!((f64::from(f.decimated[0]) - expected).abs() <= expected.abs() * 2e-7);
                }
            }
        }
    }
}

#[test]
fn predictor_uses_previous_frame_samples_and_signed_lar() {
    let mut decoder = LfeDecoder::new();
    let mut pcm = [0.0; LFE_SAMPLES];
    let mut excitation = [0; 16];
    excitation[14] = 1;
    excitation[15] = -2;
    decoder
        .decode_into(
            &payload(8, 0, 0, [0; 2], 7, excitation).bytes(),
            0,
            &mut pcm,
        )
        .unwrap();
    // LAR 1 = 3070/65536, LAR -2 = -5110/65536, using independent Q16 constants.
    assert_eq!(LAR_Q16[1..3], [3070, 5110]);
    let f = decoder
        .decode_into(&payload(8, 2, 0, [1, -2], 5, [0; 16]).bytes(), 0, &mut pcm)
        .unwrap();
    let (r0, r1) = (3070.0_f32 / 65536.0, -5110.0_f32 / 65536.0);
    let (mut prior2, mut prior1) = (4.48_f32 / 128.0, -2.0 * (4.48_f32 / 128.0));
    for x in f.decimated {
        let next = -(r0 * (1.0 + r1) * prior1) - r1 * prior2;
        assert_eq!(x, next);
        prior2 = prior1;
        prior1 = next;
    }
}

#[test]
fn interpolation_impulse_order_history_and_tail() {
    let mut decoder = LfeDecoder::new();
    let mut pcm = [0.0; LFE_SAMPLES];
    let mut impulse = [0; 16];
    impulse[0] = 1;
    let step = 4.48_f32 / 128.0;
    let mut whole = Vec::new();
    for values in [impulse, [0; 16], [0; 16]] {
        decoder
            .decode_into(&payload(8, 0, 0, [0; 2], 7, values).bytes(), 0, &mut pcm)
            .unwrap();
        whole.extend_from_slice(&pcm);
    }
    assert!(whole[..512].iter().all(|&v| v == 0.0));
    for i in 0..1024 {
        assert_eq!(
            whole[512 + i],
            step * FIR_HALF[if i < 512 { i } else { 1023 - i }]
        );
    }
    assert!(whole[1536..].iter().all(|&v| v == 0.0));
}

#[test]
fn synthetic_seed_is_local_and_silence_is_exact() {
    let noise_payload = payload(8, 0, 61, [0; 2], 0, [0; 16]).bytes();
    let silence = payload(8, 0, 63, [0; 2], 0, [0; 16]).bytes();
    let mut pcm = [0.0; LFE_SAMPLES];
    let mut a = LfeDecoder::new();
    let expected = a.decode_into(&noise_payload, 12345, &mut pcm).unwrap();
    let other = LfeDecoder::new()
        .decode_into(&noise_payload, 54321, &mut pcm)
        .unwrap();
    assert_ne!(expected.decimated, other.decimated);
    let repeated = a.decode_into(&noise_payload, 12345, &mut pcm).unwrap();
    assert_eq!(expected.decimated, repeated.decimated);
    let silent = a.decode_into(&silence, 12345, &mut pcm).unwrap();
    assert!(silent.decimated.iter().all(|&v| v == 0.0));
    let mut seed = 0x1234_5678;
    for _ in 0..10000 {
        assert!((-1.0..1.0).contains(&noise(&mut seed)));
    }
}

#[test]
fn truncation_trailing_bytes_and_reset_are_transactional() {
    let data = payload(12, 2, 20, [2, -10], 4, [6; 16]).bytes();
    let mut decoder = LfeDecoder::new();
    let mut pcm = [0.0; LFE_SAMPLES];
    decoder.decode_into(&data, 5, &mut pcm).unwrap();
    let state = decoder.history;
    for end in 0..data.len() {
        pcm.fill(77.0);
        assert!(matches!(
            decoder.decode_into(&data[..end], 0, &mut pcm),
            Err(LfeError::NeedMoreData { .. })
        ));
        assert_eq!(decoder.history, state);
        assert_eq!(pcm, [77.0; LFE_SAMPLES]);
    }
    let mut trailing = data.clone();
    trailing.push(0);
    assert!(matches!(
        decoder.decode_into(&trailing, 0, &mut pcm),
        Err(LfeError::Invalid(_))
    ));
    assert_eq!(decoder.history, state);
    assert_eq!(pcm, [77.0; LFE_SAMPLES]);
    decoder.reset();
    let reset = decoder.decode_into(&data, 5, &mut pcm).unwrap();
    let actual = pcm;
    assert_eq!(
        LfeDecoder::new().decode_into(&data, 5, &mut pcm).unwrap(),
        reset
    );
    assert_eq!(actual, pcm);
}

#[test]
fn malformed_input_has_bounded_work_and_no_partial_output() {
    let mut seed = 0x1357_2468_u32;
    let mut decoder = LfeDecoder::new();
    let mut pcm = [42.0; LFE_SAMPLES];
    for length in 0..5000 {
        let mut bytes = vec![0; length % 200];
        for byte in &mut bytes {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            *byte = (seed >> 24) as u8;
        }
        pcm.fill(42.0);
        let prior = decoder.history;
        if decoder.decode_into(&bytes, seed, &mut pcm).is_err() {
            assert_eq!(decoder.history, prior);
            assert_eq!(pcm, [42.0; LFE_SAMPLES]);
        } else {
            assert!(pcm.iter().all(|v| v.is_finite()));
        }
    }
    assert!(matches!(
        decoder.decode_into(&vec![0; 65536], 0, &mut pcm),
        Err(LfeError::Invalid("payload size"))
    ));
    // Long unary quotients still terminate at the resolution-dependent maximum.
    assert!(decoder.decode_into(&vec![0; 65535], 0, &mut pcm).is_err());
}
