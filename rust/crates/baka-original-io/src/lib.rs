//! Scoped access to originals. iOS providers coordinate the entire operation;
//! metadata/decoding policies stay with the caller. No audio copies are made.
use std::{io, path::Path};
pub mod scope;
#[cfg(any(target_os = "ios", test))]
mod wait;

/// Coordinate an explicit deletion while retaining the authorized original scope.
/// The accessor must recheck its expected file snapshot before deleting.
#[cfg(not(target_os = "ios"))]
pub fn with_delete<T>(
    path: &Path,
    operation: impl FnOnce(&Path) -> io::Result<T>,
) -> io::Result<T> {
    let _scope = scope::acquire(path)?;
    operation(path)
}

#[cfg(target_os = "ios")]
pub fn with_delete<T>(
    path: &Path,
    operation: impl FnOnce(&Path) -> io::Result<T>,
) -> io::Result<T> {
    use block2::StackBlock;
    use objc2::{AnyThread, rc::autoreleasepool};
    use objc2_foundation::{NSFileCoordinator, NSFileCoordinatorWritingOptions, NSString, NSURL};
    use std::{
        cell::RefCell,
        panic::{AssertUnwindSafe, catch_unwind, resume_unwind},
        ptr::NonNull,
    };

    struct CancelOnly(objc2::rc::Retained<NSFileCoordinator>);
    // SAFETY: only the documented thread-safe cancel() method crosses threads.
    unsafe impl Send for CancelOnly {}
    unsafe impl Sync for CancelOnly {}
    impl CancelOnly {
        fn cancel(&self) {
            autoreleasepool(|_| self.0.cancel());
        }
    }
    let _scope = scope::acquire(path)?;
    let text = path
        .to_str()
        .filter(|path| path.starts_with('/') && !path.contains('\0'))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "Invalid original file path"))?;
    autoreleasepool(|_| {
        let url = NSURL::fileURLWithPath(&NSString::from_str(text));
        let coordinator =
            NSFileCoordinator::initWithFilePresenter(NSFileCoordinator::alloc(), None);
        let cancel = CancelOnly(coordinator.clone());
        let wait = wait::Wait::new(move || cancel.cancel(), || false)?;
        let operation = RefCell::new(Some(operation));
        let output = RefCell::new(None);
        let accessor = StackBlock::new(|coordinated: NonNull<NSURL>| {
            // Never unwind through Foundation's synchronous callback.
            let result = catch_unwind(AssertUnwindSafe(|| {
                wait.enter()?;
                let operation = operation
                    .borrow_mut()
                    .take()
                    .ok_or_else(|| io::Error::other("Repeated coordinated original deletion"))?;
                let actual = unsafe { coordinated.as_ref() }
                    .path()
                    .ok_or_else(|| io::Error::other("Missing original file path"))?
                    .to_string();
                if actual != text {
                    return Err(io::Error::new(
                        io::ErrorKind::NotFound,
                        "Original file moved",
                    ));
                }
                operation(Path::new(&actual))
            }));
            *output.borrow_mut() = Some(result);
        });
        let mut error = None;
        coordinator.coordinateWritingItemAtURL_options_error_byAccessor(
            &url,
            NSFileCoordinatorWritingOptions::ForDeleting,
            Some(&mut error),
            &accessor,
        );
        match output.into_inner() {
            Some(Ok(result)) => result,
            Some(Err(panic)) => resume_unwind(panic),
            None if error.is_some() => Err(wait.error()),
            None => Err(io::Error::other("Original provider deletion unavailable")),
        }
    })
}

#[cfg(not(target_os = "ios"))]
pub fn with_read<T>(path: &Path, operation: impl FnOnce(&Path) -> io::Result<T>) -> io::Result<T> {
    let _scope = scope::acquire(path)?;
    operation(path)
}

/// Cancellation is observed while waiting for a provider and at accessor entry.
/// Once entered, the operation must observe its own cancellation (e.g. HTTP body).
#[cfg(not(target_os = "ios"))]
pub fn with_read_cancellable<T>(
    path: &Path,
    abandoned: impl Fn() -> bool + Send + Sync + 'static,
    operation: impl FnOnce(&Path) -> io::Result<T>,
) -> io::Result<T> {
    if abandoned() {
        return Err(io::Error::new(
            io::ErrorKind::Interrupted,
            "Original read cancelled",
        ));
    }
    let _scope = scope::acquire(path)?;
    operation(path)
}

#[cfg(target_os = "ios")]
pub fn with_read<T>(path: &Path, operation: impl FnOnce(&Path) -> io::Result<T>) -> io::Result<T> {
    with_read_cancellable(path, || false, operation)
}

#[cfg(target_os = "ios")]
pub fn with_read_cancellable<T>(
    path: &Path,
    abandoned: impl Fn() -> bool + Send + Sync + 'static,
    operation: impl FnOnce(&Path) -> io::Result<T>,
) -> io::Result<T> {
    use block2::StackBlock;
    use objc2::{AnyThread, rc::autoreleasepool};
    use objc2_foundation::{NSFileCoordinator, NSFileCoordinatorReadingOptions, NSString, NSURL};
    use std::{
        cell::RefCell,
        panic::{AssertUnwindSafe, catch_unwind, resume_unwind},
        ptr::NonNull,
    };

    // The Foundation coordinator stays on this reader thread. Only cancel(),
    // explicitly documented by Apple as callable from any thread, crosses it.
    // https://developer.apple.com/documentation/foundation/nsfilecoordinator/cancel()
    struct CancelOnly(objc2::rc::Retained<NSFileCoordinator>);
    // SAFETY: no coordinator API is exposed except the thread-safe cancel.
    unsafe impl Send for CancelOnly {}
    unsafe impl Sync for CancelOnly {}
    impl CancelOnly {
        fn cancel(&self) {
            autoreleasepool(|_| self.0.cancel());
        }
    }

    if abandoned() {
        return Err(io::Error::new(
            io::ErrorKind::Interrupted,
            "Original read cancelled",
        ));
    }
    let _scope = scope::acquire(path)?;
    thread_local! { static READING: RefCell<Vec<std::path::PathBuf>> = const { RefCell::new(Vec::new()) }; }
    if READING.with(|paths| paths.borrow().iter().any(|active| active == path)) {
        return operation(path);
    }
    struct LeaveRead;
    impl Drop for LeaveRead {
        fn drop(&mut self) {
            READING.with(|paths| {
                paths.borrow_mut().pop();
            });
        }
    }
    let text = path
        .to_str()
        .filter(|path| path.starts_with('/') && !path.contains('\0'))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "Invalid original file path"))?;
    autoreleasepool(|_| {
        let url = NSURL::fileURLWithPath(&NSString::from_str(text));
        let coordinator =
            NSFileCoordinator::initWithFilePresenter(NSFileCoordinator::alloc(), None);
        let cancel = CancelOnly(coordinator.clone());
        let wait = wait::Wait::new(move || cancel.cancel(), abandoned)?;
        let operation = RefCell::new(Some(operation));
        let output = RefCell::new(None);
        let accessor = StackBlock::new(|coordinated: NonNull<NSURL>| {
            // Foundation invokes this synchronous, non-escaping accessor once.
            // A Rust panic must never unwind through Objective-C frames.
            let result = catch_unwind(AssertUnwindSafe(|| {
                wait.enter()?;
                let Some(operation) = operation.borrow_mut().take() else {
                    return Err(io::Error::other("Repeated coordinated original read"));
                };
                let coordinated = unsafe { coordinated.as_ref() };
                let actual = coordinated
                    .path()
                    .ok_or_else(|| io::Error::other("Missing original file path"))?
                    .to_string();
                // Root relocation is handled explicitly by the source registry.
                // Never publish a provider redirect as a silent identity change.
                if actual != text {
                    return Err(io::Error::new(
                        io::ErrorKind::NotFound,
                        "Original file moved",
                    ));
                }
                READING.with(|paths| paths.borrow_mut().push(std::path::PathBuf::from(&actual)));
                let _leave = LeaveRead;
                operation(Path::new(&actual))
            }));
            *output.borrow_mut() = Some(result);
        });
        let mut error = None;
        coordinator.coordinateReadingItemAtURL_options_error_byAccessor(
            &url,
            NSFileCoordinatorReadingOptions::WithoutChanges,
            Some(&mut error),
            &accessor,
        );
        let result = output.into_inner();
        match result {
            Some(Ok(value)) => value,
            Some(Err(panic)) => resume_unwind(panic),
            None if error.is_some() => Err(wait.error()),
            None => Err(io::Error::other("Original provider read unavailable")),
        }
    })
}

#[cfg(all(test, not(target_os = "ios")))]
mod tests {
    use super::*;
    #[test]
    fn deletion_accessor_preserves_exact_path_result_and_failure() {
        let path = Path::new("/original/song.flac");
        assert_eq!(
            with_delete(path, |actual| {
                assert_eq!(actual, path);
                Ok(7)
            })
            .unwrap(),
            7
        );
        assert_eq!(
            with_delete::<()>(path, |_| Err(io::ErrorKind::PermissionDenied.into()))
                .unwrap_err()
                .kind(),
            io::ErrorKind::PermissionDenied
        );
    }
    #[test]
    fn original_reader_preserves_results_and_errors_without_owning_media() {
        let path = Path::new("/original/song.flac");
        assert_eq!(
            with_read_cancellable(path, || true, |_| Ok(()))
                .unwrap_err()
                .kind(),
            io::ErrorKind::Interrupted
        );
        let result = with_read(path, |actual| {
            assert_eq!(actual, path);
            Ok(7)
        })
        .unwrap();
        assert_eq!(result, 7);
        assert_eq!(
            with_read::<()>(path, |_| Err(io::Error::from(
                io::ErrorKind::PermissionDenied
            )))
            .unwrap_err()
            .kind(),
            io::ErrorKind::PermissionDenied
        );
    }
}
