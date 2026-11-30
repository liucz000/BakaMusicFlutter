# Local review

- Scope: relocate 17 ignored root-level logs to artifacts/logs/root-cleanup/;
  preserve filenames and file contents, with a local SHA256 manifest.
- Validation: all 17 destination hashes match the originals; no root-level
  .log files remain; archived logs are still ignored by Git.
- Existing ignore rules already cover logs and artifacts; no redundant rules added.
- Reviewed diagnostic-producing scripts: existing scripted log destinations are
  already under output/build directories; no script changes required.
- Added the diagnostic destination convention to the existing private project spec.
- Existing uncommitted application and test edits were excluded.
- No runtime changes; application tests are not applicable. File integrity,
  ignore checks and git diff --check serve as the relevant validation.
- External Claude calls skipped as explicitly required by machine-wide policy.
