# Requirements

Investigate the reported upgrade-time startup failure `type 'Null' is not a subtype of type 'String' in type cast`, first observed after the recent plugin source display-name unification. Identify the concrete startup path and persisted/input field involved, make a narrowly scoped compatibility fix, and add regression coverage that reproduces the failure. Preserve canonical provider identities and ordinary display-name behavior.

User startup report identifies LibraryDb._migrateTypedKeys line 179: legacy SQL platform cast, before libraryOpen completes. Distinguish null owner values from schema alias differences. Preserve exact originals, no invented provider IDs or blanket resets. Native normalization remains the identity authority. Original user log stays outside the repository.
