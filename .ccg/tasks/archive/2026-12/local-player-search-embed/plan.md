# Plan
1. Rust worker owns new native local media tag update command and native tests; reuse existing tag machinery, preserve unrelated metadata, validate original source, support authorized document descriptors.
2. Android worker owns original-source writable descriptor access and Dart platform adapter extension with tests. Never copy music into app storage.
3. Lead owns search/menu integration and dedicated Dart embedding service, tests and integration review.
4. Run native and Flutter targeted checks, review diff locally (external Claude disabled), archive task and atomic commit only task changes.
