// Original implementation retained only as a behavior and CPU reference.
use super::*;

fn reference_primary_candidates(
    sidecars: Vec<Candidate>,
    embedded: &[String],
    artist: Option<&str>,
) -> (Vec<Candidate>, &'static str) {
    let embedded: Vec<_> = embedded
        .iter()
        .filter_map(|raw| Candidate::parse(raw, artist))
        .collect();
    if sidecars.is_empty() {
        return (embedded, "embedded");
    }
    if let Some(index) = best(&sidecars) {
        let sidecar = &sidecars[index];
        if embedded.iter().any(|candidate| {
            candidate.lines.iter().any(|line| line.structured)
                && reference_compatibility_body(&lyric_native::export::format(
                    &candidate.lines,
                    &candidate.raw,
                    &Default::default(),
                )) == reference_compatibility_body(&sidecar.raw)
        }) {
            // Keep only matching rich originals; unrelated alternate tags must
            // not win by rank or donate fields to the selected document.
            let matching = embedded
                .into_iter()
                .filter(|candidate| {
                    candidate.lines.iter().any(|line| line.structured)
                        && reference_compatibility_body(&lyric_native::export::format(
                            &candidate.lines,
                            &candidate.raw,
                            &Default::default(),
                        )) == reference_compatibility_body(&sidecar.raw)
                })
                .collect();
            return (matching, "embedded");
        }
    }
    (sidecars, "sidecar")
}

fn reference_compatibility_body(raw: &str) -> String {
    raw.lines()
        .filter(|line| {
            let line = line.trim();
            !line.is_empty()
                && !["ti", "ar", "al", "by"]
                    .iter()
                    .any(|key| line.starts_with(&format!("[{key}:")) && line.ends_with(']'))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

fn fixture(line_count: usize) -> (String, Vec<String>) {
    let mut xml = String::from("<tt><body><div>");
    for i in 0..line_count {
        xml.push_str(&format!(
            "<p begin=\"{}s\" end=\"{}s\">line {i} &amp; text</p>",
            i * 3 + 1,
            i * 3 + 3
        ));
    }
    xml.push_str("</div></body></tt>");
    let parsed = Candidate::parse(&xml, None).unwrap();
    let generated = lyric_native::export::format(&parsed.lines, &xml, &Default::default());
    // Plain tag, matching structured tags and unrelated rich tags in stable order.
    let unrelated = xml.replace("line ", "other ");
    (
        generated.clone(),
        vec![generated, unrelated, xml.clone(), xml],
    )
}

fn snapshot(result: (Vec<Candidate>, &'static str)) -> Value {
    json!({"source":result.1,"candidates":result.0.into_iter().map(|candidate|
        json!({"raw":candidate.raw,"lines":candidate.lines})
    ).collect::<Vec<_>>()})
}

#[test]
fn borrowed_companion_lines_match_original_normalization() {
    let cases = [
        "",
        "\n\r\n \t\n",
        "[ti:Song]\n[ar:Artist]\n[al:Album]\n[by:Author]",
        "[00:01.000]text",
        "[00:01.000]text\n",
        "[00:01.000]text\r\n",
        "\n[ti:Song]\r\n[00:01.000]text\n  \n",
        " [00:01.000]text",
        "[00:01.000]text ",
        "[TI:Song]\n[00:01.000]text",
        "[offset:100]\n[00:01.000]text",
        "[ti:unclosed\n[00:01.000]text",
        "[00:01.000]text\n[00:02.000]next",
        "[00:02.000]next\n[00:01.000]text",
        "[00:01.000]空 & <text>\u{2028}end",
        " \t[ti:Song]\t \n[00:01.000]text",
        "[ti:Song] trailing\n[00:01.000]text",
        "[00:01.000]text\r",
    ];
    for left in cases {
        for right in cases {
            assert_eq!(
                compatibility_lines(left).eq(compatibility_lines(right)),
                reference_compatibility_body(left) == reference_compatibility_body(right),
                "left={left:?}, right={right:?}"
            );
        }
    }
}

#[test]
fn companion_selection_matches_original_for_multiple_tags_and_edits() {
    let (generated, tags) = fixture(8);
    let sidecars = [
        vec![],
        vec![generated.clone()],
        vec![format!(
            "[ti:Song]\r\n\r\n{}",
            generated.replace('\n', "\r\n")
        )],
        vec![generated.replace("line 0", "edited")],
        vec![generated.replace("00:01.000", "00:01.250")],
        vec![format!(" {generated}")],
        vec!["[00:01.00]standalone".into(), generated],
    ];
    let tag_sets = [
        vec![],
        vec!["broken".into()],
        tags.clone(),
        tags.iter().rev().cloned().collect(),
        vec![tags[1].clone()],
        vec![tags[0].clone()],
    ];
    for raw_sidecars in &sidecars {
        for tags in &tag_sets {
            let candidates = || {
                raw_sidecars
                    .iter()
                    .filter_map(|raw| Candidate::parse(raw, None))
                    .collect()
            };
            let expected = snapshot(reference_primary_candidates(candidates(), tags, None));
            assert_eq!(
                snapshot(primary_candidates(candidates(), tags, None)),
                expected
            );
        }
    }
}

#[test]
#[ignore = "isolated host CPU comparison; run explicitly with --nocapture"]
fn companion_matching_cpu_comparison() {
    use std::{hint::black_box, time::Instant};
    let (generated, tags) = fixture(300);
    for (name, raw) in [
        ("matching", generated.clone()),
        ("edited", generated.replace("line 0", "edited")),
    ] {
        let run = |candidate: bool| {
            let start = Instant::now();
            for _ in 0..100 {
                let sidecars = vec![Candidate::parse(black_box(&raw), None).unwrap()];
                let result = if candidate {
                    primary_candidates(sidecars, black_box(&tags), None)
                } else {
                    reference_primary_candidates(sidecars, black_box(&tags), None)
                };
                black_box(result);
            }
            start.elapsed()
        };
        run(false);
        run(true);
        let mut original = Vec::new();
        let mut optimized = Vec::new();
        for i in 0..5 {
            let (a, b) = if i % 2 == 0 {
                (run(false), run(true))
            } else {
                let b = run(true);
                (run(false), b)
            };
            original.push(a);
            optimized.push(b);
        }
        original.sort();
        optimized.sort();
        eprintln!(
            "{name}: 100 selections, 300 lines, 4 tags; median original={:?}, optimized={:?}",
            original[2], optimized[2]
        );
    }
}
