"""Native tag smoke test. Requires FFmpeg and a freshly built baka-ffi library.

All tagging happens inside TemporaryDirectory; an optional --sample is copied.
No network, devices or original music files are modified.
"""
import argparse
import base64
import ctypes
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def ffmpeg(*args):
    return subprocess.check_output(['ffmpeg', '-hide_banner', '-loglevel', 'error', *map(str, args)])


def digest(path):
    with open(path, 'rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def pcm_hash(path):
    return ffmpeg('-i', path, '-map', '0:a:0', '-c:a', 'pcm_s32le', '-f', 'hash', '-hash', 'sha256', '-').strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--library', required=True)
    parser.add_argument('--sample', type=Path)
    parser.add_argument('--large', action='store_true')
    options = parser.parse_args()
    library = ctypes.CDLL(str(Path(options.library).resolve()))
    write = library.baka_write_download_tags
    write.argtypes, write.restype = [ctypes.c_char_p], ctypes.c_void_p
    free = library.baka_string_free
    free.argtypes, free.restype = [ctypes.c_void_p], None
    error = library.baka_last_error
    error.argtypes, error.restype = [], ctypes.c_void_p

    def tag(path, cover):
        request = dict(path=str(path), title='中文标题', artist='A / B', album='Album',
                       album_artist='A', lyrics='[00:01.000]歌词\n[00:02.000]第二行',
                       cover_base64=base64.b64encode(cover).decode())
        result = write(json.dumps(request, ensure_ascii=False).encode())
        pointer = result or error()
        try:
            text = ctypes.string_at(pointer).decode() if pointer else 'missing error'
            if not result:
                raise RuntimeError(text)
            return json.loads(text)
        finally:
            if pointer:
                free(pointer)

    root = Path(__file__).resolve().parent.parent
    cover = (root / 'rust/crates/baka-ffi/tests/tag_fixtures/cover.png').read_bytes()
    with tempfile.TemporaryDirectory(prefix='baka-tag-smoke-') as directory:
        directory = Path(directory)
        cases = [('flac16', 'flac', 's16', 44100, 1), ('flac24', 'flac', 's32', 96000, 1),
                 ('flac192', 'flac', 's32', 192000, 1), ('mp3', 'libmp3lame', 's16p', 44100, 1),
                 ('m4a', 'aac', 'fltp', 44100, 1), ('ogg', 'libvorbis', 'fltp', 44100, 1),
                 ('opus', 'libopus', 's16', 48000, 1), ('wav', 'pcm_s16le', 's16', 44100, 1)]
        if options.large:
            # White noise is near incompressible; report actual encoded sizes.
            for mib in [22, 32, 40, 96, 180]:
                cases.append((f'large-{mib}', 'flac', 's32', 96000, mib*1024*1024/(96000*3)))
        for name, codec, sample_format, rate, duration in cases:
            ext = 'flac' if codec == 'flac' else name
            path = directory / f'{name}.{ext}'
            ffmpeg('-f', 'lavfi', '-i', f'anoisesrc=sample_rate={rate}:duration={duration}:seed=17',
                   '-c:a', codec, '-sample_fmt', sample_format, '-y', path)
            before = pcm_hash(path)
            result = tag(path, cover)
            assert pcm_hash(path) == before, name
            assert not list(directory.glob('.baka-tag-*')), name
            print(json.dumps(dict(case=name, **result), ensure_ascii=False))
        if options.sample:
            copied = directory / 'provided-sample.flac'
            shutil.copyfile(options.sample, copied)
            before = digest(copied)
            try:
                result = tag(copied, cover)
                print('Sample accepted:', result)
            except RuntimeError as e:
                assert digest(copied) == before
                assert not list(directory.glob('.baka-tag-*'))
                print('Sample rejected; original bytes preserved:', e)


if __name__ == '__main__':
    main()
