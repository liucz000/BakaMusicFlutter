use super::{Error, Library, Result, sources};
use rusqlite::{TransactionBehavior, params};

/// Called only within the successful final directory-batch transaction. Remove
/// index references, never source files, other sources, or playlist containers.
pub(super) fn remove_unseen(
    transaction: &rusqlite::Transaction<'_>,
    source: &str,
    generation: i64,
) -> Result<()> {
    for table in ["favorites", "playlist_entries"] {
        transaction.execute(
            &format!(
                "DELETE FROM {table} WHERE track_id IN (
                    SELECT t.id FROM tracks t JOIN assets a ON a.id=t.asset_id
                    WHERE a.source_id=?1 AND a.seen_generation<>?2)"
            ),
            params![source, generation],
        )?;
    }
    transaction.execute(
        "DELETE FROM tracks WHERE asset_id IN (
            SELECT id FROM assets WHERE source_id=?1 AND seen_generation<>?2)",
        params![source, generation],
    )?;
    // Metadata, artists, albums and directory memberships cascade from assets.
    transaction.execute(
        "DELETE FROM assets WHERE source_id=?1 AND seen_generation<>?2",
        params![source, generation],
    )?;
    Ok(())
}

impl Library {
    pub fn was_source_removed(&self, kind: &str, grant_ref: &str) -> Result<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS(SELECT 1 FROM removed_sources WHERE kind=?1 AND grant_ref=?2)",
            params![kind, grant_ref],
            |row| row.get(0),
        )?)
    }

    pub fn missing_count(&self, source: &str) -> Result<i64> {
        self.source(source)?;
        Ok(self.db.query_row(
            "SELECT count(*) FROM assets WHERE source_id=?1 AND available=0",
            [source],
            |row| row.get(0),
        )?)
    }

    pub fn remove_missing(&mut self, source: &str) -> Result<usize> {
        self.remove_library_records(source, true)
    }

    pub fn remove_source(&mut self, source: &str) -> Result<usize> {
        self.remove_library_records(source, false)
    }

    fn remove_library_records(&mut self, source: &str, missing_only: bool) -> Result<usize> {
        self.source(source)?;
        let transaction = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        if missing_only {
            sources::require_available(&transaction, source)?;
            let state: String = transaction.query_row(
                "SELECT state FROM sources WHERE id=?1",
                [source],
                |row| row.get(0),
            )?;
            if matches!(state.as_str(), "running" | "paused") {
                return Err(Error::InvalidInput);
            }
        }
        for table in ["favorites", "playlist_entries"] {
            transaction.execute(
                &format!(
                    "DELETE FROM {table} WHERE track_id IN (
                    SELECT t.id FROM tracks t JOIN assets a ON a.id=t.asset_id
                    WHERE a.source_id=?1 AND (?2=0 OR a.available=0))"
                ),
                params![source, missing_only],
            )?;
        }
        transaction.execute(
            "DELETE FROM tracks WHERE asset_id IN (
                SELECT id FROM assets WHERE source_id=?1 AND (?2=0 OR available=0))",
            params![source, missing_only],
        )?;
        let removed = transaction.execute(
            "DELETE FROM assets WHERE source_id=?1 AND (?2=0 OR available=0)",
            params![source, missing_only],
        )?;
        if missing_only && removed == 0 {
            transaction.commit()?;
            return Ok(0);
        }
        transaction.execute("DELETE FROM batches WHERE source_id=?1", [source])?;
        if missing_only {
            let generation: i64 = transaction.query_row(
                "SELECT generation FROM sources WHERE id=?1",
                [source],
                |row| row.get(0),
            )?;
            let next = generation.checked_add(1).ok_or(Error::InvalidInput)?;
            transaction.execute(
                "UPDATE sources SET generation=?2,sequence=0,committed=0,state='idle' WHERE id=?1",
                params![source, next],
            )?;
        } else {
            transaction.execute(
                "INSERT OR IGNORE INTO removed_sources(kind,grant_ref)
                 SELECT kind,grant_ref FROM sources WHERE id=?1 AND grant_ref IS NOT NULL",
                [source],
            )?;
            transaction.execute("DELETE FROM sources WHERE id=?1", [source])?;
        }
        transaction.commit()?;
        Ok(removed)
    }
}
