ALTER TABLE track_metadata ADD COLUMN search_text TEXT NOT NULL DEFAULT '';
UPDATE track_metadata SET search_text = lower(payload);
CREATE INDEX track_metadata_search ON track_metadata(search_text);
