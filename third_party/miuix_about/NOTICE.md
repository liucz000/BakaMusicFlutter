# Miuix about-page attribution

Source: local `D:/Github/Android/miuix`, commit
`63529058dc5cbbb450707547090544f33f1a66ef`.

Copyright 2025-2026, compose-miuix-ui contributors. Apache-2.0;
the accompanying LICENSE retains the upstream license text.

Adapted files:
- `example/shared/src/commonMain/kotlin/AboutPage.kt`
- `component/effect/OS3BgFrag.kt`
- `component/effect/BgEffectConfig.kt`
- `component/effect/BgEffectPainter.kt`
- `component/effect/BgEffectModifier.kt`

Flutter adaptations live in `lib/features/settings/about*.dart` and
`shaders/about_os3.frag`. They retain OS3 phone/tablet light/dark color presets,
point motion, noise, bounds, 88/74 px logo geometry, 35 px title and staged
scroll fades. Shader uniforms are flattened for Flutter; zero-alpha division
is guarded. Color spring cycles use a bounded 1.8-second settling segment.
Flutter backdrop blur replaces Compose-specific color-blend/texture APIs;
the logo title uses the semantic foreground instead of the upstream masked
texture. This is not a claim of pixel-identical GPU output across platforms.

BakaMusic content replaces the demo's source/license and background-debug
controls. Cards include user-facing headings, author/community links and
optional support. QR images are unmodified user-supplied assets. Unsupported
shader backends retain the Miuix surface; reduced-motion disables animation.
