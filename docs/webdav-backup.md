# WebDAV backup

Settings contains a WebDAV section for the server directory URL, username,
password, saving the connection, backup and restore. Backup/restore also save
the entered connection. Credentials use the existing SharedPreferences storage
and are not included in playlist backup payloads. This is not encrypted credential
storage. Upload replaces the previous remote backup.

Rust implements HTTP Basic authentication, MKCOL/PUT/GET, a 60-second overall
timeout, a 128 MiB transfer limit, bounded streaming downloads and URL validation.
TLS certificates are verified. Redirects are rejected; configure the final server
directory URL. No plugin engine lock is held during transfer.

The server directory is preserved, including installations below `/dav/`.
The primary file is `BakaMusic/BakaMusicBackup.json`. Restore tries
`MusicFree/MusicFreeBackup.json` only if the primary returns HTTP 404.
Authentication, permission and server errors do not trigger legacy fallback.

The existing local backup exporter/importer supplies v3 playlist, favorite and
plugin data and v1/v2 compatibility. Restore uses the same library import and
plugin reload flow as local import. This is not a full application/device backup.
Existing backup format normalization and database import still run in Dart;
this change migrates new WebDAV transport logic to Rust, not the entire backup
pipeline. Secure credential storage and real-provider/device validation remain
future work.

Validation: `cargo test -p baka-ffi webdav --lib`,
`flutter test --no-pub test/backup_v3_test.dart`, and targeted Flutter analysis.
Rebuild the Android Rust library when packaging: the new `baka_webdav` symbol
must be present in `libbaka_ffi.so`.
