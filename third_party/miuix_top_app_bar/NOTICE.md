# Workspace top app bar

`lib/ui/shell/workspace_top_app_bar.dart` adapts the MiuixTopAppBar widget and
state from https://github.com/ChuxinNeko/flutter_miuix, revision
`3c6f64d7f49753ce58d16ea6f9149459962fe916`,
`lib/src/theme/miuix/components/miuix_top_app_bar.dart` (Apache-2.0).

The dependency has no subtitle-spacing API. This focused adaptation keeps its
collapse animation, clipping, wallpaper blur and shared scroll behavior while
adding a minimal 2 dp title/subtitle gap in expanded and collapsed headers.
The gap preserves the original compact appearance on unaffected devices; the
scaled measurement correction handles overlap without a large global spacer.
Text measurement uses the rendering locale, direction, inherited style and
system text scaler, and updates when those inputs change. Text geometry is
available on the first frame rather than waiting for an offstage measurement.
Only accessories still need post-frame measurement. Other Miuix widgets and
scroll behavior continue to come from the pinned dependency.

When updating flutter_miuix, compare this widget with upstream; remove the
adaptation once equivalent spacing and measurement fixes are available.
