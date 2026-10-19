# Generated Vorbis fixture

`vorbis2.ogg` is original stereo synthetic audio (211 Hz left, 307 Hz right,
amplitude 0.04, 8000 Hz, 1 second). It exercises iOS ordinary Vorbis decoding,
distinct output channels and byte-exact PCM seeking without provider access.

```sh
ffmpeg -v error -f lavfi -i 'aevalsrc=0.04*sin(2*PI*211*t)|0.04*sin(2*PI*307*t):s=8000:d=1:c=stereo' -c:a libvorbis -q:a 2 -map_metadata -1 -y vorbis2.ogg
```

`vorbis12.ogg` is original synthetic audio, not a provider/user sample. Each of
12 channels contains a different sine frequency at amplitude 0.04, 8000 Hz,
7 seconds. Generated with FFmpeg 9.0.1/libvorbis, quality 2. No personal metadata.

Regenerate:

```sh
ffmpeg -v error -f lavfi -i 'aevalsrc=0.04*sin(2*PI*211*t)|0.04*sin(2*PI*307*t)|0.04*sin(2*PI*401*t)|0.04*sin(2*PI*503*t)|0.04*sin(2*PI*601*t)|0.04*sin(2*PI*701*t)|0.04*sin(2*PI*809*t)|0.04*sin(2*PI*907*t)|0.04*sin(2*PI*1009*t)|0.04*sin(2*PI*1103*t)|0.04*sin(2*PI*1201*t)|0.04*sin(2*PI*1301*t):s=8000:d=7:c=12c' -c:a libvorbis -q:a 2 -y vorbis12.ogg
```

The channel layout implied by the encoder is deliberately NOT treated as
evidence by the application: 12-channel Vorbis has no standard speaker order.
Tests separately supply explicit `pcmChannelMap` or expect unknown layout.
