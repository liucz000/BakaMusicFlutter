//! Independent SQLite owner for local assets. Domain policy remains in baka-core.
//! No plugin database, network request, file permission or audio player is used.
use baka_core::local_library::{Asset, AssetChange, ImportError, Observation, Scan, reconcile};
use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use std::{path::Path, time::Duration};
use uuid::Uuid;

mod albums;
pub mod alphabetic;
mod artists;
pub mod catalog_sort;
mod collections;
pub mod directory;
pub mod directory_import;
mod favorites;
mod folders;
mod maintenance;
mod metadata;
mod originals;
mod playlists;
mod relocation;
mod removal;
#[cfg(test)]
mod rescan_tests;
mod sources;
pub use albums::{AlbumCandidateEntry, AlbumGroup};
pub use artists::ArtistSummary;
pub use folders::FolderSummary;
pub use metadata::{MetadataEntry, lossy_quality_tier};
pub use playlists::{Playlist, PlaylistEntry};
pub use sources::Source;

const APPLICATION_ID: i64 = 0x42414b4c;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("local_library_directory_io: {0}")]
    DirectoryIo(std::io::Error),
    #[error(transparent)]
    Sql(#[from] rusqlite::Error),
    #[error(transparent)]
    Policy(#[from] ImportError),
    #[error(transparent)]
    Json(#[from] serde_json::Error),
    #[error("local_library_incompatible_database")]
    IncompatibleDatabase,
    #[error("local_library_invalid_input")]
    InvalidInput,
    #[error("local_library_source_missing")]
    SourceMissing,
    #[error("local_library_asset_missing")]
    AssetMissing,
    #[error("local_library_playlist_missing")]
    PlaylistMissing,
    #[error("local_library_playlist_too_large")]
    PlaylistTooLarge,
    #[error("local_library_favorites_too_large")]
    FavoritesTooLarge,
    #[error("local_library_artist_too_large")]
    ArtistTooLarge,
    #[error("local_library_album_too_large")]
    AlbumTooLarge,
    #[error("local_library_browse_too_large")]
    BrowseTooLarge,
    #[error("local_library_folder_too_large")]
    FolderTooLarge,
    #[error("local_library_source_unavailable")]
    SourceUnavailable,
    #[error("local_library_replayed_batch_differs")]
    ReplayMismatch,
}
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, PartialEq, Eq)]
pub enum Commit {
    Applied,
    Replayed,
}

pub(crate) struct DirectoryEvidence<'a> {
    locations: &'a [directory::DirectoryLocation],
    duplicates: &'a [(String, String)],
}

#[derive(Debug, PartialEq, Eq)]
pub struct ScanProgress {
    pub generation: u64,
    pub next_sequence: u64,
    pub committed_observations: u64,
    pub state: String,
}

/// A connection is used by a serialized Rust writer. SQLite IMMEDIATE
/// transactions also serialize independently opened owners of this database.
pub struct Library {
    db: Connection,
}
impl Library {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let mut db = Connection::open(path)?;
        db.create_scalar_function(
            "baka_search_fold",
            1,
            rusqlite::functions::FunctionFlags::SQLITE_UTF8
                | rusqlite::functions::FunctionFlags::SQLITE_DETERMINISTIC
                | rusqlite::functions::FunctionFlags::SQLITE_INNOCUOUS,
            |context| Ok(baka_core::search_text::fold(&context.get::<String>(0)?)),
        )?;
        db.create_collation("baka_natural_v1", baka_core::natural_order::compare)?;
        db.busy_timeout(Duration::from_secs(5))?;
        db.pragma_update(None, "foreign_keys", true)?;
        let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let version: i64 = tx.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let app: i64 = tx.pragma_query_value(None, "application_id", |r| r.get(0))?;
        if version == 0 && app == 0 {
            let tables: i64 = tx.query_row(
                "SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
                [],
                |r| r.get(0),
            )?;
            if tables != 0 {
                return Err(Error::IncompatibleDatabase);
            }
            tx.execute_batch(include_str!("schema.sql"))?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", 1)?;
        } else if !(1..=16).contains(&version) || app != APPLICATION_ID {
            return Err(Error::IncompatibleDatabase);
        }
        if version < 2 {
            tx.execute_batch(include_str!("migration_v2.sql"))?;
            tx.pragma_update(None, "user_version", 2)?;
        }
        if version < 3 {
            tx.execute_batch(include_str!("migration_v3.sql"))?;
            tx.pragma_update(None, "user_version", 3)?;
        }
        if version < 4 {
            tx.execute_batch(include_str!("migration_v4.sql"))?;
            tx.pragma_update(None, "user_version", 4)?;
        }
        if version < 5 {
            tx.execute_batch(include_str!("migration_v5.sql"))?;
            tx.pragma_update(None, "user_version", 5)?;
        }
        if version < 6 {
            tx.execute_batch(include_str!("migration_v6.sql"))?;
            tx.pragma_update(None, "user_version", 6)?;
        }
        if version < 7 {
            tx.execute_batch(include_str!("migration_v7.sql"))?;
            tx.pragma_update(None, "user_version", 7)?;
        }
        if version < 8 {
            albums::migrate(&tx)?;
            tx.pragma_update(None, "user_version", 8)?;
        }
        if version < 9 {
            tx.execute_batch(include_str!("migration_v9.sql"))?;
            tx.pragma_update(None, "user_version", 9)?;
        }
        if version < 10 {
            albums::reindex(&tx)?;
            tx.pragma_update(None, "user_version", 10)?;
        }
        if version < 11 {
            tx.execute_batch(include_str!("migration_v11.sql"))?;
            tx.pragma_update(None, "user_version", 11)?;
        }
        if version < 12 {
            tx.execute_batch(include_str!("migration_v12.sql"))?;
            tx.pragma_update(None, "user_version", 12)?;
        }
        if version < 13 {
            tx.execute_batch(include_str!("migration_v13.sql"))?;
            tx.pragma_update(None, "user_version", 13)?;
        }
        if version < 14 {
            playlists::migrate_overview_order(&tx)?;
            tx.pragma_update(None, "user_version", 14)?;
        }
        if version < 15 {
            metadata::migrate_quality_tiers(&tx)?;
            tx.pragma_update(None, "user_version", 15)?;
        }
        if version < 16 {
            tx.execute_batch("CREATE TABLE IF NOT EXISTS excluded_assets(source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE, locator TEXT NOT NULL, PRIMARY KEY(source_id,locator));")?;
            tx.pragma_update(None, "user_version", 16)?;
        }
        tx.commit()?;
        Ok(Self { db })
    }

    pub fn progress(&self, source: &str) -> Result<ScanProgress> {
        let (generation, sequence, committed, state) = checkpoint(&self.db, source)?;
        Ok(ScanProgress {
            generation: generation as u64,
            next_sequence: sequence as u64,
            committed_observations: committed as u64,
            state,
        })
    }

    /// Discover persisted sources after reopening; bounded independently of assets.
    pub fn sources(&self, after_id: Option<&str>, limit: u32) -> Result<Vec<String>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut query = self
            .db
            .prepare("SELECT id FROM sources WHERE id>?1 ORDER BY id LIMIT ?2")?;
        Ok(query
            .query_map(params![after_id.unwrap_or(""), limit], |r| r.get(0))?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    pub fn create_source(&mut self) -> Result<String> {
        let id = Uuid::new_v4().to_string();
        self.db
            .execute("INSERT INTO sources(id) VALUES (?1)", [&id])?;
        Ok(id)
    }

    /// Restart always takes a fresh durable generation. Already imported assets
    /// survive; an interrupted enumeration never marks unseen assets missing.
    pub fn start_scan(&mut self, source: &str) -> Result<u64> {
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        sources::require_available(&tx, source)?;
        let generation: i64 = tx
            .query_row(
                "SELECT generation FROM sources WHERE id=?1",
                [source],
                |r| r.get(0),
            )
            .optional()?
            .ok_or(Error::SourceMissing)?;
        let next = generation.checked_add(1).ok_or(Error::InvalidInput)?;
        tx.execute("UPDATE sources SET generation=?2, sequence=0, committed=0, state='running' WHERE id=?1", params![source, next])?;
        tx.execute("DELETE FROM batches WHERE source_id=?1", [source])?;
        tx.commit()?;
        Ok(next as u64)
    }

    pub fn pause(&mut self, source: &str, generation: u64) -> Result<()> {
        self.transition(source, generation, "running", "paused")
    }
    pub fn resume(&mut self, source: &str, generation: u64) -> Result<()> {
        self.transition(source, generation, "paused", "running")
    }
    pub fn cancel(&mut self, source: &str, generation: u64) -> Result<()> {
        self.transition(source, generation, "active", "cancelled")
    }
    pub fn fail(&mut self, source: &str, generation: u64) -> Result<()> {
        self.transition(source, generation, "active", "failed")
    }
    fn transition(&mut self, source: &str, generation: u64, from: &str, to: &str) -> Result<()> {
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (current, _, _, state) = checkpoint(&tx, source)?;
        if current != signed(generation)? {
            return Err(ImportError::StaleGeneration.into());
        }
        if state != from && !(from == "active" && matches!(state.as_str(), "running" | "paused")) {
            return Err(ImportError::NotRunning.into());
        }
        tx.execute(
            "UPDATE sources SET state=?2 WHERE id=?1",
            params![source, to],
        )?;
        tx.commit()?;
        Ok(())
    }

    pub fn commit_batch(
        &mut self,
        source: &str,
        generation: u64,
        sequence: u64,
        observations: Vec<Observation>,
        complete: bool,
    ) -> Result<Commit> {
        self.commit_batch_inner(source, generation, sequence, observations, complete, None)
    }

    /// Parent membership supplied by a path scanner or an OS document adapter.
    /// This never infers a parent from an asset URI.
    pub fn commit_directory_batch(
        &mut self,
        source: &str,
        generation: u64,
        sequence: u64,
        observations: Vec<Observation>,
        complete: bool,
        locations: &[directory::DirectoryLocation],
    ) -> Result<Commit> {
        self.commit_copied_directory_batch(
            source,
            generation,
            sequence,
            observations,
            complete,
            DirectoryEvidence {
                locations,
                duplicates: &[],
            },
        )
    }

    pub(crate) fn commit_copied_directory_batch(
        &mut self,
        source: &str,
        generation: u64,
        sequence: u64,
        observations: Vec<Observation>,
        complete: bool,
        evidence: DirectoryEvidence<'_>,
    ) -> Result<Commit> {
        let locations = evidence.locations;
        if observations.len() != locations.len()
            || observations
                .iter()
                .zip(locations)
                .any(|(o, l)| o.locator != l.locator || l.directory_id.is_empty())
        {
            return Err(Error::InvalidInput);
        }
        self.commit_batch_inner(
            source,
            generation,
            sequence,
            observations,
            complete,
            Some(evidence),
        )
    }

    fn commit_batch_inner(
        &mut self,
        source: &str,
        generation: u64,
        sequence: u64,
        observations: Vec<Observation>,
        complete: bool,
        evidence: Option<DirectoryEvidence<'_>>,
    ) -> Result<Commit> {
        let locations = evidence.as_ref().map(|evidence| evidence.locations);
        let duplicates = evidence
            .as_ref()
            .map_or(&[][..], |evidence| evidence.duplicates);
        // Bound before serialization or opening a transaction.
        if observations.len() > baka_core::local_library::MAX_BATCH_SIZE {
            return Err(Error::InvalidInput);
        }
        // Preserve the existing generic batch replay format for older callers.
        let payload = match locations {
            Some(locations) if !duplicates.is_empty() => {
                serde_json::to_string(&(complete, &observations, locations, duplicates))?
            }
            Some(locations) => serde_json::to_string(&(complete, &observations, locations))?,
            None => serde_json::to_string(&(complete, &observations))?,
        };
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (current, next, committed, state) = checkpoint(&tx, source)?;
        if current != signed(generation)? {
            return Err(ImportError::StaleGeneration.into());
        }
        sources::require_available(&tx, source)?;
        // Completed final-batch retries are valid; cancelled/failed work is not.
        if !matches!(state.as_str(), "running" | "complete") {
            return Err(ImportError::NotRunning.into());
        }
        if signed(sequence)? < next {
            let old: Option<String> = tx
                .query_row(
                    "SELECT payload FROM batches WHERE source_id=?1 AND sequence=?2",
                    params![source, signed(sequence)?],
                    |r| r.get(0),
                )
                .optional()?;
            return if old.as_deref() == Some(&payload) {
                Ok(Commit::Replayed)
            } else {
                Err(Error::ReplayMismatch)
            };
        }
        if state != "running" {
            return Err(ImportError::NotRunning.into());
        }
        let mut scan =
            Scan::from_checkpoint(source.to_owned(), generation, next as u64, committed as u64)?;
        let batch = if locations.is_some() {
            scan.prepare_directory(generation, sequence, observations, complete)?
        } else {
            scan.prepare(generation, sequence, observations, complete)?
        };
        scan.validate(&batch)?;
        for observed in batch.observations() {
            if removal::is_excluded(&tx, source, &observed.locator)? {
                continue;
            }
            let existing = tx.query_row(
                "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
                 FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.source_id=?1 AND a.locator=?2",
                params![source, observed.locator], row_asset).optional()?;
            let change = reconcile(
                source,
                observed.clone(),
                existing.as_ref(),
                &Uuid::new_v4().to_string(),
                &Uuid::new_v4().to_string(),
            )?;
            match change {
                AssetChange::Insert { asset } => {
                    tx.execute("INSERT INTO assets(id,source_id,locator,size,modified_ms,available,seen_generation)
                        VALUES(?1,?2,?3,?4,?5,1,?6)", params![asset.id, source, observed.locator, signed(observed.size)?, observed.modified_ms, current])?;
                    tx.execute(
                        "INSERT INTO tracks(id,asset_id) VALUES(?1,?2)",
                        params![asset.track_id, asset.id],
                    )?;
                    albums::index_asset(&tx, source, &asset.id, None)?;
                }
                AssetChange::Refresh {
                    asset_id,
                    metadata_stale,
                    ..
                } => {
                    tx.execute("UPDATE assets SET size=?2,modified_ms=?3,available=1,seen_generation=?4 WHERE id=?1",
                        params![asset_id, signed(observed.size)?, observed.modified_ms, current])?;
                    if metadata_stale {
                        tx.execute(
                            "UPDATE tracks SET metadata_stale=1 WHERE asset_id=?1",
                            [asset_id],
                        )?;
                    }
                }
                AssetChange::Seen { asset_id } => {
                    tx.execute(
                        "UPDATE assets SET seen_generation=?2 WHERE id=?1",
                        params![asset_id, current],
                    )?;
                }
            }
        }
        if batch.marks_unseen_missing() {
            if locations.is_some() && sources::read(&tx, source)?.kind != "mediaStore" {
                // Merge user-owned references before pruning old duplicate rows,
                // inside the same final transaction. Originals remain untouched.
                for (duplicate, kept) in duplicates {
                    tx.execute(
                        "INSERT OR IGNORE INTO favorites(track_id)
                         SELECT kt.id FROM assets da JOIN tracks dt ON dt.asset_id=da.id
                         JOIN favorites f ON f.track_id=dt.id
                         JOIN assets ka ON ka.source_id=da.source_id AND ka.locator=?3
                         JOIN tracks kt ON kt.asset_id=ka.id
                         WHERE da.source_id=?1 AND da.locator=?2 AND ka.seen_generation=?4",
                        params![source, duplicate, kept, current],
                    )?;
                    tx.execute(
                        "UPDATE OR IGNORE playlist_entries SET track_id=(
                         SELECT t.id FROM tracks t JOIN assets a ON a.id=t.asset_id
                         WHERE a.source_id=?1 AND a.locator=?3 AND a.seen_generation=?4)
                         WHERE track_id IN (SELECT t.id FROM tracks t JOIN assets a ON a.id=t.asset_id
                         WHERE a.source_id=?1 AND a.locator=?2)
                         AND EXISTS(SELECT 1 FROM assets WHERE source_id=?1 AND locator=?3 AND seen_generation=?4)",
                        params![source, duplicate, kept, current],
                    )?;
                }
                // A completed directory scan is an authoritative music snapshot.
                // Prune old omissions (including previously misindexed artwork)
                // in this same transaction; partial/failed scans never get here.
                maintenance::remove_unseen(&tx, source, current)?;
            } else {
                tx.execute(
                    "UPDATE assets SET available=0 WHERE source_id=?1 AND seen_generation<>?2",
                    params![source, current],
                )?;
            }
        }
        if let Some(locations) = locations {
            for location in locations {
                if removal::is_excluded(&tx, source, &location.locator)? {
                    continue;
                }
                tx.execute("INSERT INTO asset_directories(asset_id,source_id,directory_id,relative_directory)
                    SELECT id,source_id,?3,?4 FROM assets WHERE source_id=?1 AND locator=?2
                    ON CONFLICT(asset_id) DO UPDATE SET directory_id=excluded.directory_id,relative_directory=excluded.relative_directory",
                    params![source, location.locator, location.directory_id, location.relative_directory])?;
                let asset: String = tx.query_row(
                    "SELECT id FROM assets WHERE source_id=?1 AND locator=?2",
                    params![source, location.locator],
                    |r| r.get(0),
                )?;
                albums::index_current_asset(&tx, source, &asset)?;
            }
        }
        scan.acknowledge(&batch)?;
        let next = next.checked_add(1).ok_or(Error::InvalidInput)?;
        tx.execute(
            "INSERT INTO batches(source_id,sequence,payload) VALUES(?1,?2,?3)",
            params![source, signed(sequence)?, payload],
        )?;
        tx.execute(
            "UPDATE sources SET sequence=?2,committed=?3,state=?4 WHERE id=?1",
            params![
                source,
                next,
                signed(scan.committed())?,
                if complete { "complete" } else { "running" }
            ],
        )?;
        tx.commit()?;
        Ok(Commit::Applied)
    }

    /// Stable identity lookup; never substitutes another asset.
    pub fn asset(&self, id: &str) -> Result<Asset> {
        self.db.query_row(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
             FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.id=?1",
            [id], row_asset).optional()?.ok_or(Error::AssetMissing)
    }

    /// Exact source/locator lookup for authorized document batch enrichment.
    pub fn asset_by_locator(&self, source: &str, locator: &str) -> Result<Asset> {
        self.db.query_row(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
             FROM assets a JOIN tracks t ON t.asset_id=a.id WHERE a.source_id=?1 AND a.locator=?2",
            params![source, locator], row_asset,
        ).optional()?.ok_or(Error::AssetMissing)
    }

    /// Keyset pagination, including missing assets. No full-library fetch/sort.
    pub fn page(&self, source: &str, after_id: Option<&str>, limit: u32) -> Result<Vec<Asset>> {
        if limit == 0 || limit > 256 {
            return Err(Error::InvalidInput);
        }
        let mut query = self.db.prepare(
            "SELECT a.id,t.id,a.source_id,a.locator,a.size,a.modified_ms,a.available,t.metadata_revision
             FROM assets a JOIN tracks t ON t.asset_id=a.id
             WHERE a.source_id=?1 AND a.id>?2 ORDER BY a.id LIMIT ?3")?;
        Ok(query
            .query_map(params![source, after_id.unwrap_or(""), limit], row_asset)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }
}
/// Count the normal JSON encoding without retaining a temporary byte buffer.
fn encoded_size(value: &(impl serde::Serialize + ?Sized)) -> Result<usize> {
    struct Counter(usize);
    impl std::io::Write for Counter {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            self.0 = self
                .0
                .checked_add(bytes.len())
                .ok_or_else(|| std::io::Error::other("JSON size overflow"))?;
            Ok(bytes.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut counter = Counter(0);
    serde_json::to_writer(&mut counter, value)?;
    Ok(counter.0)
}

fn signed(value: u64) -> Result<i64> {
    i64::try_from(value).map_err(|_| Error::InvalidInput)
}
fn checkpoint(db: &Connection, source: &str) -> Result<(i64, i64, i64, String)> {
    db.query_row(
        "SELECT generation,sequence,committed,state FROM sources WHERE id=?1",
        [source],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
    )
    .optional()?
    .ok_or(Error::SourceMissing)
}
fn row_asset(r: &rusqlite::Row<'_>) -> rusqlite::Result<Asset> {
    Ok(Asset {
        id: r.get(0)?,
        track_id: r.get(1)?,
        source_id: r.get(2)?,
        observed: Observation {
            locator: r.get(3)?,
            size: r.get::<_, i64>(4)? as u64,
            modified_ms: r.get(5)?,
        },
        available: r.get(6)?,
        metadata_revision: r.get::<_, i64>(7)? as u64,
    })
}

#[cfg(test)]
mod tests;
