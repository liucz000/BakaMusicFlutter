# Backup export regression

- Both Settings local export and WebDAV backup fail with a null assertion after the V2 plugin cutover.
- Root cause: Settings looks up plugin versions using the removed installed-record `platform` field. V2 installations use `id`.
- Use canonical installation identity and retained manifest metadata, including disabled plugins. Keep the existing URL-only backup format and omit installations without a source URL.
- Verify the actual Settings actions, exported song/favorite identity and plugin versions, local file output, and native WebDAV upload to a loopback fixture.
- Preserve existing cloud workspace admission. Do not change plugin restore semantics or unrelated in-progress documentation.
- External Claude calls are disabled by the machine-wide user override. Perform local review and relevant tests.
