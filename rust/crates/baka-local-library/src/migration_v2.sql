ALTER TABLE sources ADD COLUMN label TEXT NOT NULL DEFAULT '';
ALTER TABLE sources ADD COLUMN kind TEXT NOT NULL DEFAULT 'manualBatch'
 CHECK(kind IN ('manualBatch','directory','documentTree','mediaStore','securityScopedBookmark','managedFiles'));
ALTER TABLE sources ADD COLUMN grant_ref TEXT;
ALTER TABLE sources ADD COLUMN availability TEXT NOT NULL DEFAULT 'available'
 CHECK(availability IN ('available','permissionRequired','offline'));
CREATE UNIQUE INDEX source_grant_identity ON sources(kind,grant_ref) WHERE grant_ref IS NOT NULL;
