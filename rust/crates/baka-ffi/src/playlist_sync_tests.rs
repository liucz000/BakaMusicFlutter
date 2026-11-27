use super::*;
use crate::{BakaEngine, baka_engine_free, baka_engine_new, baka_plugin_catalog, baka_string_free};
use rusqlite::{Connection, TransactionBehavior, params};
use std::{
    ffi::CString,
    time::{Duration, Instant},
};

struct Engine(*mut BakaEngine);
impl Engine {
    fn new() -> Self {
        let script = "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}";
        let source = CString::new(json!({"test.fixture":script}).to_string()).unwrap();
        let engine = Self(unsafe { baka_engine_new(source.as_ptr()) });
        assert!(!engine.0.is_null());
        let catalog = unsafe { baka_plugin_catalog(engine.0) };
        assert!(!catalog.is_null());
        unsafe { baka_string_free(catalog) };
        engine
    }
    fn native(&self) -> &BakaEngine {
        unsafe { &*self.0 }
    }
    fn command(&self, value: Value) -> Value {
        self.native()
            .plugin_network
            .workspace
            .command_observe(json!({"version":1,"command":value}), |guard| {
                self.native().apply_plugin_policy(guard)
            })
            .unwrap()
    }
    fn transition(&self, value: Value) {
        let revision = self.command(json!({"op":"snapshot"}))["revision"].clone();
        self.command(json!({"op":"commit","revision":revision,"transition":value}));
    }
    fn online(&self) {
        self.command(json!({"op":"restore","preferences":null}));
        self.transition(json!({"type":"unlock","confirmed":true}));
        self.switch("online");
    }
    fn switch(&self, mode: &str) {
        self.transition(json!({"type":"switch","mode":mode}));
    }
    fn permits(&self) -> Value {
        json!({"version":1,
        "permit":self.command(json!({"op":"permit","capability":"cloudLibrary"})),
        "pluginPermit":self.command(json!({"op":"permit","capability":"plugin"}))})
    }
    fn begin(&self) -> String {
        invoke(self.0, "__playlistSyncBegin", json!([self.permits()])).unwrap()["session"]
            .as_str()
            .unwrap()
            .into()
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { baka_engine_free(self.0) }
    }
}
fn invoke(engine: *mut BakaEngine, entry: &str, args: Value) -> Result<Value, String> {
    let provider_id = CString::new("").unwrap();
    let entry = CString::new(entry).unwrap();
    let args = CString::new(args.to_string()).unwrap();
    let output =
        unsafe { crate::call_impl(engine, provider_id.as_ptr(), entry.as_ptr(), args.as_ptr()) }?;
    let text = unsafe { CString::from_raw(output) };
    serde_json::from_str(text.to_str().unwrap()).map_err(|e| e.to_string())
}
fn source() -> Value {
    json!({"providerId":"test.fixture","input":"https://fixture/list"})
}
struct Database {
    _dir: tempfile::TempDir,
    path: String,
}
impl Database {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let path = dir
            .path()
            .join("application.db")
            .to_str()
            .unwrap()
            .to_owned();
        let db = Connection::open(&path).unwrap();
        db.execute_batch("PRAGMA user_version=7; CREATE TABLE playlists(id TEXT PRIMARY KEY, metadata_json TEXT); CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,playlist_id TEXT,provider_id TEXT,track_key TEXT,track_json TEXT,position INTEGER,manual INTEGER,source_keys TEXT,UNIQUE(playlist_id,provider_id,track_key));").unwrap();
        db.execute(
            "INSERT INTO playlists VALUES ('playlist',?1)",
            [json!({"importSources":[source()]}).to_string()],
        )
        .unwrap();
        db.execute("INSERT INTO playlist_tracks(playlist_id,provider_id,track_key,track_json,position,manual,source_keys) VALUES ('playlist','test.fixture','[\"music\",1]',?1,0,0,?2)",params!["{\"providerId\":\"test.fixture\",\"kind\":\"music\",\"id\":1,\"title\":\"Original\"}",json!([json!(["test.fixture","https://fixture/list"]).to_string()]).to_string()]).unwrap();
        db.execute("INSERT INTO playlist_tracks(playlist_id,provider_id,track_key,track_json,position,manual,source_keys) VALUES ('playlist','test.fixture','[\"music\",\"manual\"]',?1,1,1,'[]')",["{\"providerId\":\"test.fixture\",\"kind\":\"music\",\"id\":\"manual\",\"title\":\"Pinned\"}"]).unwrap();
        Self { _dir: dir, path }
    }
    fn input(&self, session: &str) -> Value {
        json!({"version":1,"session":session,"database":self.path,"playlist":"playlist","sources":[source()],"snapshots":[{"source":source(),"musicList":[{"providerId":"test.fixture","kind":"music","id":2,"title":"Updated"}]}]})
    }
    fn rows(&self) -> Vec<(i64, String, String, i64)> {
        let db = Connection::open(&self.path).unwrap();
        let mut statement=db.prepare("SELECT rowid_index,track_key,track_json,manual FROM playlist_tracks ORDER BY position,rowid_index").unwrap();
        statement
            .query_map([], |row| {
                Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?))
            })
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }
}

#[test]
fn playlist_sync_begin_rejects_wrong_missing_and_old_permits_without_initializing() {
    let engine = Engine::new();
    engine.online();
    for input in [
        json!({"version":1}),
        json!({"version":1,"permit":engine.command(json!({"op":"permit","capability":"update"})),"pluginPermit":engine.permits()["pluginPermit"]}),
    ] {
        assert!(invoke(engine.0, "__playlistSyncBegin", json!([input])).is_err());
    }
    let old = engine.permits();
    engine.switch("local");
    engine.switch("online");
    assert!(invoke(engine.0, "__playlistSyncBegin", json!([old])).is_err());
    let session = engine.begin();
    assert_eq!(
        engine.native().hosts.lock().unwrap()["test.fixture"].state()["state"],
        "pending"
    );
    assert_eq!(
        invoke(engine.0, "__playlistSyncCancel", json!([session])).unwrap(),
        true
    );
    assert_eq!(
        invoke(engine.0, "__playlistSyncCancel", json!([session])).unwrap(),
        false
    );
    let session = engine.begin();
    engine.switch("local");
    engine.switch("online");
    assert!(
        engine
            .native()
            .playlist_sync
            .lock()
            .unwrap()
            .entries
            .is_empty()
    );
    assert!(invoke(engine.0,"__playlistSyncCommit",json!([{"version":1,"session":session,"database":"unused","playlist":"playlist","sources":[],"snapshots":[]}])).unwrap_err().contains("session_expired"));
}

#[test]
fn playlist_sync_native_commit_retains_pins_rows_and_noop_bytes() {
    let engine = Engine::new();
    engine.online();
    let db = Database::new();
    let before = db.rows();
    let id = engine.begin();
    let input = db.input(&id);
    let plan = invoke(engine.0, "__playlistSyncCommit", json!([input])).unwrap();
    assert_eq!(plan["added"], 1);
    assert_eq!(plan["removed"], 1);
    let after = db.rows();
    assert_eq!(after.len(), 2);
    assert_eq!(
        after
            .iter()
            .find(|r| r.1 == json!(["music", "manual"]).to_string())
            .unwrap(),
        &before[1]
    );
    assert!(after.iter().any(|r| r.1 == json!(["music", 2]).to_string()));
    assert!(invoke(engine.0, "__playlistSyncCommit", json!([db.input(&id)])).is_err());
    let input = db.input(&engine.begin());
    let plan = invoke(engine.0, "__playlistSyncCommit", json!([input])).unwrap();
    for key in ["inserted", "updated", "deleted"] {
        assert_eq!(plan[key], json!([]));
    }
    assert_eq!(db.rows(), after);
}

#[test]
fn playlist_sync_revocation_after_sql_staging_rolls_back_entire_transaction() {
    let engine = Engine::new();
    engine.online();
    let db = Database::new();
    let before = db.rows();
    let id = engine.begin();
    let guard = engine
        .native()
        .playlist_sync
        .lock()
        .unwrap()
        .entries
        .remove(&id)
        .unwrap()
        .guard;
    let input: playlist_sync_store::Input = serde_json::from_value(db.input(&id)).unwrap();
    let result = playlist_sync_store::commit(&input, |tx| {
        assert_eq!(
            tx.query_row(
                "SELECT count(*) FROM playlist_tracks WHERE track_key='[\"music\",2]'",
                [],
                |row| row.get::<_, i64>(0)
            )
            .unwrap(),
            1
        );
        engine.switch("local");
        engine.switch("online");
        guard.publish(|| tx.commit().map_err(|e| e.to_string()))
    });
    assert_eq!(result.unwrap_err(), "workspace_request_expired");
    assert_eq!(db.rows(), before);
}

#[test]
fn playlist_sync_waiting_sqlite_writer_cannot_commit_after_mode_reentry() {
    let engine = Engine::new();
    engine.online();
    let db = Database::new();
    let before = db.rows();
    let id = engine.begin();
    let input = db.input(&id);
    let mut lock = Connection::open(&db.path).unwrap();
    let tx = lock
        .transaction_with_behavior(TransactionBehavior::Immediate)
        .unwrap();
    let address = engine.0 as usize;
    std::thread::scope(|scope| {
        let worker = scope.spawn(move || {
            invoke(
                address as *mut BakaEngine,
                "__playlistSyncCommit",
                json!([input]),
            )
        });
        let started = Instant::now();
        while engine
            .native()
            .playlist_sync
            .lock()
            .unwrap()
            .entries
            .contains_key(&id)
        {
            assert!(started.elapsed() < Duration::from_secs(2));
            std::thread::sleep(Duration::from_millis(5));
        }
        engine.switch("local");
        engine.switch("online");
        tx.rollback().unwrap();
        assert!(worker.join().unwrap().is_err());
    });
    assert_eq!(db.rows(), before);
}

#[test]
fn playlist_sync_replaced_registry_and_changed_sources_cannot_write() {
    let engine = Engine::new();
    engine.online();
    let db = Database::new();
    let before = db.rows();
    let id = engine.begin();
    let lease = engine.native().plugin_lifecycle.capture().unwrap();
    let mut hosts = engine.native().hosts.lock().unwrap();
    let old = hosts["test.fixture"].clone();
    hosts.insert("test.fixture".into(), old.deferred_for(lease));
    drop(hosts);
    assert_eq!(
        invoke(engine.0, "__playlistSyncCommit", json!([db.input(&id)])).unwrap_err(),
        "playlist_sync_plugin_context_changed"
    );
    assert_eq!(db.rows(), before);
    let id = engine.begin();
    let mut input = db.input(&id);
    input["sources"][0]["input"] = json!("changed");
    assert!(
        invoke(engine.0, "__playlistSyncCommit", json!([input]))
            .unwrap_err()
            .contains("Import sources changed")
    );
    assert_eq!(db.rows(), before);
    let id = engine.begin();
    let mut input = db.input(&id);
    let absent = db._dir.path().join("must-not-create.db");
    input["database"] = json!(absent.to_str().unwrap());
    assert!(invoke(engine.0, "__playlistSyncCommit", json!([input])).is_err());
    assert!(!absent.exists());
}

#[test]
fn playlist_sync_source_cache_scope_is_stable_only_for_one_registry_epoch() {
    let engine = Engine::new();
    engine.online();
    let begin = || invoke(engine.0, "__playlistSyncBegin", json!([engine.permits()])).unwrap();
    let a = begin();
    let b = begin();
    assert_eq!(a["context"], b["context"]);
    assert_ne!(a["session"], b["session"]);
    let lease = engine.native().plugin_lifecycle.capture().unwrap();
    let mut hosts = engine.native().hosts.lock().unwrap();
    let old = hosts["test.fixture"].clone();
    hosts.insert("test.fixture".into(), old.deferred_for(lease));
    drop(hosts);
    let c = begin();
    assert_ne!(c["context"], a["context"]);
    engine.switch("local");
    engine.switch("online");
    let d = begin();
    assert_ne!(d["context"], c["context"]);
}
