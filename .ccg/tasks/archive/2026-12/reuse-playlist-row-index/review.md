# Local review

- SliverReorderableList already supplies the exact visible draft position. Forward it to the sort actions instead of scanning the full draft with indexOf for every built row. The normal list also supplies its existing index.
- Reordering and move-to-top continue using the controller; all keys, layout and actions unchanged. No new cache or retained memory.
- 20 existing tests passed across real online playlist actions and shared management, including sorting cancel/persist, range selection, back handling and sizing. Analyzer passed with no errors/warnings (`--no-fatal-infos`), existing material import deprecation info only. git diff --check passed.
- External review not required for this small low-risk change and Claude disabled. No user documentation or new spec rule needed.
