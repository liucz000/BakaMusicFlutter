# Review

## Findings
- Search admission supports percent-decoding and form-style plus-to-space decoding. It rejects raw whitespace before URL parsing, and splits query fields on ampersands before decoding. The reported raw keyword creates a bare query fragment and is rejected; raw Apple Music contains a forbidden space.
- The authoring helper already uses URLSearchParams; its tests cover Unicode, ampersands, literal plus, fragments and nested signed URLs. The developer guide already recommends stable package IDs and automatic encoding.
- Search platform accepts exact installed package ID first, otherwise a unique exact display name among eligible providers. It does not silently choose another provider when unavailable or ambiguous. Display-name routing remains rename-sensitive; the parameter name is inconsistent with providerId on share links and entity references.
- All native decode exceptions receive the same search-specific invalid-link message, including non-search targets. This hides actionable syntax errors and can misclassify unexpected runtime failures.

## Recommendations (not implemented)
- Make providerId the canonical search selector, matching existing public entity/share vocabulary. Do not use bare id, which already means entity identity. Retain platform for compatibility with explicit conflict handling; new helpers/docs should produce providerId with exact package IDs.
- Generate encoded parameter values using URLSearchParams or Uri.queryParameters; never attempt to repair raw ampersands heuristically or encode the whole assembled URL.
- Return structured validation errors with localized user guidance. Keep strict rejection of ambiguous fields and malformed encodings.
- Consider a copyable ready-made search link in the plugin UI to avoid asking users to discover IDs or encode URLs manually.

## Validation
- cargo test -p baka-ffi app_link::tests --lib: 7 passed; existing unused-function warning.
- node --test tests/app-links.test.cjs in protocol repository: 2 passed.
- Executed existing helper against both reported parameter sets; generated percent-encoded ampersand and form-encoded Apple Music space correctly.
- No Android device launch verification performed. Native rules establish parser rejection of the two literal inputs; delivery behavior can depend on sender URI normalization.
- Local review only; external Claude calls intentionally disabled by user instruction.

## Scope
Application and protocol sources unchanged. Existing unrelated working-tree modifications excluded. No new specification rule needed for this investigation.
