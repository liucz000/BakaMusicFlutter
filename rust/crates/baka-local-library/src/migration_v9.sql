CREATE TABLE asset_directories (
    asset_id TEXT PRIMARY KEY REFERENCES assets(id) ON DELETE CASCADE,
    source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
    directory_id TEXT NOT NULL,
    relative_directory TEXT NOT NULL
);
CREATE INDEX asset_directories_source ON asset_directories(source_id,directory_id,asset_id);
