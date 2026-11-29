# Requirements

- Move the previously inventoried HCPP experiment residuals into clearly named
  temporary folders so the user can delete them manually.
- Use same-volume moves for C:, D: and Ubuntu; validate absolute source and
  destination paths, preserve contents, and record the original locations.
- Keep the verified ZIP archive, official APK, shared Flutter SDK and unrelated
  WSL files in place. Do not delete files during this task.
- Verify the moves and archive integrity, then archive the task record and make
  a local atomic commit. External Claude remains disabled.
