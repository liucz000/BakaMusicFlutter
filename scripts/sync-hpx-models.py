"""Import committed HPX assets, or verify the exact bundled bytes (--check)."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'rust/crates/baka-ffi/src/hpx/assets'
STAMP = DEST.parent / 'MODELS.json'
PREFIX = 'models/hpx/v1/'


def verify(stamp):
    actual = {p.name for p in DEST.iterdir() if p.is_file()}
    if actual != set(stamp['files']):
        raise ValueError('Bundled model file set differs')
    for name, digest in stamp['files'].items():
        if Path(name).name != name or name in ('.', '..'):
            raise ValueError('Invalid model path')
        if hashlib.sha256((DEST / name).read_bytes()).hexdigest() != digest:
            raise ValueError('Bundled model differs: ' + name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--upstream', type=Path)
    parser.add_argument('--revision')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    if args.check:
        stamp = json.loads(STAMP.read_text(encoding='utf-8'))
        verify(stamp)
        print(f"Verified {len(stamp['files'])} bundled model files")
        return
    if not args.upstream or not args.revision:
        parser.error('--upstream and --revision are required for import')
    def git(*items):
        return subprocess.check_output(['git', '-C', str(args.upstream), *items])
    revision = git('rev-parse', '--verify', args.revision + '^{commit}').decode().strip()
    names = git('ls-tree', '-r', '--name-only', revision, PREFIX).decode().splitlines()
    files = {}
    for source in names:
        name = source.removeprefix(PREFIX)
        if Path(name).name != name:
            raise ValueError('Unexpected nested model asset')
        if Path(name).suffix not in ('.hpx', '.selection', '.profile', '.json'):
            raise ValueError('Unexpected model asset type')
        files[name] = git('show', revision + ':' + source)
    if len(files) != 40:
        raise ValueError('Expected 40 complete version-one assets')
    if DEST.exists() and {p.name for p in DEST.iterdir()} - set(files):
        raise ValueError('Unexpected files in asset directory; review before import')
    DEST.mkdir(parents=True, exist_ok=True)
    for name, data in files.items():
        (DEST / name).write_bytes(data)
    stamp = {'repository': 'Zencok/baka-dtsx', 'commit': revision,
             'path': PREFIX, 'files': {name: hashlib.sha256(data).hexdigest()
                                     for name, data in sorted(files.items())}}
    STAMP.write_text(json.dumps(stamp, indent=2) + '\n', encoding='utf-8')
    verify(stamp)
    print(f'Imported {len(files)} committed model files')


if __name__ == '__main__':
    main()
