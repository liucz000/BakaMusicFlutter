CREATE TABLE playlists (
 id TEXT PRIMARY KEY NOT NULL,
 title TEXT NOT NULL,
 next_position INTEGER NOT NULL DEFAULT 1 CHECK(next_position > 0)
);
CREATE TABLE playlist_entries (
 playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
 track_id TEXT NOT NULL REFERENCES tracks(id),
 position INTEGER NOT NULL CHECK(position > 0),
 PRIMARY KEY(playlist_id, track_id),
 UNIQUE(playlist_id, position)
);
