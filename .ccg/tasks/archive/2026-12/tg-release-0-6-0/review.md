# Announcement fact review

Release boundary: b96e097 changes 0.5.8+5008 directly to 0.6.0+6000.
No 0.5.9 release commit/tag exists in the inspected history. Use eeb8692..b96e097.

Confirmed announcement topics:
- Audio effects and playback modes: 64212dc; Android speed/equalizer/peak fixes:
  c4f1182, 04dac78, d6f0998. Advanced PCM effects are Android-only.
- E-AC-3/JOC system-first playback and native fallback: b51b703, 04b94be.
  Do not promise universal format/device support or headphone object rendering.
- Configurable visualizations: 02767c2, 64a16b9, db00da2. Audio-reactive
  styles require Android; iOS retains decorative wave/off.
- Glow seek bar: 545089b. Dock collapse/glass transitions:
  9cfb449, eeaf9cb, 03e3d42, 1b24067.
- Playlist sorting, batch actions and selection gestures:
  1aea1ca, 8eec02f, 05a4da3, d81ecae, 6198e95.
- Current-track/locator highlighting: 53ba996; background order: d668b97.
- Embedded lyric content/order/word timing: 2a700b9, fe13c28.
- Seek/offset lyric synchronization, including iOS scenarios: cd7b43d.
  The older iOS bottom-safe-area fix c8568ba predates 0.5.8 and is excluded.
- Larger local embedded artwork: 6fc06e0; swipe-next: c48292c;
  quality-list refresh: 927bb3d, aac6ab8; input identity: 90971c7.
- Plugin compatibility: ee9a598. Keep public wording generic; omit private
  service/provider identifiers, protocol internals and live-test details.
- Performance: c714fa9 through 2aca52b reduce repeated selection/list work,
  title measurement, playback subscriptions, lyric scans and animation allocation.
  No quantified frame-rate, power or memory reduction claim is warranted.

Validation: inspected release history, relevant diffs, committed requirements,
current platform scope and available review records. No application code changed;
runtime tests are not applicable to this chat-only announcement. Local editorial
review found no blocking claim. No external Claude analysis/review was invoked.
