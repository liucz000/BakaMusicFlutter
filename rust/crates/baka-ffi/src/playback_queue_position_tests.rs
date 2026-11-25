use super::*;

fn reference_position(queue: &Queue) -> Option<usize> {
    queue.order.iter().position(|n| Some(*n) == queue.index)
}

fn reference_next(queue: &Queue, auto: bool) -> Option<usize> {
    let pos = reference_position(queue)?;
    if auto && queue.repeat == 1 {
        return queue.index;
    }
    queue.order.get(pos + 1).copied().or_else(|| {
        if !auto || queue.repeat == 2 {
            queue.order.first().copied()
        } else {
            None
        }
    })
}

fn check(queue: &Queue) {
    assert_eq!(queue.order_position(), reference_position(queue));
    if !queue.shuffle {
        assert!(queue.order.iter().enumerate().all(|(i, n)| i == *n));
    }
    for auto in [false, true] {
        assert_eq!(queue.next_index(auto), reference_next(queue, auto));
    }
    assert_eq!(
        queue.snapshot("none", false)["nextIndex"],
        json!(reference_next(queue, true))
    );
    let expected = reference_next(queue, true)
        .filter(|next| Some(*next) != queue.index)
        .and_then(|next| queue.tracks.get(next));
    assert_eq!(queue.next_track(), expected);
}

#[test]
fn every_selection_and_repeat_mode_matches_linear_search() {
    for count in [0, 1, 2, 31, 1024] {
        let mut queue = Queue {
            tracks: Arc::new(
                (0..count)
                    .map(|id| json!({"platform":"test","raw":{"id":id}}))
                    .collect(),
            ),
            ..Queue::default()
        };
        for shuffle in [false, true] {
            queue.shuffle = shuffle;
            queue.rebuild().unwrap();
            for repeat in 0..=2 {
                queue.repeat = repeat;
                for index in [None, Some(count), Some(usize::MAX)]
                    .into_iter()
                    .chain((0..count).map(Some))
                {
                    queue.index = index;
                    check(&queue);
                    let mut previous = queue.clone();
                    let pos = reference_position(&queue);
                    let (selected, action) = match pos {
                        Some(pos) if pos > 0 => (Some(queue.order[pos - 1]), "play"),
                        Some(_) if repeat == 2 => (queue.order.last().copied(), "play"),
                        Some(_) => (queue.index, "seekStart"),
                        None => (queue.index, "none"),
                    };
                    let state = previous.command(&json!({"command":"previous"})).unwrap();
                    assert_eq!(previous.index, selected);
                    assert_eq!(state["action"], action);
                }
            }
        }
    }
}

#[test]
fn edits_restore_and_shared_candidates_keep_position_invariant() {
    let mut seed = 0x1379_acdf_u64;
    let mut queue = Queue::default();
    for step in 0..3000 {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        let index = (seed >> 32) as usize % (queue.tracks.len() + 2);
        let track = json!({"platform":"test","raw":{"id":step % 7}});
        let command = match step % 19 {
            0 => {
                json!({
                    "command":"restore",
                    "tracks":(0..index).map(|id|
                        json!({"platform":"test","raw":{"id":id % 3}})
                    ).collect::<Vec<_>>(),
                    "index":index,"shuffle":seed & 1 == 0,"loopMode":"all"
                })
            }
            1 | 2 => json!({"command":"insert","track":track}),
            3 => json!({"command":"appendPlay","track":track}),
            4 => json!({"command":"move","index":index,"to":queue.tracks.len().saturating_sub(1)}),
            5 => json!({"command":"remove","index":index}),
            6 => json!({"command":"play","index":index}),
            7 => json!({"command":"shuffle"}),
            8 => json!({"command":"repeat"}),
            9 => json!({"command":"ended"}),
            10 => json!({"command":"previous"}),
            11 => json!({"command":"next"}),
            12 => json!({"command":"originMode","mode":(seed % 3) + 1}),
            13 => json!({"command":"clear"}),
            14 => {
                json!({"command":"restoreLocal","tracks":[{
                    "platform":"__local_library__",
                    "raw":{"id":"id","assetId":"asset"}
                }]})
            }
            _ => json!({"command":"replace","tracks":[track],"index":index}),
        };
        let retained = queue.clone();
        let before = retained.stored(12).unwrap();
        queue.command(&command).unwrap();
        check(&queue);
        check(&retained);
        assert_eq!(retained.stored(12).unwrap(), before);
    }
}

#[test]
fn unexpected_permutation_uses_linear_fallback() {
    let mut queue = Queue {
        order: Arc::new(vec![2, 0, 1]),
        ..Queue::default()
    };
    for index in [None, Some(0), Some(1), Some(2), Some(3)] {
        queue.index = index;
        assert_eq!(queue.order_position(), reference_position(&queue));
    }
}

#[test]
#[ignore = "manual isolated lookup timing; run with --ignored --nocapture"]
fn position_measurement() {
    use std::{hint::black_box, time::Instant};
    for count in [1000, 10_000, 50_000] {
        let queue = Queue {
            order: Arc::new((0..count).collect()),
            index: Some(count - 2),
            ..Queue::default()
        };
        let measure = |reference: bool| {
            let start = Instant::now();
            for i in 0..2000 {
                let mut candidate = queue.clone();
                candidate.index = Some(black_box(count - 1 - i % count));
                black_box(if reference {
                    reference_next(black_box(&candidate), true)
                } else {
                    black_box(&candidate).next_index(true)
                });
            }
            start.elapsed().as_micros()
        };
        for _ in 0..3 {
            measure(true);
            measure(false);
        }
        let (mut old, mut new) = (Vec::new(), Vec::new());
        for i in 0..7 {
            if i % 2 == 0 {
                old.push(measure(true));
                new.push(measure(false));
            } else {
                new.push(measure(false));
                old.push(measure(true));
            }
        }
        old.sort();
        new.sort();
        println!(
            "{count} entries, 2000 clone+next lookups: reference={}us optimized={}us",
            old[3], new[3]
        );
    }
}
