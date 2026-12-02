# Requirements
Remove rainbow from visualization. Retain optional blur controlled by an explicit enable switch and a strength slider. Legacy records keep style/height/opacity/blur and infer blur enablement from a positive legacy strength; ignore rainbow. Use restrained artwork-derived near-white colors, differentiated per-style intensity, gentle white artwork spectrum and same-hue peak markers. Keep style, height, opacity and optional blur in both shared entries. Slider drag drafts stay local to their row; persist/publish only once on release. Do not change numerical motion/capture.

# Plan
Lead owns production code, localization/doc updates and final review. Test worker owns visualization settings/painter/preferences tests only. Run focused visualization and shared player regressions, inspect palette fixtures, review diff, archive and commit. Claude prohibited.

# Value decision
Clear: users select motion, color belongs to current artwork. Immediate: automatic matching on artwork changes. Perceptible: low-chroma light marks remain behind controls. Discoverable: three controls together, no palette editor.
