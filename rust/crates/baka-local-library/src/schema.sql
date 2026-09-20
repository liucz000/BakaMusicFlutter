CREATE TABLE sources (
 id TEXT PRIMARY KEY NOT NULL,
 generation INTEGER NOT NULL DEFAULT 0 CHECK(generation>=0),
 sequence INTEGER NOT NULL DEFAULT 0 CHECK(sequence>=0),
 committed INTEGER NOT NULL DEFAULT 0 CHECK(committed>=0),
 state TEXT NOT NULL DEFAULT 'idle' CHECK(state IN ('idle','running','paused','cancelled','failed','complete'))
);
CREATE TABLE assets (
 id TEXT PRIMARY KEY NOT NULL,
 source_id TEXT NOT NULL REFERENCES sources(id),
 locator TEXT NOT NULL,
 size INTEGER NOT NULL CHECK(size>=0),
 modified_ms INTEGER,
 available INTEGER NOT NULL CHECK(available IN (0,1)),
 seen_generation INTEGER NOT NULL CHECK(seen_generation>0),
 UNIQUE(source_id,locator)
);
CREATE INDEX assets_source_page ON assets(source_id,id);
CREATE TABLE tracks (
 id TEXT PRIMARY KEY NOT NULL,
 asset_id TEXT NOT NULL UNIQUE REFERENCES assets(id),
 metadata_revision INTEGER NOT NULL DEFAULT 0 CHECK(metadata_revision>=0),
 metadata_stale INTEGER NOT NULL DEFAULT 1 CHECK(metadata_stale IN (0,1))
);
CREATE TABLE batches (
 source_id TEXT NOT NULL REFERENCES sources(id),
 sequence INTEGER NOT NULL CHECK(sequence>=0),
 payload TEXT NOT NULL,
 PRIMARY KEY(source_id,sequence)
);
