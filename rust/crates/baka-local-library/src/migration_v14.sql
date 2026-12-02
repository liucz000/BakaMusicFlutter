-- Preserve the existing overview order without rebuilding playlist identities.
ALTER TABLE playlists ADD COLUMN library_position INTEGER NOT NULL DEFAULT 0;
CREATE INDEX playlists_library_order ON playlists(library_position,id);
