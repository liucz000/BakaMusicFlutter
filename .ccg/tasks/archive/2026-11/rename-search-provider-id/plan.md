# Plan
1. Lead: native parser, AppLink model, Android host wiring and decoder regression tests.
2. Search worker: rename SearchPage initial selector, remove display-name fallback, update selection tests. Existing search_page.dart edits must remain unstaged and untouched except task hunks.
3. Protocol worker: update current app-link docs and generated-link tests to providerId and explicit rejection of platform. Run offline suite and native checks if applicable.
4. Lead: rebuild host native library, run focused Flutter/native tests and change analysis. Locally review integration; external Claude unavailable by explicit instruction.
5. Archive task, stage only task changes, inspect staged diffs, create atomic commits, push both current branches without force.
