CREATE TABLE IF NOT EXISTS removed_sources (
 kind TEXT NOT NULL,
 grant_ref TEXT NOT NULL,
 PRIMARY KEY(kind, grant_ref)
) WITHOUT ROWID;
