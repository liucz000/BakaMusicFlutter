CREATE TABLE album_memberships (
    asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE,
    source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
    candidate_key TEXT NOT NULL COLLATE BINARY
);
CREATE INDEX album_memberships_group ON album_memberships(source_id,candidate_key,asset_id);
