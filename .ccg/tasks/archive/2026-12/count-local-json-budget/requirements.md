# Scope

Avoid allocating encoded JSON buffers solely for 8 MiB byte-budget checks in the complete local browse index, displayed-scope playback snapshot and collection overview. This serves complete local browsing and display-order playback acceptance, preserving existing limits without new product scope.

Use serde_json's normal serializer against a counting writer; keep exact UTF-8/escape bytes, limit equality, error propagation, query filters, transaction boundaries and returned data. No database schema, policy, write or authorization changes. Compare frozen current index/playback implementations and actual SQLite fixtures; test byte boundaries and allocation savings separately from peak memory or device latency.

Complexity M, conservatively high risk for the database read path. Local review only; external Claude remains disabled. No public interface change requires README updates.
