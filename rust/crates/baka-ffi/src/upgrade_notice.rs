//! Read-only presence check for the local-first upgrade notice. Never loads scripts
//! or returns legacy titles/identities, and never creates or migrates a database.
use rusqlite::{Connection, OpenFlags};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{path::Path, time::Duration};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Input {
    version: u32,
    database: String,
    legacy_queue: Value,
    plugins: Value,
}

pub(super) fn command(value: Value) -> Result<Value, String> {
    let input: Input = serde_json::from_value(value).map_err(|_| "upgrade_notice_invalid_input")?;
    if input.version != 1 || !Path::new(&input.database).is_absolute() {
        return Err("upgrade_notice_invalid_input".into());
    }
    let db = Connection::open_with_flags(&input.database, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|_| "upgrade_notice_store_unavailable")?;
    db.busy_timeout(Duration::from_millis(250))
        .map_err(|_| "upgrade_notice_store_unavailable")?;
    // Existing online-store schema belongs to LibraryDb. Only existence bits leave
    // this read transaction; no online catalog is exposed in the local workspace.
    let collections: bool = db
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM playlists) OR EXISTS(SELECT 1 FROM favorites)
         OR EXISTS(SELECT 1 FROM history) OR EXISTS(SELECT 1 FROM plugin_registry)",
            [],
            |row| row.get(0),
        )
        .map_err(|_| "upgrade_notice_store_unavailable")?;
    let queue = saved_array(&input.legacy_queue, Some("queue"));
    let plugins = saved_array(&input.plugins, None);
    Ok(json!({"hasPreservedData": collections || queue || plugins}))
}

fn saved_array(raw: &Value, field: Option<&str>) -> bool {
    let Some(text) = raw.as_str().filter(|text| text.len() <= 8 * 1024 * 1024) else {
        return false;
    };
    let Ok(value) = serde_json::from_str::<Value>(text) else {
        return false;
    };
    let array = field.map_or(&value, |field| &value[field]);
    array.as_array().is_some_and(|items| !items.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture() -> (tempfile::TempDir, Value) {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("legacy.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch(
                "CREATE TABLE playlists(id TEXT); CREATE TABLE favorites(id TEXT);
             CREATE TABLE history(id TEXT); CREATE TABLE plugin_registry(id TEXT);",
            )
            .unwrap();
        let input = json!({"version":1,"database":path,"legacyQueue":null,"plugins":null});
        (directory, input)
    }
    #[test]
    fn fresh_and_corrupt_preferences_do_not_claim_existing_data() {
        let (_directory, mut input) = fixture();
        for raw in [
            Value::Null,
            json!(true),
            json!("broken"),
            json!("null"),
            json!("[]"),
            json!("{\"queue\":[]}"),
        ] {
            input["legacyQueue"] = raw.clone();
            input["plugins"] = raw;
            assert_eq!(
                command(input.clone()).unwrap(),
                json!({"hasPreservedData":false})
            );
        }
    }
    #[test]
    fn collections_and_legacy_preferences_are_only_read() {
        let (_directory, mut input) = fixture();
        let path = input["database"].as_str().unwrap().to_owned();
        for table in ["playlists", "favorites", "history", "plugin_registry"] {
            let db = Connection::open(&path).unwrap();
            db.execute(
                &format!("INSERT INTO {table} VALUES('private identity')"),
                [],
            )
            .unwrap();
            let before = std::fs::read(&path).unwrap();
            assert_eq!(
                command(input.clone()).unwrap(),
                json!({"hasPreservedData":true})
            );
            assert_eq!(std::fs::read(&path).unwrap(), before);
            db.execute(&format!("DELETE FROM {table}"), []).unwrap();
        }
        for (key, raw) in [
            (
                "legacyQueue",
                json!({"queue":[{"platform":"old","raw":{"id":1,"title":"private title"}}]}),
            ),
            (
                "plugins",
                json!([{"script":"throw new Error('must not run')"}]),
            ),
        ] {
            input[key] = json!(raw.to_string());
            assert_eq!(
                command(input.clone()).unwrap(),
                json!({"hasPreservedData":true})
            );
            input[key] = Value::Null;
        }
    }
    #[test]
    fn absent_or_broken_database_is_not_created_or_acknowledged() {
        let (directory, mut input) = fixture();
        let path = directory.path().join("absent.db");
        input["database"] = json!(path);
        assert!(command(input.clone()).is_err());
        assert!(!path.exists());
        std::fs::write(&path, b"broken store").unwrap();
        assert!(command(input.clone()).is_err());
        assert_eq!(std::fs::read(&path).unwrap(), b"broken store");
        input["database"] = json!("relative.db");
        assert!(command(input).is_err());
    }
}
