//! Successful lyric bodies are durable user data, with no age-based eviction.
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::Value;
use std::path::Path;

fn open(root: &Path) -> rusqlite::Result<Connection> {
    let db = Connection::open(root.join("saved-lyrics.sqlite3"))?;
    db.busy_timeout(std::time::Duration::from_secs(2))?;
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS lyrics (key TEXT PRIMARY KEY, body TEXT NOT NULL);",
    )?;
    Ok(db)
}

pub(super) fn read(root: &Path, key: &str) -> Option<Value> {
    let db = open(root).ok()?;
    let body: String = db
        .query_row(
            "SELECT body FROM lyrics WHERE key=?1 AND length(CAST(body AS BLOB))<=?2",
            params![key, super::super::read_cache::MAX_VALUE_BYTES as i64],
            |row| row.get(0),
        )
        .optional()
        .ok()??;
    let mut value: Value = serde_json::from_str(&body).ok()?;
    if !super::has_lyrics(&value) {
        return None;
    }
    // Saved documents predate individual derived exports. Reuse their repaired
    // native lines instead of treating a missing export as missing lyrics.
    // Do not persist here: shared() owns the cache/account publication fence.
    if !value.get("lyriconLines").is_some_and(Value::is_array) {
        if let Some(lines) = value.get("parsedLines").and_then(|lines| {
            serde_json::from_value::<Vec<baka_plugin_host::lyric_native::Line>>(lines.clone()).ok()
        }) {
            value["lyriconLines"] =
                serde_json::json!(baka_plugin_host::lyric_native::lyricon::serialize(&lines));
        }
    }
    Some(value)
}

pub(super) fn write(root: &Path, key: &str, value: &Value) -> Option<()> {
    if !super::has_lyrics(value) {
        return None;
    }
    let body = serde_json::to_string(value).ok()?;
    if body.len() > super::super::read_cache::MAX_VALUE_BYTES {
        return None;
    }
    std::fs::create_dir_all(root).ok()?;
    open(root).ok()?.execute(
        "INSERT INTO lyrics(key,body) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET body=excluded.body WHERE body<>excluded.body",
        params![key, body],
    ).ok()?;
    Some(())
}

pub(super) fn clear(root: &Path) -> Option<()> {
    if !root.exists() {
        return Some(());
    }
    open(root).ok()?.execute("DELETE FROM lyrics", []).ok()?;
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn reopen_preserves_large_bodies_and_distinct_selected_sources() {
        let root = tempfile::tempdir().unwrap();
        let lyric = json!({"rawLrc":"a".repeat(1024 * 1024)});
        assert_eq!(write(root.path(), "selected-source", &lyric), Some(()));
        assert_eq!(read(root.path(), "selected-source"), Some(lyric.clone()));
        assert_eq!(read(root.path(), "original-source"), None);
        assert_eq!(
            write(root.path(), "selected-source", &json!({"rawLrc":""})),
            None
        );
        assert_eq!(read(root.path(), "selected-source"), Some(lyric));
        let replacement = json!({"rawLrc":"[00:01]refreshed", "translation":"translated"});
        write(root.path(), "selected-source", &replacement).unwrap();
        assert_eq!(read(root.path(), "selected-source"), Some(replacement));
    }

    #[test]
    fn legacy_saved_lyrics_gain_lyricon_export_without_reparsing_or_mutating_disk() {
        let root = tempfile::tempdir().unwrap();
        let lines = baka_plugin_host::lyric_native::parse(
            "[1000,2000]hello(1000,1000) world(2000,1000)",
            Some("[00:01]translated"),
            Some("[00:01]romanized"),
            None,
        )
        .unwrap();
        let legacy = json!({
            "rawLrc":"retained opaque encrypted source",
            "parsedLines":lines,
            "downloadLrc":"saved download",
            "systemLrc":"saved system",
            "extension":{"id":42}
        });
        write(root.path(), "legacy", &legacy).unwrap();
        let mut restored = read(root.path(), "legacy").unwrap();
        let exported = restored.as_object_mut().unwrap().remove("lyriconLines");
        assert_eq!(
            exported,
            Some(
                serde_json::to_value(baka_plugin_host::lyric_native::lyricon::serialize(&lines))
                    .unwrap()
            )
        );
        assert_eq!(restored, legacy);
        // Hydration is read-only: the caller's existing publication fence owns
        // persistence, so a superseded read cannot overwrite a refreshed body.
        let body: String = open(root.path())
            .unwrap()
            .query_row("SELECT body FROM lyrics WHERE key='legacy'", [], |row| {
                row.get(0)
            })
            .unwrap();
        assert_eq!(serde_json::from_str::<Value>(&body).unwrap(), legacy);
    }

    #[test]
    fn existing_exports_and_unreadable_legacy_models_preserve_saved_documents() {
        let root = tempfile::tempdir().unwrap();
        for (key, value) in [
            (
                "current",
                json!({"rawLrc":"saved", "parsedLines":[{"lrc":"saved"}], "lyriconLines":[{"text":"already exported"}]}),
            ),
            (
                "empty",
                json!({"rawLrc":"saved", "parsedLines":[{"lrc":"saved"}], "lyriconLines":[]}),
            ),
            (
                "malformed",
                json!({"rawLrc":"saved", "parsedLines":[{"time":"unreadable"}]}),
            ),
            ("raw-only", json!({"rawLrc":"saved"})),
        ] {
            write(root.path(), key, &value).unwrap();
            assert_eq!(read(root.path(), key), Some(value));
        }
        for old_export in [Value::Null, json!("obsolete")] {
            let value = json!({"rawLrc":"saved", "parsedLines":[{"time":1,"endTime":2,"lrc":"saved"}], "lyriconLines":old_export});
            write(root.path(), "wrong-type", &value).unwrap();
            let upgraded = read(root.path(), "wrong-type").unwrap();
            assert_eq!(upgraded["lyriconLines"][0]["text"], "saved");
            assert_eq!(upgraded["parsedLines"], value["parsedLines"]);
        }
    }
}
