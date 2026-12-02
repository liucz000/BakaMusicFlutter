# Plan

1. Read-only reference APK analysis and independent existing audio capability inventory (parallel agents). External Claude calls prohibited by machine-wide instruction.
2. Native worker owns new Rust audio_effects module/store/DSP/preset codec plus __audioEffects dispatch, Android JNI/forwarding PCM sink/tests and all three AudioPlayer sink integrations. Preserve existing HPX chain and float/system-speed policy. No UI edits.
3. UI worker owns lib/features/audio_effects/**, lib/services/audio_effects_settings.dart and corresponding new tests. Shared sheet/editor/preset picker, original icon; service uses agreed JSON native command and serialized durable mutations. No player/service/bootstrap/catalog changes.
4. Root owns playback toolbar/song-menu integration, atomic Rust queue play-mode command + Dart method/tests, main initialization, translation catalog, iOS status, public data/license integration and whole-journey tests. Resolve interfaces with workers before edits.
5. Run meaningful native DSP/store/parser tests, real-DLL bridge tests, Android sink/unit suite, Flutter integration/widget/adaptive/navigation regressions and scoped analysis. Inspect light/dark portrait/landscape renders where feasible. Native host validation is not device listening evidence.
6. Local review including unsupported-format behavior, persistence failure, clipping/finite output, retained settings, route/back flow, translated labels. Fix findings; relevant verify skills apply. Atomic commits per coherent layer; accurate task/iOS status and final task archive. No push.

## Native JSON contract
__audioEffects([request]); requests open(directory), get, set(preferences), presets, import(name,text), export(format=autoeq|json), response. Results contain preferences plus restoreError where relevant, presets list for presets/import; export returns text; response returns points [[hz,db],...].
preferences: equalizerEnabled(bool), preampDb/postampDb(number -24..24), bands(1..16 [{type:peaking|lowShelf|highShelf|lowPass|highPass,frequencyHz:20..20000,gainDb:-24..24,q:.1..20,enabled:bool}]), presetName(string), hallEnabled(bool), roomSize(.1.. .95), wetMix(0..1), reverbEnabled(bool), compressorEnabled(bool), loudnessEnabled(bool), targetLufs(-14|-16|-18).
preset descriptor: id/name/category(builtin|autoeq|imported)/preampDb/postampDb/bands; import persists validated descriptor before publication and selects its band configuration; presets catalog retains imported files. No display of internal provider/package data.
