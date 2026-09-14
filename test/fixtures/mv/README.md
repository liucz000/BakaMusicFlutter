# MV fixtures

- `plugin_sources.json`: generated from the actual seven plugin entrypoints using mocked HTTP (no live credentials or provider media). Regenerate with:
  `node scripts/check_mv_plugin_contracts.cjs PATH_TO_BAKA_PLUGINS/plugins test/fixtures/mv/plugin_sources.json`
- `video-fragmented.mp4`: generated 64x64 blue frame, 1 second, AVC.
- `audio-fragmented.mp4`: generated 440 Hz sine wave, 1 second, AAC.

Generation commands (FFmpeg is a host test utility, not an app dependency):

```text
ffmpeg -f lavfi -i color=c=blue:s=64x64:r=10:d=1 -c:v libx264 -pix_fmt yuv420p -an -movflags +frag_keyframe+empty_moov+default_base_moof video-fragmented.mp4
ffmpeg -f lavfi -i sine=frequency=440:duration=1 -c:a aac -vn -movflags +frag_keyframe+empty_moov+default_base_moof audio-fragmented.mp4
```

These fixtures prove contracts and local transport/muxing behavior, not provider availability, codec support on devices, or entitlement to premium tiers.
