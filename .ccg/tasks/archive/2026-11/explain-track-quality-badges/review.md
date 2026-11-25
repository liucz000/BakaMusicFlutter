Read-only source investigation; no application behavior changed.
- Shared MusicTrackTile renders one outlined badge before MV and artist/album.
- Online: union of qualities/source keys; HR > SQ > HQ; missing keys hide badge.
- Local: native metadata quality is copied to localQuality; only HR/SQ/HQ shown.
- Native HR requires lossless, sample rate >48000 and bit depth >16.
- Other lossless is SQ; supported lossy >=320 kbps is HQ.
Validation: Flutter per-track badge test passed (1 test).
Review: source references checked; no code edits or specification changes needed.
