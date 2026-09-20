CREATE TABLE track_metadata (
 asset_id TEXT PRIMARY KEY NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
 payload TEXT NOT NULL CHECK(json_valid(payload))
);
