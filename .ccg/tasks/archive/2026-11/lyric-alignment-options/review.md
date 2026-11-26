# Findings and options

Read-only product/bug analysis; no application code changed.

Confirmed in lib/player/lyric_display_settings.dart: empty selection is allowed, but the callback discards it. LyricDisplayOptions.copyWith uses alignment ?? this.alignment, preventing an explicit null reset.
Confirmed in lib/player/player_page.dart: explicit display alignment overrides duet-based left/right layout. Duet metadata is retained.

Options: explicit Auto fourth option (recommended); tap selected alignment to restore Auto with helper text; long press reset (poor discoverability); separate auto/manual modes; preserve duet layout independently of ordinary alignment (different product semantics).
Recommendation: Auto / Left / Center / Right, default Auto, retain existing explicit preferences. Verify clearing, persistence after restart, unrelated settings preservation and duet layout before delivering an implementation.

Validation: source inspection only; no runtime/device tests performed because this task only requests options. External Claude calls skipped per machine-wide instruction. Fast context search returned HTTP 401; used local rg/read fallback.
