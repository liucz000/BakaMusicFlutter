use super::*;
use flacenc::{
    bitsink::ByteSink,
    component::{BitRepr, StreamInfo},
    error::Verify,
    source::{Fill, FrameBuf},
};
use std::{
    alloc::{GlobalAlloc, Layout, System},
    cell::Cell,
    io::{Read, Seek, SeekFrom},
};

// Count Rust allocations only on the measured test thread. Other tests and
// production builds retain System unchanged; TLS uses no heap storage.
thread_local! {
    static COUNTS: Cell<Option<(usize, usize)>> = const { Cell::new(None) };
}
struct CountedSystem;
fn record(bytes: usize) {
    let _ = COUNTS.try_with(|cell| {
        if let Some((count, total)) = cell.get() {
            cell.set(Some((count + 1, total + bytes)));
        }
    });
}
// SAFETY: Every operation forwards its original pointer/layout/size to System.
// Instrumentation does not allocate, retain pointers or change ownership.
unsafe impl GlobalAlloc for CountedSystem {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        record(layout.size());
        unsafe { System.alloc(layout) }
    }
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        record(layout.size());
        unsafe { System.alloc_zeroed(layout) }
    }
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { System.dealloc(ptr, layout) }
    }
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        record(size);
        unsafe { System.realloc(ptr, layout, size) }
    }
}
#[global_allocator]
static ALLOCATOR: CountedSystem = CountedSystem;

fn measured(operation: impl FnOnce()) -> (usize, usize) {
    struct Reset;
    impl Drop for Reset {
        fn drop(&mut self) {
            COUNTS.with(|cell| cell.set(None));
        }
    }
    COUNTS.with(|cell| cell.set(Some((0, 0))));
    let _reset = Reset;
    operation();
    COUNTS.with(|cell| cell.get().unwrap())
}

// Frozen pre-optimization encoder, including its original block accumulation,
// per-frame scratch allocation, STREAMINFO repair and unspecified MD5.
fn original(out: &mut File, pcm: &[i32], channels: usize, bits: u32, chunk: usize) {
    const BLOCK: usize = 4096;
    out.write_all(&[b"fLaC".as_slice(), &[0x80, 0, 0, 34], &[0; 34]].concat())
        .unwrap();
    let mut config = flacenc::config::Encoder::default();
    config.block_size = BLOCK;
    let config = config.into_verified().unwrap();
    let mut info = StreamInfo::new(48000, channels, bits as usize).unwrap();
    let mut buffer = Vec::<i32>::new();
    let mut number = 0;
    let mut frame = |out: &mut File, buffer: &mut Vec<i32>, count: usize| {
        let mut fb = FrameBuf::with_size(channels, BLOCK).unwrap();
        fb.fill_interleaved(&buffer[..count * channels]).unwrap();
        let frame = flacenc::encode_fixed_size_frame(&config, &fb, number, &info).unwrap();
        let mut sink = ByteSink::new();
        frame.write(&mut sink).unwrap();
        out.write_all(sink.as_slice()).unwrap();
        info.update_frame_info(&frame);
        number += 1;
        buffer.drain(..count * channels);
    };
    for samples in pcm.chunks(chunk) {
        for chunk in samples.chunks(BLOCK * channels) {
            buffer.extend(chunk.iter().map(|s| *s >> (32 - bits)));
            while buffer.len() >= BLOCK * channels {
                frame(out, &mut buffer, BLOCK);
            }
        }
    }
    if !buffer.is_empty() {
        let count = buffer.len() / channels;
        frame(out, &mut buffer, count);
    }
    info.set_block_sizes(BLOCK, BLOCK).unwrap();
    let mut sink = ByteSink::new();
    info.write(&mut sink).unwrap();
    out.seek(SeekFrom::Start(8)).unwrap();
    out.write_all(sink.as_slice()).unwrap();
}

fn current(out: &mut File, pcm: &[i32], channels: usize, bits: u32, chunk: usize) {
    let mut encoder =
        encode::Encoder::new(out, Target::Flac, 48000, channels, bits, Mp3Bitrate::V0).unwrap();
    for samples in pcm.chunks(chunk) {
        encoder.push(out, samples).unwrap();
    }
    encoder.finish(out).unwrap();
}

fn bytes(file: &mut File) -> Vec<u8> {
    file.rewind().unwrap();
    let mut result = Vec::new();
    file.read_to_end(&mut result).unwrap();
    result
}

fn signal(frames: usize, channels: usize, bits: u32) -> Vec<i32> {
    let mut state = 1947u32;
    (0..frames * channels)
        .map(|i| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            let sample = match (i / channels / 4096) % 3 {
                0 => 0,
                1 => ((i % 1000) as i32 - 500) << 20,
                _ => state as i32,
            };
            (sample >> (32 - bits)) << (32 - bits)
        })
        .collect()
}

#[test]
fn reusable_flac_scratch_preserves_complete_files_and_fragmentation() {
    for channels in [1, 2, 6, 8] {
        for bits in [8, 16, 24] {
            for frames in [1, 4095, 4096, 4097, 3 * 4096 + 17] {
                let pcm = signal(frames, channels, bits);
                let mut expected = tempfile::tempfile().unwrap();
                original(&mut expected, &pcm, channels, bits, 4096 * channels);
                let expected = bytes(&mut expected);
                // Partial-channel chunks also preserve the original raw stream
                // accumulation; packet boundaries must not become frame boundaries.
                for chunk in [37, 4096 * channels, 4096 * channels + channels * 17] {
                    let mut actual = tempfile::tempfile().unwrap();
                    current(&mut actual, &pcm, channels, bits, chunk);
                    assert_eq!(
                        bytes(&mut actual),
                        expected,
                        "channels={channels} bits={bits} frames={frames} chunk={chunk}"
                    );
                }
            }
        }
    }
}

#[test]
fn flac_scratch_allocation_measurement() {
    for channels in [1, 2, 8] {
        let pcm = signal(16 * 4096 + 17, channels, 24);
        let mut before = tempfile::tempfile().unwrap();
        let mut after = tempfile::tempfile().unwrap();
        // Warm codec-local scratch first; do not charge lazy initialization
        // only to the original encoder. Alternate order over seven samples.
        original(&mut before, &pcm, channels, 24, 4096 * channels + 17);
        current(&mut after, &pcm, channels, 24, 4096 * channels + 17);
        let mut old_samples = Vec::new();
        let mut new_samples = Vec::new();
        for round in 0..7 {
            before.set_len(0).unwrap();
            before.rewind().unwrap();
            after.set_len(0).unwrap();
            after.rewind().unwrap();
            let mut old =
                || measured(|| original(&mut before, &pcm, channels, 24, 4096 * channels + 17));
            let mut new =
                || measured(|| current(&mut after, &pcm, channels, 24, 4096 * channels + 17));
            let (a, b) = if round % 2 == 0 {
                (old(), new())
            } else {
                let b = new();
                (old(), b)
            };
            old_samples.push(a);
            new_samples.push(b);
        }
        old_samples.sort();
        new_samples.sort();
        let old = old_samples[3];
        let new = new_samples[3];
        assert_eq!(bytes(&mut before), bytes(&mut after));
        println!(
            "FLAC ch={channels}, 17 blocks: allocations {} -> {}, requested bytes {} -> {}",
            old.0, new.0, old.1, new.1
        );
        assert!(new.0 < old.0, "scratch storage must eliminate allocations");
        assert!(new.1 < old.1, "scratch storage must reduce requested bytes");
    }
}
