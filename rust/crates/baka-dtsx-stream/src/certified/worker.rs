use super::*;
use baka_dtsx_container::Mp4Index;
use baka_dtsx_core::LimiterSummary;

pub(super) struct Job {
    pub span: scan::Span,
    pub data: Vec<u8>,
    offsets: Vec<usize>,
}
impl Job {
    pub fn bytes(index: &Mp4Index, span: &scan::Span) -> Result<usize> {
        index.samples()[span.first..span.end]
            .iter()
            .try_fold(0_usize, |n, s| {
                n.checked_add(s.size as usize).ok_or(Error::Allocation)
            })
    }
    pub fn load<R: Read + Seek>(
        reader: &mut R,
        index: &Mp4Index,
        span: scan::Span,
        token: &Cancellation,
    ) -> Result<Self> {
        let size = Self::bytes(index, &span)?;
        let mut data = Vec::new();
        data.try_reserve_exact(size)
            .map_err(|_| Error::Allocation)?;
        data.resize(size, 0);
        let mut offsets = Vec::new();
        offsets
            .try_reserve_exact(span.end - span.first + 1)
            .map_err(|_| Error::Allocation)?;
        offsets.push(0);
        for sample in &index.samples()[span.first..span.end] {
            offsets.push(offsets.last().unwrap() + sample.size as usize);
        }
        load_groups(
            reader,
            &index.samples()[span.first..span.end],
            &offsets,
            &mut data,
            token,
        )?;
        Ok(Self {
            span,
            data,
            offsets,
        })
    }
    fn packet(&self, i: usize) -> &[u8] {
        let offset = i - self.span.first;
        &self.data[self.offsets[offset]..self.offsets[offset + 1]]
    }
}

/// Only adjacent indexed samples may share a read. Cancellation is checked at
/// most every 64 KiB, including short-read retries; gaps/other tracks are skipped.
pub(super) fn load_groups<R: Read + Seek>(
    reader: &mut R,
    samples: &[baka_dtsx_container::Sample],
    offsets: &[usize],
    data: &mut [u8],
    token: &Cancellation,
) -> Result<()> {
    let mut first = 0;
    let mut reader = crate::source::Checked::new(reader, token);
    while first < samples.len() {
        token.check()?;
        let mut end = first + 1;
        while end < samples.len()
            && samples[end - 1]
                .offset
                .checked_add(u64::from(samples[end - 1].size))
                == Some(samples[end].offset)
        {
            end += 1;
        }
        reader
            .seek(std::io::SeekFrom::Start(samples[first].offset))
            .map_err(baka_dtsx_container::Error::from)?;
        for block in data[offsets[first]..offsets[end]].chunks_mut(64 * 1024) {
            reader
                .read_exact(block)
                .map_err(baka_dtsx_container::Error::from)?;
            token.check()?;
        }
        first = end;
    }
    Ok(())
}
pub(super) struct Segment {
    pub initial: CaptureCheckpoint,
    pub final_state: CaptureCheckpoint,
    pub summaries: Vec<LimiterSummary>,
}
pub(super) struct Attempt {
    pub job: Job,
    pub segment: Result<Segment>,
    pub decoded: usize,
}
pub(super) fn attempt(job: Job, stop: &Stop) -> Attempt {
    let mut decoded = 0;
    let segment = if job.span.candidate {
        decode(
            &job,
            job.span.first,
            CaptureDecoder::at_sync(job.span.first as u64, job.span.streams),
            stop,
            &mut decoded,
        )
    } else {
        Err(Error::Invariant("candidate preroll unavailable"))
    };
    Attempt {
        job,
        segment,
        decoded,
    }
}
pub(super) fn retry(job: &Job, anchor: &CaptureCheckpoint, stop: &Stop) -> Result<Segment> {
    let mut decoder = CaptureDecoder::at_sync(0, 0);
    decoder.restore(anchor);
    decode(job, job.span.start, decoder, stop, &mut 0)
}
fn decode(
    job: &Job,
    first: usize,
    mut decoder: CaptureDecoder,
    stop: &Stop,
    decoded: &mut usize,
) -> Result<Segment> {
    let mut summaries = Vec::new();
    summaries
        .try_reserve_exact(job.span.end - job.span.start)
        .map_err(|_| Error::Allocation)?;
    let mut initial = None;
    for i in first..job.span.end {
        stop.check()?;
        if i == job.span.start {
            initial = Some(decoder.checkpoint().map_err(decode_error)?);
        }
        let frame = decoder.decode(job.packet(i)).map_err(decode_error)?;
        if frame.index != i as u64 {
            return Err(Error::Invariant("capture packet clock"));
        }
        *decoded += 1;
        stop.check()?;
        if i >= job.span.start {
            summaries.push(LimiterSummary::from_input(
                decoder
                    .limiter_input()
                    .ok_or(Error::Invariant("missing limiter tap"))?,
            ));
        }
    }
    Ok(Segment {
        initial: initial.ok_or(Error::Invariant("missing segment anchor"))?,
        final_state: decoder.checkpoint().map_err(decode_error)?,
        summaries,
    })
}
