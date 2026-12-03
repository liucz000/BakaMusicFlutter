# Catalog toolbar refinement

User requests one-tap layout switching, consistent song/category controls with sorting last, search below controls, removal of catalog play-all and matching count copy/style.

Lead owns local_catalog_controls.dart, local_track_list.dart, local_browse_page.dart and local_music_view_test.dart. Song test worker owns local_catalog_songs_test.dart and local_track_list_test.dart. Category test worker owns local_catalog_categories_test.dart. Workers must not spawn or invoke Claude, and must preserve others' edits.

Keep per-category saved layouts and native sorting/row queue behavior. Use one shared toolbar for count/search/layout/sort; display song count as “N 首歌曲”. Toggle layout directly between its two valid values. Move song editor below its own toolbar and retain pinned-search compatibility for standalone consumers. Remove only the ordinary catalog play-all control; shared collection detail playback is unchanged.

Run scoped Dart analysis, interaction regressions and shared Music view tests. Review locally, archive and commit the coherent change without pushing. External Claude is explicitly disabled.

Additional user request: remove the music root's forced compact header and use
the same adaptive WorkspacePageScaffold header as other home tabs. Keep the
secondary page's back toolbar. Review agent owns local_music_header_test.dart.
