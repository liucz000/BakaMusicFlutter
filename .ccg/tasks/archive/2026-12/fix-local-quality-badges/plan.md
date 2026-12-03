1. Native worker owns FFI metadata.rs and baka-local-library metadata.rs/lib.rs: native LQ/MQ thresholds, legacy cached quality normalization, codec/boundary tests.
2. UI worker owns quality_abbreviation.dart, music_track_tile.dart, track_identity_menu.dart, player_page.dart and dedicated badge tests: shared local display mapping, uppercase badges, legacy handling, unknown --.
3. Lead owns player_service.dart and restore tests: hydrate localQuality from parsed metadata during silent restore, test both persistence branches and races without preparing audio.
4. Run Rust tests/build as needed for FFI Flutter tests; focused Flutter regression suites and analysis. Local independent review (Claude disabled).
5. Review scoped diff, archive task, atomic commit.
