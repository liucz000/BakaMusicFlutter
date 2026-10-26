//! Security scopes follow actual consumers, not persisted bookmark count.
use std::{
    collections::HashMap,
    io,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, OnceLock, Weak,
        atomic::{AtomicUsize, Ordering},
    },
};

trait Access: Send + Sync {
    fn start(&self) -> bool;
    fn stop(&self);
}
struct Root {
    path: PathBuf,
    access: Mutex<Arc<dyn Access>>,
    state: Mutex<RootState>,
}
struct RootState {
    revoked: bool,
    active: Weak<Active>,
}
struct Active {
    _root: Arc<Root>,
    access: Arc<dyn Access>,
    count: Arc<AtomicUsize>,
}
impl Drop for Active {
    fn drop(&mut self) {
        self.access.stop();
        self.count.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Clone, Default)]
pub struct Ticket(Vec<Arc<Root>>, Arc<AtomicUsize>);
/// Keeps the exact native URL's security scope open. Clone shares one OS start.
#[derive(Clone, Default)]
pub struct ScopeLease {
    _active: Option<Arc<Active>>,
}
impl Ticket {
    pub fn acquire(&self) -> io::Result<ScopeLease> {
        if self.0.is_empty() {
            return Ok(ScopeLease::default());
        }
        // Reuse an already authorized ancestor before opening another scope.
        for root in &self.0 {
            if let Some(active) = root
                .state
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .active
                .upgrade()
            {
                return Ok(ScopeLease {
                    _active: Some(active),
                });
            }
        }
        let mut failure = io::Error::new(
            io::ErrorKind::PermissionDenied,
            "Original directory unavailable",
        );
        for root in &self.0 {
            match root.acquire(&self.1) {
                Ok(scope) => return Ok(scope),
                Err(error) => failure = error,
            }
        }
        Err(failure)
    }
}
impl Root {
    fn acquire(self: &Arc<Self>, count: &Arc<AtomicUsize>) -> io::Result<ScopeLease> {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        // Previously prepared playback can finish after bookmark removal, but
        // a revoked ticket cannot reopen a scope once the last owner closes.
        if let Some(active) = state.active.upgrade() {
            return Ok(ScopeLease {
                _active: Some(active),
            });
        }
        if state.revoked {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "Original directory access removed",
            ));
        }
        count
            .try_update(Ordering::AcqRel, Ordering::Acquire, |n| {
                (n < 32).then_some(n + 1)
            })
            .map_err(|_| {
                io::Error::new(io::ErrorKind::WouldBlock, "Original directory readers busy")
            })?;
        let access = self
            .access
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        if !access.start() {
            count.fetch_sub(1, Ordering::AcqRel);
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "Original directory access unavailable",
            ));
        }
        let active = Arc::new(Active {
            _root: self.clone(),
            access,
            count: count.clone(),
        });
        state.active = Arc::downgrade(&active);
        Ok(ScopeLease {
            _active: Some(active),
        })
    }
}

#[derive(Default)]
struct Registry {
    roots: Mutex<HashMap<String, Arc<Root>>>,
    count: Arc<AtomicUsize>,
}
impl Registry {
    #[cfg(any(target_os = "ios", test))]
    fn register(&self, id: &str, path: &Path, access: Arc<dyn Access>) -> io::Result<()> {
        if id.len() != 36
            || !path.is_absolute()
            || path.components().any(|c| {
                matches!(
                    c,
                    std::path::Component::ParentDir | std::path::Component::CurDir
                )
            })
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "Invalid original directory",
            ));
        }
        let mut roots = self.roots.lock().unwrap_or_else(|e| e.into_inner());
        if !roots.contains_key(id) && roots.len() >= 256 {
            return Err(io::Error::other("Original directory registry full"));
        }
        // Repeated restores retain the original root and any active readers.
        if let Some(root) = roots.get(id).filter(|root| root.path == path) {
            *root.access.lock().unwrap_or_else(|e| e.into_inner()) = access;
            return Ok(());
        }
        if let Some(old) = roots.insert(
            id.to_owned(),
            Arc::new(Root {
                path: path.to_owned(),
                access: Mutex::new(access),
                state: Mutex::new(RootState {
                    revoked: false,
                    active: Weak::new(),
                }),
            }),
        ) {
            old.state.lock().unwrap_or_else(|e| e.into_inner()).revoked = true;
        }
        Ok(())
    }
    fn forget(&self, id: &str) {
        if let Some(root) = self
            .roots
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(id)
        {
            root.state.lock().unwrap_or_else(|e| e.into_inner()).revoked = true;
        }
    }
    fn directory_ticket(&self, id: &str, path: &Path) -> io::Result<Ticket> {
        let root = self
            .roots
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .get(id)
            .filter(|root| root.path == path)
            .cloned()
            .ok_or_else(|| {
                io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    "Original directory grant mismatch",
                )
            })?;
        Ok(Ticket(vec![root], self.count.clone()))
    }
    fn ticket(&self, path: &Path) -> Ticket {
        let mut roots: Vec<_> = self
            .roots
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .filter(|root| path.starts_with(&root.path))
            .cloned()
            .collect();
        roots.sort_by_key(|root| std::cmp::Reverse(root.path.components().count()));
        Ticket(roots, self.count.clone())
    }
}
fn registry() -> &'static Registry {
    static REGISTRY: OnceLock<Registry> = OnceLock::new();
    REGISTRY.get_or_init(Registry::default)
}
pub fn ticket(path: &Path) -> Ticket {
    registry().ticket(path)
}
pub fn acquire(path: &Path) -> io::Result<ScopeLease> {
    ticket(path).acquire()
}
/// Require the exact native grant/path pair before a source can be rebound.
pub fn acquire_directory(id: &str, path: &Path) -> io::Result<ScopeLease> {
    registry().directory_ticket(id, path)?.acquire()
}
pub fn forget(id: &str) {
    registry().forget(id);
}

/// Register an already resolved, security-scoped NSURL without sending bookmark
/// bytes through Dart. The caller keeps a valid NSURL alive throughout this call.
///
/// # Safety
/// On iOS `url` must point to a live NSURL corresponding to `path`.
pub unsafe fn register_native(
    id: &str,
    path: &Path,
    url: *const std::ffi::c_void,
) -> io::Result<()> {
    #[cfg(target_os = "ios")]
    {
        objc2::rc::autoreleasepool(|_| {
            use objc2::rc::Retained;
            use objc2_foundation::NSURL;
            struct Native(Retained<NSURL>);
            impl Access for Native {
                fn start(&self) -> bool {
                    objc2::rc::autoreleasepool(|_| unsafe {
                        self.0.startAccessingSecurityScopedResource()
                    })
                }
                fn stop(&self) {
                    objc2::rc::autoreleasepool(|_| unsafe {
                        self.0.stopAccessingSecurityScopedResource()
                    });
                }
            }
            let url =
                unsafe { Retained::retain(url.cast_mut().cast::<NSURL>()) }.ok_or_else(|| {
                    io::Error::new(io::ErrorKind::InvalidInput, "Missing directory URL")
                })?;
            if url
                .URLByResolvingSymlinksInPath()
                .and_then(|url| url.path())
                .is_none_or(|actual| actual.to_string() != path.to_string_lossy())
            {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "Directory URL mismatch",
                ));
            }
            registry().register(id, path, Arc::new(Native(url)))
        })
    }
    #[cfg(not(target_os = "ios"))]
    {
        let _ = (id, path, url);
        Err(io::Error::new(
            io::ErrorKind::Unsupported,
            "Native directory scopes require iOS",
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    struct Mock {
        starts: Arc<AtomicUsize>,
        stops: Arc<AtomicUsize>,
        allowed: bool,
    }
    impl Access for Mock {
        fn start(&self) -> bool {
            self.starts.fetch_add(1, Ordering::SeqCst);
            self.allowed
        }
        fn stop(&self) {
            self.stops.fetch_add(1, Ordering::SeqCst);
        }
    }
    fn backend(allowed: bool) -> (Arc<dyn Access>, Arc<AtomicUsize>, Arc<AtomicUsize>) {
        let starts = Arc::new(AtomicUsize::new(0));
        let stops = Arc::new(AtomicUsize::new(0));
        (
            Arc::new(Mock {
                starts: starts.clone(),
                stops: stops.clone(),
                allowed,
            }),
            starts,
            stops,
        )
    }
    fn id(i: usize) -> String {
        format!("00000000-0000-0000-0000-{i:012}")
    }
    #[test]
    fn scopes_follow_readers_and_player_not_saved_grants() {
        let registry = Registry::default();
        let path = std::env::temp_dir().join("originals");
        let (access, starts, stops) = backend(true);
        registry.register(&id(0), &path, access).unwrap();
        assert_eq!(starts.load(Ordering::SeqCst), 0);
        assert!(registry.directory_ticket(&id(1), &path).is_err());
        assert!(
            registry
                .directory_ticket(&id(0), &path.join("child"))
                .is_err()
        );
        registry.directory_ticket(&id(0), &path).unwrap();
        let ticket = registry.ticket(&path.join("song.flac"));
        let scan = ticket.acquire().unwrap();
        let playback = ticket.acquire().unwrap();
        assert_eq!(starts.load(Ordering::SeqCst), 1);
        drop(scan);
        registry.forget(&id(0));
        let response = ticket.acquire().unwrap(); // Installed playback already owns access.
        drop(playback);
        assert_eq!(stops.load(Ordering::SeqCst), 0);
        drop(response);
        assert_eq!(stops.load(Ordering::SeqCst), 1);
        assert!(ticket.acquire().is_err());
        assert_eq!(registry.count.load(Ordering::SeqCst), 0);
    }
    #[test]
    fn inactive_slots_reopen_and_failed_access_never_consumes_capacity() {
        let registry = Registry::default();
        let (access, starts, stops) = backend(true);
        let root = std::env::temp_dir();
        let mut leases = Vec::new();
        for i in 0..64 {
            registry
                .register(&id(i), &root.join(format!("folder{i}")), access.clone())
                .unwrap();
        }
        for i in 0..32 {
            leases.push(
                registry
                    .ticket(&root.join(format!("folder{i}/song")))
                    .acquire()
                    .unwrap(),
            );
        }
        assert!(
            registry
                .ticket(&root.join("folder32/song"))
                .acquire()
                .is_err()
        );
        drop(leases.pop());
        registry
            .ticket(&root.join("folder32/song"))
            .acquire()
            .unwrap();
        drop(leases);
        assert_eq!(starts.load(Ordering::SeqCst), stops.load(Ordering::SeqCst));
        let (denied, _, _) = backend(false);
        registry
            .register(&id(65), &root.join("denied"), denied)
            .unwrap();
        assert!(
            registry
                .ticket(&root.join("denied/song"))
                .acquire()
                .is_err()
        );
        assert_eq!(registry.count.load(Ordering::SeqCst), 0);
    }
    #[test]
    fn relocation_keeps_old_readers_separate_and_revokes_old_reopen() {
        let registry = Registry::default();
        let root = std::env::temp_dir();
        let (access, starts, stops) = backend(true);
        registry
            .register(&id(0), &root.join("old"), access.clone())
            .unwrap();
        let old = registry.ticket(&root.join("old/song"));
        let reading = old.acquire().unwrap();
        registry
            .register(&id(0), &root.join("new"), access)
            .unwrap();
        let new = registry.ticket(&root.join("new/song")).acquire().unwrap();
        drop(reading);
        assert!(old.acquire().is_err());
        drop(new);
        assert_eq!(starts.load(Ordering::SeqCst), 2);
        assert_eq!(stops.load(Ordering::SeqCst), 2);
        // Component matching cannot grant sibling-prefix paths.
        let sibling = registry
            .ticket(&root.join("new-malicious/song"))
            .acquire()
            .unwrap();
        drop(sibling);
        assert_eq!(starts.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn refreshed_native_url_is_used_after_existing_readers_finish() {
        let registry = Registry::default();
        let root = std::env::temp_dir().join("refresh");
        let (first, starts_first, stops_first) = backend(true);
        let (fresh, starts_fresh, stops_fresh) = backend(true);
        registry.register(&id(0), &root, first).unwrap();
        let ticket = registry.ticket(&root.join("song"));
        let old = ticket.acquire().unwrap();
        registry.register(&id(0), &root, fresh).unwrap();
        let shared = ticket.acquire().unwrap();
        assert_eq!(starts_fresh.load(Ordering::SeqCst), 0);
        drop(old);
        drop(shared);
        assert_eq!(stops_first.load(Ordering::SeqCst), 1);
        drop(ticket.acquire().unwrap());
        assert_eq!(starts_first.load(Ordering::SeqCst), 1);
        assert_eq!(starts_fresh.load(Ordering::SeqCst), 1);
        assert_eq!(stops_fresh.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn concurrent_readers_share_exactly_one_native_start_and_stop() {
        let registry = Registry::default();
        let root = std::env::temp_dir().join("concurrent");
        let (access, starts, stops) = backend(true);
        registry.register(&id(0), &root, access).unwrap();
        let ticket = registry.ticket(&root.join("song"));
        let barrier = Arc::new(std::sync::Barrier::new(9));
        std::thread::scope(|threads| {
            for _ in 0..8 {
                let ticket = ticket.clone();
                let barrier = barrier.clone();
                threads.spawn(move || {
                    let _reader = ticket.acquire().unwrap();
                    barrier.wait();
                    barrier.wait();
                });
            }
            barrier.wait();
            registry.forget(&id(0));
            assert_eq!(starts.load(Ordering::SeqCst), 1);
            assert_eq!(stops.load(Ordering::SeqCst), 0);
            barrier.wait();
        });
        assert_eq!(stops.load(Ordering::SeqCst), 1);
        assert!(ticket.acquire().is_err());
    }

    #[cfg(not(target_os = "ios"))]
    #[test]
    fn operation_error_releases_registered_scope_without_forgetting_saved_access() {
        let root = std::env::temp_dir().join(format!("baka-scope-error-{}", std::process::id()));
        let (access, starts, stops) = backend(true);
        registry().register(&id(100), &root, access).unwrap();
        let failed = crate::with_read::<()>(&root.join("song"), |_| {
            Err(io::Error::other("injected read error"))
        });
        assert!(failed.is_err());
        assert_eq!(starts.load(Ordering::SeqCst), 1);
        assert_eq!(stops.load(Ordering::SeqCst), 1);
        crate::with_read(&root.join("song"), |_| Ok(())).unwrap();
        assert_eq!(starts.load(Ordering::SeqCst), 2);
        assert_eq!(stops.load(Ordering::SeqCst), 2);
        registry().forget(&id(100));
    }
    #[test]
    fn nested_failed_grant_can_use_authorized_parent_without_weakening_exact_binding() {
        let registry = Registry::default();
        let root = std::env::temp_dir().join("nested");
        let (parent, starts, stops) = backend(true);
        let (child, _, _) = backend(false);
        registry.register(&id(0), &root, parent).unwrap();
        registry
            .register(&id(1), &root.join("child"), child)
            .unwrap();
        assert!(
            registry
                .directory_ticket(&id(1), &root.join("child"))
                .unwrap()
                .acquire()
                .is_err()
        );
        drop(registry.ticket(&root.join("child/song")).acquire().unwrap());
        assert_eq!(starts.load(Ordering::SeqCst), 1);
        assert_eq!(stops.load(Ordering::SeqCst), 1);
        assert!(registry.directory_ticket(&id(1), &root).is_err());
    }
}
