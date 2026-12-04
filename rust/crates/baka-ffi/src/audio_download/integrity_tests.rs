use super::*;
use reqwest::header::HeaderValue;

const ORIGINAL_PATTERN: &str = r"(?i)^bytes\s+(\d+)-(\d+)/(\d+)$";

#[test]
fn shared_range_pattern_preserves_original_captures() {
    let original = regex::Regex::new(ORIGINAL_PATTERN).unwrap();
    for range in [
        "bytes 0-9/10",
        " ByTeS\t000-009/010 ",
        "bytes 0-0/1",
        "bytes\u{2003}0-9/10",
        "bytes ٠-٩/١٠",
        "bytes ０-９/１０",
        "bytes 0-9/9223372036854775808",
        "bytes\n0-9/10",
        "bytes 0-9/10\n",
        "",
        "bytes */10",
        "bytes +0-9/10",
        "bytes 0 -9/10",
        "bytes 0-9 /10",
        "bytes 0-9/10 trailing",
        "prefix bytes 0-9/10",
        "bytes 0-9/10\nextra",
    ] {
        let captures = |pattern: &regex::Regex| {
            pattern
                .captures(range.trim())
                .map(|c| [c[1].to_owned(), c[2].to_owned(), c[3].to_owned()])
        };
        assert_eq!(captures(&CONTENT_RANGE), captures(&original), "{range:?}");
    }
}

#[test]
fn shared_pattern_keeps_range_validation_and_errors() {
    for (range, length, existing, expected) in [
        (
            "ByTeS\t500-999/1000",
            "500",
            500,
            Ok((500, Some(500), Some(1000))),
        ),
        ("bytes 0-0/1", "1", 0, Ok((0, Some(1), Some(1)))),
        (
            "bytes 500-999/1000",
            "500",
            499,
            Err("content range mismatch"),
        ),
        (
            "bytes 500-499/1000",
            "0",
            500,
            Err("content range mismatch"),
        ),
        ("bytes 0-9/9", "10", 0, Err("content range mismatch")),
        ("bytes 0-9/10", "9", 0, Err("content length mismatch")),
        (
            "bytes 0-9/9223372036854775808",
            "10",
            0,
            Err("content range overflow"),
        ),
        ("bytes */10", "10", 0, Err("invalid content range")),
        ("bytes +0-9/10", "10", 0, Err("invalid content range")),
    ] {
        let mut headers = HeaderMap::new();
        headers.insert("content-range", HeaderValue::from_str(range).unwrap());
        headers.insert("content-length", HeaderValue::from_str(length).unwrap());
        assert_eq!(
            plan(206, &headers, existing).map(|p| (p.start, p.body, p.total)),
            expected.map_err(invalid),
            "{range:?}"
        );
    }
}

#[test]
fn concurrent_range_plans_share_the_compiled_pattern() {
    std::thread::scope(|scope| {
        let threads: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    let mut headers = HeaderMap::new();
                    headers.insert(
                        "content-range",
                        HeaderValue::from_static("bytes 500-999/1000"),
                    );
                    for _ in 0..100 {
                        let p = plan(206, &headers, 500).unwrap();
                        assert_eq!((p.start, p.body, p.total), (500, Some(500), Some(1000)));
                    }
                })
            })
            .collect();
        for thread in threads {
            thread.join().unwrap();
        }
    });
}

#[test]
#[ignore = "manual regex-stage host benchmark; no timing assertion"]
fn range_pattern_compilation_benchmark() {
    use std::{hint::black_box, time::Instant};
    const ROUNDS: usize = 1000;
    let run = |cached: bool| {
        let mut checksum = 0;
        for _ in 0..ROUNDS {
            let range = black_box("bytes 500-999/1000");
            let compiled;
            let pattern = if cached {
                &*CONTENT_RANGE
            } else {
                compiled = regex::Regex::new(ORIGINAL_PATTERN).unwrap();
                &compiled
            };
            checksum += pattern.captures(range).unwrap()[0].len();
        }
        black_box(checksum)
    };
    let expected = run(false);
    assert_eq!(run(true), expected);
    let mut samples = [Vec::new(), Vec::new()];
    for round in 0..7 {
        for mode in [round % 2, (round + 1) % 2] {
            let start = Instant::now();
            let actual = run(mode == 1);
            let elapsed = start.elapsed();
            assert_eq!(actual, expected);
            samples[mode].push(elapsed);
        }
    }
    samples.iter_mut().for_each(|s| s.sort());
    eprintln!(
        "{ROUNDS} Content-Range regex stages, warmed host median: original={:?}, shared={:?}",
        samples[0][3], samples[1][3]
    );
}
