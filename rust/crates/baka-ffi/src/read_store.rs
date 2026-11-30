//! Bounded durable provider reads. Expiry controls freshness, never retention.
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde_json::{Value, json};
use std::{
    collections::HashSet,
    io::Write,
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const MAX_STORE_BYTES: i64 = 1024 * 1024 * 1024;

// The lock also fences active disk operations against account invalidation.
fn disabled() -> &'static Mutex<HashSet<PathBuf>> {
    static DISABLED: OnceLock<Mutex<HashSet<PathBuf>>> = OnceLock::new();
    DISABLED.get_or_init(Mutex::default)
}

#[derive(Clone)]
pub(crate) struct Store {
    path: PathBuf,
}

pub(crate) struct Saved {
    pub value: Value,
    pub remaining: Duration,
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(i64::MAX as u128) as i64
}

impl Store {
    pub(crate) fn for_slot(slot: &crate::RegisteredPlugin) -> Option<Self> {
        let store = Self::for_slot_unchecked(slot)?;
        let blocked = disabled().lock().ok()?;
        store.available(&blocked).then_some(store)
    }

    fn for_slot_unchecked(slot: &crate::RegisteredPlugin) -> Option<Self> {
        let (root, id, variables) = slot.read_storage_context()?;
        Self::location(Path::new(&root), &id, &variables)
    }

    fn marker(&self) -> PathBuf {
        self.path.with_file_name("invalidated")
    }

    fn available(&self, blocked: &HashSet<PathBuf>) -> bool {
        !blocked.contains(&self.path) && matches!(self.marker().try_exists(), Ok(false))
    }

    fn location(root: &Path, id: &str, variables: &str) -> Option<Self> {
        if !root.is_absolute() {
            return None;
        }
        let variables: Value = serde_json::from_str(variables).ok()?;
        let namespace = super::key(&json!([id, variables]));
        Some(Self {
            path: root
                .join("saved-reads")
                .join(namespace)
                .join("reads.sqlite3"),
        })
    }

    fn open(&self, create: bool) -> Option<Connection> {
        let mut flags = OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX;
        if create {
            std::fs::create_dir_all(self.path.parent()?).ok()?;
            flags |= OpenFlags::SQLITE_OPEN_CREATE;
        }
        let db = Connection::open_with_flags(&self.path, flags).ok()?;
        db.busy_timeout(Duration::from_millis(100)).ok()?;
        if create {
            db.execute_batch(
                "CREATE TABLE IF NOT EXISTS reads (
                    key TEXT PRIMARY KEY,
                    body BLOB NOT NULL,
                    saved_at INTEGER NOT NULL,
                    expires_at INTEGER NOT NULL,
                    touched INTEGER NOT NULL
                );
                CREATE INDEX IF NOT EXISTS reads_lru ON reads(touched);",
            )
            .ok()?;
        }
        Some(db)
    }

    pub(crate) fn read(&self, key: &str) -> Option<Saved> {
        let blocked = disabled().lock().ok()?;
        if !self.available(&blocked) {
            return None;
        }
        // Without CREATE, cache misses do not materialize empty databases.
        let mut db = self.open(false)?;
        let tx = db
            .transaction_with_behavior(TransactionBehavior::Immediate)
            .ok()?;
        let (body, saved_at, expires): (Vec<u8>, i64, i64) = tx
            .query_row(
                "SELECT body,saved_at,expires_at FROM reads WHERE key=?1 AND length(body)<=?2",
                params![key, super::MAX_VALUE_BYTES as i64],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()
            .ok()??;
        let value = serde_json::from_slice(&body).ok()?;
        tx.execute(
            "UPDATE reads SET touched=(SELECT COALESCE(MAX(touched),0)+1 FROM reads) WHERE key=?1",
            [key],
        )
        .ok()?;
        tx.commit().ok()?;
        let remaining = Duration::from_millis(
            expires
                .saturating_sub(now_ms())
                .max(0)
                .min(expires.saturating_sub(saved_at).max(0)) as u64,
        );
        Some(Saved { value, remaining })
    }

    pub(crate) fn write(&self, key: &str, value: &Value, ttl: Duration) -> Option<()> {
        self.write_with_budget(key, value, ttl, MAX_STORE_BYTES)
    }

    fn write_with_budget(
        &self,
        key: &str,
        value: &Value,
        ttl: Duration,
        budget: i64,
    ) -> Option<()> {
        // Stop serialization at the admission limit instead of allocating an
        // unbounded temporary body for an oversized provider response.
        struct Limited(Vec<u8>);
        impl Write for Limited {
            fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
                if bytes.len() > super::MAX_VALUE_BYTES.saturating_sub(self.0.len()) {
                    return Err(std::io::Error::other("saved read too large"));
                }
                self.0.extend_from_slice(bytes);
                Ok(bytes.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }
        let mut body = Limited(Vec::new());
        serde_json::to_writer(&mut body, value).ok()?;
        let blocked = disabled().lock().ok()?;
        if !self.available(&blocked) {
            return None;
        }
        let saved_at = now_ms();
        let mut expires = saved_at.saturating_add(ttl.as_millis().min(i64::MAX as u128) as i64);
        if let Some(at) = value
            .get("refreshAt")
            .and_then(Value::as_f64)
            .filter(|at| at.is_finite())
        {
            expires = expires.min(at.clamp(i64::MIN as f64, i64::MAX as f64) as i64);
        }
        let mut db = self.open(true)?;
        let tx = db
            .transaction_with_behavior(TransactionBehavior::Immediate)
            .ok()?;
        tx.execute(
            "INSERT INTO reads(key,body,saved_at,expires_at,touched)
             VALUES(?1,?2,?3,?4,(SELECT COALESCE(MAX(touched),0)+1 FROM reads))
             ON CONFLICT(key) DO UPDATE SET body=excluded.body,
                saved_at=excluded.saved_at,expires_at=excluded.expires_at,touched=excluded.touched",
            params![key, body.0, saved_at, expires],
        )
        .ok()?;
        let mut bytes: i64 = tx
            .query_row(
                "SELECT COALESCE(SUM(length(body)),0) FROM reads",
                [],
                |row| row.get(0),
            )
            .ok()?;
        while bytes > budget {
            let (oldest, size): (String, i64) = tx
                .query_row(
                    "SELECT key,length(body) FROM reads WHERE key<>?1 ORDER BY touched,key LIMIT 1",
                    [key],
                    |row| Ok((row.get(0)?, row.get(1)?)),
                )
                .ok()?;
            tx.execute("DELETE FROM reads WHERE key=?1", [oldest])
                .ok()?;
            bytes -= size;
        }
        tx.commit().ok()?;
        Some(())
    }

    pub(crate) fn remove(&self, key: &str) -> Option<()> {
        let blocked = disabled().lock().ok()?;
        if !self.available(&blocked) {
            return None;
        }
        if !self.path.try_exists().ok()? {
            return Some(());
        }
        self.open(false)?
            .execute("DELETE FROM reads WHERE key=?1", [key])
            .ok()?;
        Some(())
    }

    fn clear(&self) -> Option<()> {
        let mut blocked = disabled().lock().ok()?;
        blocked.insert(self.path.clone());
        // Persist the block before touching SQLite. A failed clear remains
        // blocked after restart wherever the storage can accept this marker.
        let marker = self.marker();
        let _marked = (|| -> std::io::Result<()> {
            std::fs::create_dir_all(marker.parent().unwrap())?;
            let file = std::fs::File::create(&marker)?;
            file.sync_all()
        })();
        if self.path.try_exists().ok()? {
            self.open(false)?.execute("DELETE FROM reads", []).ok()?;
        }
        match std::fs::remove_file(marker) {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => return None,
        }
        blocked.remove(&self.path);
        Some(())
    }
}

/// Fully read-only storage cannot persist a failed invalidation across restart;
/// account owners must report failure rather than promise durable retirement.
pub(crate) fn clear(slot: &crate::RegisteredPlugin) -> Option<()> {
    let Some((root, id, variables)) = slot.read_storage_context() else {
        return Some(());
    };
    Store::location(Path::new(&root), &id, &variables)?.clear()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reopen_retains_expired_values_and_provider_deadlines() {
        let root = tempfile::tempdir().unwrap();
        let store = Store::location(root.path(), "provider", "{}").unwrap();
        assert!(store.read("missing").is_none());
        assert!(!store.path.exists());
        store
            .write("fresh", &json!([1]), Duration::from_secs(60))
            .unwrap();
        store.write("expired", &json!([2]), Duration::ZERO).unwrap();
        store
            .write("deadline", &json!({"refreshAt":1}), Duration::MAX)
            .unwrap();
        let reopened = Store::location(root.path(), "provider", "{}").unwrap();
        let saved = reopened.read("fresh").unwrap();
        assert_eq!(saved.value, json!([1]));
        assert!(!saved.remaining.is_zero());
        assert!(saved.remaining <= Duration::from_secs(60));
        assert!(reopened.read("expired").unwrap().remaining.is_zero());
        assert!(reopened.read("deadline").unwrap().remaining.is_zero());
        // A clock correction cannot grant more than the original lifetime.
        let future = now_ms() + 60_000;
        reopened
            .open(false)
            .unwrap()
            .execute(
                "UPDATE reads SET saved_at=?1,expires_at=?2 WHERE key='fresh'",
                params![future, future + 5_000],
            )
            .unwrap();
        assert_eq!(
            reopened.read("fresh").unwrap().remaining,
            Duration::from_secs(5)
        );
        reopened.clear().unwrap();
        assert!(store.read("fresh").is_none());
    }

    #[test]
    fn namespaces_are_canonical_and_typed_keys_stay_distinct() {
        let root = tempfile::tempdir().unwrap();
        let a = Store::location(root.path(), "a", r#"{"b":2,"a":1}"#).unwrap();
        let same = Store::location(root.path(), "a", r#"{"a":1,"b":2}"#).unwrap();
        let other = Store::location(root.path(), "b", r#"{"a":1,"b":2}"#).unwrap();
        let config = Store::location(root.path(), "a", r#"{"a":"1","b":2}"#).unwrap();
        assert_eq!(a.path, same.path);
        assert_ne!(a.path, other.path);
        assert_ne!(a.path, config.path);
        let number = super::super::key(&json!([1]));
        let string = super::super::key(&json!(["1"]));
        a.write(&number, &json!(1), Duration::MAX).unwrap();
        a.write(&string, &json!(2), Duration::MAX).unwrap();
        assert_eq!(same.read(&number).unwrap().value, 1);
        assert_eq!(same.read(&string).unwrap().value, 2);
        assert!(other.read(&number).is_none());
        other.clear().unwrap();
        assert!(a.read(&number).is_some());
    }

    #[test]
    fn corrupt_unavailable_and_oversized_values_are_nonfatal() {
        let root = tempfile::tempdir().unwrap();
        assert!(Store::location(Path::new("relative"), "a", "{}").is_none());
        let store = Store::location(root.path(), "a", "{}").unwrap();
        std::fs::create_dir_all(store.path.parent().unwrap()).unwrap();
        std::fs::write(&store.path, b"invalid SQLite").unwrap();
        assert!(store.read("key").is_none());
        assert!(store.write("key", &json!(1), Duration::MAX).is_none());
        assert!(store.clear().is_none());
        let blocked = Store::location(&store.path, "b", "{}").unwrap();
        assert!(blocked.write("key", &json!(1), Duration::MAX).is_none());
        let good = Store::location(root.path(), "good", "{}").unwrap();
        assert!(
            good.write(
                "key",
                &json!("x".repeat(super::super::MAX_VALUE_BYTES)),
                Duration::MAX
            )
            .is_none()
        );
        assert!(!good.path.exists());
    }

    #[test]
    fn failed_clear_blocks_existing_handles_and_persists_until_explicit_retry() {
        let root = tempfile::tempdir().unwrap();
        let store = Store::location(root.path(), "a", "{}").unwrap();
        store.write("key", &json!(1), Duration::MAX).unwrap();
        std::fs::write(&store.path, b"invalid SQLite").unwrap();
        assert!(store.clear().is_none());
        assert!(store.marker().exists());
        assert!(store.read("key").is_none());
        assert!(store.write("key", &json!(2), Duration::MAX).is_none());
        // Simulate a process restart: the disk tombstone alone keeps it closed.
        disabled().lock().unwrap().remove(&store.path);
        assert!(store.read("key").is_none());
        assert!(store.write("key", &json!(2), Duration::MAX).is_none());
        std::fs::remove_file(&store.path).unwrap();
        store.clear().unwrap();
        assert!(!store.marker().exists());
        store.write("key", &json!(3), Duration::MAX).unwrap();
        assert_eq!(store.read("key").unwrap().value, 3);
    }

    #[test]
    fn quota_prunes_least_recently_used_and_preserves_newest() {
        let root = tempfile::tempdir().unwrap();
        let store = Store::location(root.path(), "quota", "{}").unwrap();
        // Each serialized string occupies three UTF-8 bytes.
        for key in ["a", "b"] {
            store
                .write_with_budget(key, &json!(key), Duration::MAX, 6)
                .unwrap();
        }
        assert!(store.read("a").is_some());
        store
            .write_with_budget("c", &json!("c"), Duration::MAX, 6)
            .unwrap();
        assert!(store.read("b").is_none());
        assert!(store.read("a").is_some());
        assert!(store.read("c").is_some());
        // A larger newest body can require retiring every prior row.
        store
            .write_with_budget("d", &json!("four"), Duration::MAX, 6)
            .unwrap();
        assert!(store.read("a").is_none());
        assert!(store.read("c").is_none());
        assert_eq!(store.read("d").unwrap().value, "four");
        let bytes: i64 = store
            .open(false)
            .unwrap()
            .query_row("SELECT SUM(length(body)) FROM reads", [], |row| row.get(0))
            .unwrap();
        assert_eq!(bytes, 6);
    }

    #[test]
    fn quota_failure_rolls_back_insert_and_prior_evictions() {
        let root = tempfile::tempdir().unwrap();
        let store = Store::location(root.path(), "rollback", "{}").unwrap();
        for key in ["a", "b"] {
            store
                .write_with_budget(key, &json!(key), Duration::MAX, 6)
                .unwrap();
        }
        store
            .open(false)
            .unwrap()
            .execute_batch(
                "CREATE TRIGGER block_second_eviction BEFORE DELETE ON reads
             WHEN OLD.key='b' BEGIN SELECT RAISE(ABORT,'held row'); END;",
            )
            .unwrap();
        // Retires a, then fails on b: both the new row and a's eviction
        // must roll back together rather than leave a partial prune.
        assert!(
            store
                .write_with_budget("c", &json!("c"), Duration::MAX, 3)
                .is_none()
        );
        assert_eq!(store.read("a").unwrap().value, "a");
        assert_eq!(store.read("b").unwrap().value, "b");
        assert!(store.read("c").is_none());
    }

    #[test]
    fn remove_is_typed_key_scoped_and_respects_invalidation() {
        let root = tempfile::tempdir().unwrap();
        let store = Store::location(root.path(), "remove", "{}").unwrap();
        assert_eq!(store.remove("absent"), Some(()));
        assert!(!store.path.exists());
        for key in ["one' OR 1=1 --", "two"] {
            store.write(key, &json!(key), Duration::MAX).unwrap();
        }
        assert_eq!(store.remove("one' OR 1=1 --"), Some(()));
        assert!(store.read("one' OR 1=1 --").is_none());
        assert!(store.read("two").is_some());
        std::fs::write(store.marker(), []).unwrap();
        assert_eq!(store.remove("two"), None);
        std::fs::remove_file(store.marker()).unwrap();
        assert!(store.read("two").is_some());
    }
}
