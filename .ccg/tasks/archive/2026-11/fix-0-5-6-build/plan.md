# Plan

1. SDK owner: update shared CI Flutter version/revision/cache keys, pubspec SDK minimums, README and SDK alignment tests to Flutter 3.50.1 / Dart 3.14.0. Preserve application version and locked dependency versions.
2. Main owner: correct iOS host assertions against the existing 57-symbol generated ABI and V2 background download fencing/restore/inbox contracts; preserve production behavior.
3. Run all iOS/mobile Python contracts, locked pub get, Flutter analysis and affected Flutter tests. Review complete diff locally; external Claude disabled.
4. Update iOS status and task evidence, archive and commit coherently; push and dispatch the complete release workflow on the new source SHA. Follow build results and address reproducible failures.
