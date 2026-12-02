# Requirements

Repair the Android playback menu action that opens the system equalizer.

- Use the supplied reference APK only as a behavioral reference for Android audio-effect integration.
- Register the active audio session with `OPEN_AUDIO_EFFECT_CONTROL_SESSION` when the player receives a valid session ID.
- Launch the display control panel with the active session ID using the same minimal Intent contract as the reference app.
- Preserve the existing Flutter API and report failure only when the session or platform handler is unavailable.
- Add regression coverage for the Intent extras/session lifecycle where the existing Android test setup permits it.
- Keep the source APK and extracted artifacts in ignored local diagnostics; do not add them to product documentation or source assets.
