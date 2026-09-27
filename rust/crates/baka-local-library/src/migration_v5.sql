CREATE TABLE favorites (
 track_id TEXT PRIMARY KEY NOT NULL REFERENCES tracks(id)
);
