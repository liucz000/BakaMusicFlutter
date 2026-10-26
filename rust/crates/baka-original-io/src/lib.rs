//! Read-only access to originals. iOS providers coordinate the entire operation;
//! metadata/decoding policies stay with the caller. No audio copies are made.
use std::{io, path::Path};

#[cfg(not(target_os = "ios"))]
pub fn with_read<T>(path: &Path, operation: impl FnOnce(&Path) -> io::Result<T>) -> io::Result<T> {
    operation(path)
}

#[cfg(target_os = "ios")]
pub fn with_read<T>(path: &Path, operation: impl FnOnce(&Path) -> io::Result<T>) -> io::Result<T> {
    use block2::StackBlock;
    use objc2::{AnyThread, rc::autoreleasepool};
    use objc2_foundation::{NSFileCoordinator, NSFileCoordinatorReadingOptions, NSString, NSURL};
    use std::{
        cell::RefCell,
        panic::{AssertUnwindSafe, catch_unwind, resume_unwind},
        ptr::NonNull,
    };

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
        let operation = RefCell::new(Some(operation));
        let output = RefCell::new(None);
        let accessor = StackBlock::new(|coordinated: NonNull<NSURL>| {
            // Foundation invokes this synchronous, non-escaping accessor once.
            // A Rust panic must never unwind through Objective-C frames.
            let result = catch_unwind(AssertUnwindSafe(|| {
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
            None => Err(io::Error::other("Original provider read unavailable")),
        }
    })
}

#[cfg(all(test, not(target_os = "ios")))]
mod tests {
    use super::*;
    #[test]
    fn original_reader_preserves_results_and_errors_without_owning_media() {
        let path = Path::new("/original/song.flac");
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
