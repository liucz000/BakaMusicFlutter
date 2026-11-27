# Requirements

- Add the four-character action 迁移数据 to the existing overflow menu for current music providers.
- Explicit source and target selection; distinct current providers must declare the exact same source protocol. Only enabled destinations are selectable.
- Reuse the existing explicit identity conversion: favorites, playlists/import records, history/statistics, preferences, downloads, and native active/inactive queues. Keep installed plugin packages/settings unchanged.
- Persist the destination before any cross-store migration. Interrupted retries must keep the same destination; unrelated pending migrations must not form chains. Clear pending state only after all stores and queues complete.
- Retain existing legacy migration and recent page/batch/wallpaper styling. No external Claude calls.
