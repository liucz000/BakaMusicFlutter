# Local review

Critical: none.
Warning: none in this change.
Info: Native source requests identify as BakaMusic/Flutter. The original URL, query and credentials are not altered or logged. Existing status errors, redirect validation, cancellation, permits, UTF-8 and byte ceilings remain intact. The local HTTP fixture returns 403 unless the client identification reaches the socket; the same test checks bounded declared and chunked responses.

External Claude review was skipped under the machine-wide user override. Unrelated pre-existing edits in collection_page.dart, lib.rs and workspace_collection_pages_test.dart are excluded from this task and its commit.

Validation: cargo test -p baka-ffi plugin_source_request::tests passed all four permanent tests. Removing the User-Agent made the capacity regression fail with plugin_source_http_403. A temporary native test exercised the same production command against the reported URL and received the 20,006-byte script; all five tests passed together. The temporary test and URL were removed afterward. rustfmt --check and git diff --check passed. No device or packaged-client verification is claimed. No non-obvious new project convention needs adding to shared specs.
