//! Source registry stores opaque adapter references, never OS permission bytes.
use super::{Error, Library, Result, signed};
use baka_core::local_library::ImportError;
use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::Serialize;
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Source {
    pub id: String,
    pub label: String,
    pub kind: String,
    pub grant_ref: Option<String>,
    pub availability: String,
    /// String representation is shared with the existing FFI counter contract.
    pub generation: String,
}
const FIELDS: &str = "id,label,kind,grant_ref,availability,generation";
fn row(r: &rusqlite::Row<'_>) -> rusqlite::Result<Source> {
    Ok(Source {
        id: r.get(0)?,
        label: r.get(1)?,
        kind: r.get(2)?,
        grant_ref: r.get(3)?,
        availability: r.get(4)?,
        generation: r.get::<_, i64>(5)?.to_string(),
    })
}
pub(super) fn read(db: &Connection, id: &str) -> Result<Source> {
    db.query_row(
        &format!("SELECT {FIELDS} FROM sources WHERE id=?1"),
        [id],
        row,
    )
    .optional()?
    .ok_or(Error::SourceMissing)
}
pub(super) fn require_available(db: &Connection, source: &str) -> Result<()> {
    if read(db, source)?.availability != "available" {
        return Err(Error::SourceUnavailable);
    }
    Ok(())
}
impl Library {
    /// Idempotent for kind + exact reference. Registering never grants access;
    /// only an adapter which checked OS permission should mark it available.
    pub fn register_source(&mut self, label: &str, kind: &str, grant_ref: &str) -> Result<Source> {
        if label.trim().is_empty()
            || label.len() > 1024
            || grant_ref.trim().is_empty()
            || grant_ref.len() > 4096
            || label.contains('\0')
            || grant_ref.contains('\0')
            || !matches!(
                kind,
                "directory"
                    | "documentTree"
                    | "mediaStore"
                    | "securityScopedBookmark"
                    | "managedFiles"
            )
        {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let existing = tx
            .query_row(
                &format!("SELECT {FIELDS} FROM sources WHERE kind=?1 AND grant_ref=?2"),
                params![kind, grant_ref],
                row,
            )
            .optional()?;
        if let Some(source) = existing {
            return Ok(source);
        }
        let id = Uuid::new_v4().to_string();
        tx.execute("INSERT INTO sources(id,label,kind,grant_ref,availability) VALUES(?1,?2,?3,?4,'permissionRequired')",
            params![id,label,kind,grant_ref])?;
        tx.execute(
            "DELETE FROM removed_sources WHERE kind=?1 AND grant_ref=?2",
            params![kind, grant_ref],
        )?;
        let source = read(&tx, &id)?;
        tx.commit()?;
        Ok(source)
    }
    pub fn source(&self, id: &str) -> Result<Source> {
        read(&self.db, id)
    }
    pub fn source_page(&self, after_id: Option<&str>, limit: u32) -> Result<Vec<Source>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut query = self.db.prepare(&format!(
            "SELECT {FIELDS} FROM sources WHERE id>?1 ORDER BY id LIMIT ?2"
        ))?;
        Ok(query
            .query_map(params![after_id.unwrap_or(""), limit], row)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }
    /// CAS blocks late permission callbacks after a newer scan/status change.
    /// All real availability changes invalidate the generation. Active scans
    /// become cancelled and must restart even after permission is restored.
    /// Asset availability/identity remains intact; offline is not a missing file.
    pub fn set_source_availability(
        &mut self,
        id: &str,
        generation: u64,
        availability: &str,
    ) -> Result<Source> {
        if !matches!(availability, "available" | "permissionRequired" | "offline") {
            return Err(Error::InvalidInput);
        }
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let source = read(&tx, id)?;
        let current: i64 = source.generation.parse().map_err(|_| Error::InvalidInput)?;
        if current != signed(generation)? {
            return Err(ImportError::StaleGeneration.into());
        }
        if source.availability == availability {
            return Ok(source);
        }
        let next = current.checked_add(1).ok_or(Error::InvalidInput)?;
        tx.execute("UPDATE sources SET availability=?2,generation=?3,
            state=CASE WHEN state IN ('running','paused') THEN 'cancelled' ELSE state END WHERE id=?1",
            params![id,availability,next])?;
        tx.execute("DELETE FROM batches WHERE source_id=?1", [id])?;
        let source = read(&tx, id)?;
        tx.commit()?;
        Ok(source)
    }
}
