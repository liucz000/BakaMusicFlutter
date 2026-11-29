# Official Flutter issue submission

Published: https://github.com/flutter/flutter/issues/197561

Title: [Android][HCPP] Use API 36 per-buffer release callbacks in the Vulkan swapchain

## Scope and repository conventions

- Followed Flutter's current `.github/ISSUE_TEMPLATE/03_feature_request.yml`
  fields: Use case and Proposal. Also read the bug-report template and official
  filing guide. This is an engine API migration request with supporting callback
  observations; it does not claim a demonstrated crash or performance regression.
- Searched existing Flutter issues/PRs for setBufferWithRelease: no matches,
  with incomplete_results false. Referenced related issue 194852 and merged
  frame-ordering PR 194591 without calling either an API migration fix.
- Used plain English and concrete observations. Preserved the distinction
  between stable device tests, the local branch containing additional ordering
  changes, and source-only inspection of the pinned current master.

## Evidence and privacy review

- Re-read archived controlled on/off, native probe and patched-engine smoke
  records; checked the actual native source, results and selected log messages.
- Read system properties directly from the connected device: Xiaomi 2512BPNDAC,
  HyperOS OS4.0.7.0.XPACNXM, Android 17/API 37, build CP2A.260605.016, security
  patch 2026-10-01, SM8850 and arm64-v8a.
- Checked the official SDK version output: Flutter stable 3.50.1 and Dart 3.14.0.
  Verified master revision and pinned source references through GitHub.
- Included no credentials, serial numbers, personal paths, complete device logs
  or private attachments. The native code is explicitly an excerpt, not a full
  Flutter reproducer. No claim of API 36 device testing or prolonged leak freedom.
- Local document and factual review completed. External Claude review remains
  disabled by the user's machine-wide instruction and was not invoked.

## Validation

- JSON parsing, required feature-request headings, balanced code fences and
  draft privacy checks passed.
- Submitted the exact UTF-8 body with gh issue create --repo flutter/flutter
  --body-file, following the user's explicit instruction to publish.
- Read issue 197561 back through gh; title and body match the reviewed draft,
  and state is OPEN. No application code or device state changed in this task.
- No new implementation convention needed a spec update. Only this completed
  issue record is staged for its archive commit; prior implementation work stays
  outside the commit. Application tests are not applicable to this document task.
