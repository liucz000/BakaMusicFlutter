//! Effect timing from JIZURA 0.13.0 src/08_planner.js `durs` (MIT).
//! Durations are in seconds; word/vocal timestamps are never modified.

// Match J.clamp even when an extremely short phrase reverses min/max.
fn clamp(x: f64, low: f64, high: f64) -> f64 {
    if x < low {
        low
    } else if x > high {
        high
    } else {
        x
    }
}

/// The reference counts Unicode code points after ECMAScript /\s+/ removal,
/// independently of the grapheme clusters used to animate and paint words.
pub(crate) fn character_count(text: &str) -> usize {
    text.chars()
        .filter(|c| {
            !matches!(*c,
                '\u{0009}'..='\u{000d}' | '\u{0020}' | '\u{00a0}' | '\u{1680}' |
                '\u{2000}'..='\u{200a}' | '\u{2028}' | '\u{2029}' | '\u{202f}' |
                '\u{205f}' | '\u{3000}' | '\u{feff}'
            )
        })
        .count()
}

pub(crate) fn durations(enter: &str, exit: &str, duration: f64, characters: usize) -> [f64; 2] {
    let duration = if duration.is_finite() && duration > 0. {
        duration
    } else {
        1e-6
    };
    let mut entrance = match enter {
        "cut" => 0.12,
        "type" => clamp(characters as f64 * 0.055 + 0.1, 0.15, duration * 0.65),
        "domino" | "squashDrop" | "rubber" | "spiralIn" => clamp(duration * 0.42, 0.15, 0.75),
        "bounceBig" => clamp(duration * 0.5, 0.2, 0.95),
        "fadeStagger" | "waveIn" => clamp(duration * 0.45, 0.15, 0.85),
        "magnet" => clamp(duration * 0.48, 0.2, 0.85),
        "springIn" => clamp(duration * 0.45, 0.2, 0.8),
        "rockSettle" => clamp(duration * 0.5, 0.22, 0.9),
        "stopMotion" => clamp(duration * 0.45, 0.25, 0.8),
        _ => clamp(duration * 0.36, 0.12, 0.6),
    };
    let mut outgoing = if exit == "cut" {
        0.
    } else {
        clamp(duration * 0.3, 0.14, 0.55)
    };
    if entrance + outgoing > duration * 0.92 {
        let factor = duration * 0.92 / (entrance + outgoing);
        entrance *= factor;
        outgoing *= factor;
    }
    [entrance, outgoing]
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn durations_and_codepoint_counts_match_executed_reference_planner() {
        let data: serde_json::Value = serde_json::from_str(include_str!(
            "../../../../reference/jizura/timing-fixtures.json"
        ))
        .unwrap();
        for case in data["durations"].as_array().unwrap() {
            let duration = case["duration"].as_f64().unwrap();
            let values = durations(
                case["enter"].as_str().unwrap(),
                case["exit"].as_str().unwrap(),
                duration,
                case["characters"].as_u64().unwrap() as usize,
            );
            for (i, value) in values.iter().enumerate() {
                let expected = case["values"][i].as_f64().unwrap();
                assert!(
                    (value - expected).abs() < 1e-12,
                    "{case} [{i}]: {value} != {expected}"
                );
                assert!(value.is_finite() && *value >= 0.);
            }
            assert!(values.iter().sum::<f64>() <= duration * 0.92 + 1e-12);
        }
        for case in data["text"].as_array().unwrap() {
            assert_eq!(
                character_count(case["text"].as_str().unwrap()),
                case["characters"].as_u64().unwrap() as usize,
                "{case}"
            );
        }
    }
}
