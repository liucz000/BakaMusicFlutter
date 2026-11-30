# Local review

- Cause: leading circular control had only its 4dp wrapper; trailing actions also reserved an 8dp end spacer.
- Fix: reserve 64dp for the leading slot and add 8dp directional start padding, preserving the 48dp circular control and matching 12dp visible edge insets.
- Scope: shared CollectionView toolbar only. Pre-existing collection request/cache edits and all unrelated working-tree changes are excluded from the index.
- Geometry regression covers narrow/wide portrait, landscape left/right cutouts, back/close, RTL, expanded/collapsed toolbar.
- Validation: 25 collection inset/header/orientation widget tests passed. Targeted Dart analysis exited successfully with no errors/warnings (three info diagnostics: Material imports and an existing brace-style notice).
- No critical or warning findings. External Claude review was skipped under the machine-wide user override.
- No new spec conventions or public documentation changes are needed for this spacing correction.
- ARM64 release APK built successfully; ZIP native entries contain only arm64-v8a. Installed with adb install -r, retaining app data.
- Device: Android 17, model 22041216C, 1080px screen width at 440dpi. Reopened the same playlist; expanded and collapsed toolbar icon centers are mirrored at x=99/981px, yielding equal 33px (12dp) visible circle edge insets. Screenshots and UI hierarchy captures remain in ignored artifacts/logs/fix-collection-toolbar-insets/.
