//! Private durable ledger. Connections are retained by the coordinator, never
//! reopened on progress callbacks. All externally observable mutations commit first.
use rusqlite::Connection;

pub(crate) fn open(path: &str) -> Result<Connection, String> {
    let existing = std::path::Path::new(path).exists();
    let mut connection = Connection::open(path).map_err(|e| e.to_string())?;
    connection
        .busy_timeout(std::time::Duration::from_secs(5))
        .map_err(|e| e.to_string())?;
    connection.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
      CREATE TABLE IF NOT EXISTS dl2_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT OR IGNORE INTO dl2_meta VALUES ('epoch','1');
      INSERT OR IGNORE INTO dl2_meta VALUES ('ready','false');
      INSERT OR IGNORE INTO dl2_meta VALUES ('concurrency','2');
      CREATE TABLE IF NOT EXISTS dl2_allocated_ids (id TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS dl2_jobs (id TEXT PRIMARY KEY, request_key TEXT NOT NULL, canonical TEXT NOT NULL, phase TEXT NOT NULL, snapshot TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS dl2_pending ON dl2_jobs(phase);
      CREATE INDEX IF NOT EXISTS dl2_request ON dl2_jobs(request_key);
      CREATE TABLE IF NOT EXISTS dl2_commands (epoch TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, result TEXT NOT NULL, PRIMARY KEY(epoch,id));
      CREATE TABLE IF NOT EXISTS dl2_events (id TEXT PRIMARY KEY, payload TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS dl2_legacy (run TEXT NOT NULL, legacy TEXT NOT NULL, original TEXT NOT NULL, job TEXT, PRIMARY KEY(run,legacy));
      CREATE TABLE IF NOT EXISTS dl2_blocks (key TEXT PRIMARY KEY, revision TEXT NOT NULL);
    ").map_err(|e| e.to_string())?;
    if existing {
        let tx = connection.transaction().map_err(|e| e.to_string())?;
        let previous: String = tx
            .query_row("SELECT value FROM dl2_meta WHERE key='epoch'", [], |r| {
                r.get(0)
            })
            .map_err(|e| e.to_string())?;
        let value: u64 = previous.parse().map_err(|_| "invalid_command_epoch")?;
        if previous != value.to_string() {
            return Err("invalid_command_epoch".into());
        }
        let next = value.checked_add(1).ok_or("counter_exhausted")?.to_string();
        tx.execute("UPDATE dl2_meta SET value=? WHERE key='epoch'", [next])
            .map_err(|e| e.to_string())?;
        tx.execute("DELETE FROM dl2_commands", [])
            .map_err(|e| e.to_string())?;
        tx.commit().map_err(|e| e.to_string())?;
    }
    Ok(connection)
}
