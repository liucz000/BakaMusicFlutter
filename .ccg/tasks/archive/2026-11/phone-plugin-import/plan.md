# Plan

1. Native worker owns `plugin_phone_import.rs`, its embedded HTML and narrow `lib.rs`/Cargo integration: temporary LAN HTTP receiver, session authentication, expiry, workspace revocation, origin/host/body/rate controls, bounded pending submission, native address discovery and tests.
2. UI worker owns plugin import sheet/page, a phone-import widget and its widget tests: two tabs, existing local-file footnote, QR/address selection, keyboard focus, lifecycle cleanup, two confirmations and status/retry.
3. Lead owns bridge/session models and integration tests: retain the original permit, fetch/prepare immutable previews, install exactly the previewed content with existing identity rules, and stop/cancel on dismissal.
4. Validate native HTTP and cancellation tests, native-backed bridge/widget tests, existing LX/V2/import/navigation regressions, localization and static checks. Independent local review is mandatory; no external Claude calls.
5. Update design/status evidence, archive task, stage only this feature, inspect and atomically commit without pushing.
