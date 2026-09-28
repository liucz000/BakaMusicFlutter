CREATE TABLE artist_memberships (
    source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
    name TEXT NOT NULL COLLATE BINARY,
    asset_id TEXT NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
    PRIMARY KEY(source_id, name, asset_id)
) WITHOUT ROWID;
CREATE INDEX artist_memberships_asset ON artist_memberships(asset_id);
INSERT INTO artist_memberships(source_id,name,asset_id)
SELECT DISTINCT a.source_id,j.value,a.id
FROM assets a JOIN track_metadata m ON m.asset_id=a.id,
     json_each(m.payload,'$.artists') j
WHERE j.type='text' AND length(trim(j.value))>0;
