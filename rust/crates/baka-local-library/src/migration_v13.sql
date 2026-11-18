-- OS-confirmed original-file correspondence; never merge/delete stable assets.
CREATE TABLE original_assets (
 asset_id TEXT PRIMARY KEY NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
 identity TEXT NOT NULL,
 size INTEGER NOT NULL,
 modified_seconds INTEGER NOT NULL
);
CREATE INDEX original_assets_identity ON original_assets(identity,size,modified_seconds);
CREATE VIEW original_members AS
 SELECT o.* FROM original_assets o JOIN assets a ON a.id=o.asset_id
 WHERE o.size=a.size AND o.modified_seconds=a.modified_ms/1000;
CREATE VIEW visible_assets AS
 SELECT a.* FROM assets a JOIN (
   SELECT a.id,ROW_NUMBER() OVER (
     PARTITION BY COALESCE(o.identity,a.id),COALESCE(o.size,a.size),
       COALESCE(o.modified_seconds,a.modified_ms/1000)
     ORDER BY (a.available AND s.availability='available') DESC,
       (s.kind='mediaStore'),a.id
   ) AS rank
   FROM assets a JOIN sources s ON s.id=a.source_id
   LEFT JOIN original_members o ON o.asset_id=a.id
 ) ranked ON ranked.id=a.id WHERE ranked.rank=1;
CREATE VIEW favorite_assets AS
 SELECT a.id AS asset_id FROM assets a WHERE
 EXISTS(SELECT 1 FROM tracks t JOIN favorites f ON f.track_id=t.id WHERE t.asset_id=a.id)
 OR EXISTS(SELECT 1 FROM original_members own JOIN original_members peer
   ON peer.identity=own.identity AND peer.size=own.size
     AND peer.modified_seconds=own.modified_seconds
   JOIN tracks t ON t.asset_id=peer.asset_id JOIN favorites f ON f.track_id=t.id
   WHERE own.asset_id=a.id);
