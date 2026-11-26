# Requirements

Use Auto / Left / Center / Right as an explicit single choice inside the shared lyric settings card. Use labeled icon buttons in a two-column layout fitting the existing 320px panel; retain theme styling and accessible selection state. Default Auto follows existing duet-aware layout. Preserve saved manual alignment choices and unrelated settings. Persist returning to Auto across restarts. Keep renderer and Rust vocal rules unchanged. Validate narrow layouts, enlarged text, light/dark, all mode transitions and persistence.

Local analysis: existing empty-selection callback ignores reset and copyWith cannot clear null. Use a dedicated reset flag to keep copyWith typed and backward compatible. External Claude calls prohibited by machine-wide user override.

Scope clarification: redesign the full lyric panel with a themed rounded header, live two-voice typography preview, grouped four-mode alignment and auxiliary lyrics, and a matching section for existing appearance controls. Keep original shared cover/background widgets and labels. Broaden tests to both 320px and 390px widths and 2x text scaling.
