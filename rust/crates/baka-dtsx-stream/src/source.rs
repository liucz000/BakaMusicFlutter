use crate::Cancellation;
use std::io::{self, Read, Seek, SeekFrom};

/// Checks individual underlying calls, including short-read retries and index
/// reads. Deliberately not Interrupted: read_exact retries that kind indefinitely.
pub(crate) struct Checked<'a, R> {
    reader: &'a mut R,
    cancellation: &'a Cancellation,
}
impl<'a, R> Checked<'a, R> {
    pub(crate) fn new(reader: &'a mut R, cancellation: &'a Cancellation) -> Self {
        Self {
            reader,
            cancellation,
        }
    }
    fn check(&self) -> io::Result<()> {
        if self.cancellation.is_cancelled() {
            Err(io::Error::other("DTS stream cancelled"))
        } else {
            Ok(())
        }
    }
}
impl<R: Read> Read for Checked<'_, R> {
    fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
        self.check()?;
        let result = self.reader.read(output);
        self.check()?;
        result
    }
}
impl<R: Seek> Seek for Checked<'_, R> {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.check()?;
        let result = self.reader.seek(position);
        self.check()?;
        result
    }
}
