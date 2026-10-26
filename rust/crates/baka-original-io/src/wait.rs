//! Only pending coordination is cancellable; an executing accessor owns its I/O.
use std::{
    io,
    sync::{Arc, Condvar, Mutex, OnceLock, Weak},
    time::{Duration, Instant},
};

#[derive(Clone, Copy, PartialEq, Eq)]
enum State {
    Waiting,
    Reading,
    Finished,
    TimedOut,
    Cancelled,
}
struct Pending {
    state: Mutex<State>,
    deadline: Instant,
    cancel: Box<dyn Fn() + Send + Sync>,
    abandoned: Box<dyn Fn() -> bool + Send + Sync>,
}
impl Pending {
    fn poll(&self, now: Instant) -> bool {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if matches!(*state, State::Reading | State::Finished) {
            return false;
        }
        if *state == State::Waiting && (self.abandoned)() {
            *state = State::Cancelled;
        } else if *state == State::Waiting && now >= self.deadline {
            *state = State::TimedOut;
        } else if *state == State::Waiting {
            return true;
        }
        // Repeat cancellation until coordination returns: the caller may have
        // been suspended between registration and its Foundation API call.
        // Holding the state lock serializes cancellation with accessor entry.
        // NSFileCoordinator.cancel() returns immediately, including mid-read.
        (self.cancel)();
        true
    }
}

pub(super) struct Wait(Arc<Pending>);
impl Wait {
    pub fn new(
        cancel: impl Fn() + Send + Sync + 'static,
        abandoned: impl Fn() -> bool + Send + Sync + 'static,
    ) -> io::Result<Self> {
        struct Watch {
            entries: Mutex<Vec<Weak<Pending>>>,
            changed: Condvar,
        }
        static WATCH: OnceLock<Result<Arc<Watch>, ()>> = OnceLock::new();
        let watch = WATCH
            .get_or_init(|| {
                let watch = Arc::new(Watch {
                    entries: Mutex::new(Vec::new()),
                    changed: Condvar::new(),
                });
                let worker = watch.clone();
                std::thread::Builder::new()
                    .name("baka-file-waits".into())
                    .spawn(move || {
                        let mut entries = worker.entries.lock().unwrap_or_else(|e| e.into_inner());
                        loop {
                            entries.retain(|weak| {
                                weak.upgrade().is_some_and(|p| p.poll(Instant::now()))
                            });
                            entries = if entries.is_empty() {
                                worker
                                    .changed
                                    .wait(entries)
                                    .unwrap_or_else(|e| e.into_inner())
                            } else {
                                worker
                                    .changed
                                    .wait_timeout(entries, Duration::from_millis(100))
                                    .unwrap_or_else(|e| e.into_inner())
                                    .0
                            };
                        }
                    })
                    .map_err(|_| ())?;
                Ok(watch)
            })
            .as_ref()
            .map_err(|_| io::Error::other("Original provider watchdog unavailable"))?;
        let pending = Arc::new(Pending {
            state: Mutex::new(State::Waiting),
            deadline: Instant::now() + Duration::from_secs(30),
            cancel: Box::new(cancel),
            abandoned: Box::new(abandoned),
        });
        let mut entries = watch.entries.lock().unwrap_or_else(|e| e.into_inner());
        entries.retain(|weak| {
            weak.upgrade().is_some_and(|p| {
                !matches!(
                    *p.state.lock().unwrap_or_else(|e| e.into_inner()),
                    State::Reading | State::Finished
                )
            })
        });
        if entries.len() >= 64 {
            return Err(io::Error::new(
                io::ErrorKind::WouldBlock,
                "Original providers busy",
            ));
        }
        entries.push(Arc::downgrade(&pending));
        watch.changed.notify_one();
        Ok(Self(pending))
    }
    pub fn enter(&self) -> io::Result<()> {
        let mut state = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        // Check again without waiting for the watchdog tick.
        if *state == State::Waiting {
            if (self.0.abandoned)() {
                *state = State::Cancelled;
            } else if Instant::now() >= self.0.deadline {
                *state = State::TimedOut;
            } else {
                *state = State::Reading;
                return Ok(());
            }
        }
        Err(Self::error_for(*state))
    }
    fn error_for(state: State) -> io::Error {
        io::Error::new(
            if state == State::TimedOut {
                io::ErrorKind::TimedOut
            } else if state == State::Cancelled {
                io::ErrorKind::Interrupted
            } else {
                io::ErrorKind::Other
            },
            "Original provider wait ended",
        )
    }
    pub fn error(&self) -> io::Error {
        Self::error_for(*self.0.state.lock().unwrap_or_else(|e| e.into_inner()))
    }
}
impl Drop for Wait {
    fn drop(&mut self) {
        *self.0.state.lock().unwrap_or_else(|e| e.into_inner()) = State::Finished;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
    #[test]
    fn pending_timeout_and_abandonment_never_cancel_entered_reads() {
        let cancels = Arc::new(AtomicUsize::new(0));
        let abandoned = Arc::new(AtomicBool::new(false));
        let make = || {
            let c = cancels.clone();
            let a = abandoned.clone();
            Wait(Arc::new(Pending {
                state: Mutex::new(State::Waiting),
                deadline: Instant::now() + Duration::from_secs(30),
                cancel: Box::new(move || {
                    c.fetch_add(1, Ordering::SeqCst);
                }),
                abandoned: Box::new(move || a.load(Ordering::SeqCst)),
            }))
        };
        let reading = make();
        reading.enter().unwrap();
        assert!(!reading.0.poll(Instant::now() + Duration::from_secs(60)));
        assert_eq!(cancels.load(Ordering::SeqCst), 0);
        let expired = make();
        assert!(expired.0.poll(Instant::now() + Duration::from_secs(60)));
        assert_eq!(expired.enter().unwrap_err().kind(), io::ErrorKind::TimedOut);
        assert_eq!(cancels.load(Ordering::SeqCst), 1);
        let cancelled = make();
        abandoned.store(true, Ordering::SeqCst);
        assert!(cancelled.0.poll(Instant::now()));
        assert_eq!(
            cancelled.enter().unwrap_err().kind(),
            io::ErrorKind::Interrupted
        );
        assert_eq!(cancels.load(Ordering::SeqCst), 2);
        assert!(cancelled.0.poll(Instant::now()));
        assert_eq!(cancels.load(Ordering::SeqCst), 3);
        assert_eq!(expired.error().kind(), io::ErrorKind::TimedOut);
        let waiting = make();
        assert_eq!(waiting.error().kind(), io::ErrorKind::Other);
        // Exercise actual bounded watchdog registration without timing sleeps.
        let registered = Wait::new(|| {}, || false).unwrap();
        registered.enter().unwrap();
        let pending: Vec<_> = (0..64)
            .map(|_| Wait::new(|| {}, || false).unwrap())
            .collect();
        assert!(
            matches!(Wait::new(|| {}, || false), Err(e) if e.kind() == io::ErrorKind::WouldBlock)
        );
        drop(pending);
        Wait::new(|| {}, || false).unwrap().enter().unwrap();
    }
}
