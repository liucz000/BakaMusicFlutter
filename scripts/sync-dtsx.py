"""Import or verify the pinned DTS UHD Rust sources without local modifications.

python scripts/sync-dtsx.py --upstream ../baka-dtsx/.local/publication
python scripts/sync-dtsx.py --check
Crate manifests are application-owned; source files remain byte-identical upstream.
"""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'rust/crates'
STAMP = DEST / 'baka-dtsx-core/UPSTREAM.json'
CRATES = ('core', 'container', 'stream')

def target(name):
    path = (DEST / name).resolve()
    if not path.is_relative_to(DEST.resolve()):
        raise ValueError('Invalid DTS import path')
    return path

def verify(stamp):
    actual = {p.relative_to(DEST).as_posix() for name in CRATES
              for folder in ('src', 'tests')
              for p in (DEST / ('baka-dtsx-' + name) / folder).rglob('*') if p.is_file()}
    if actual != set(stamp['files']):
        raise ValueError('DTS imported file set changed')
    for name, expected in stamp['files'].items():
        if hashlib.sha256(target(name).read_bytes()).hexdigest() != expected:
            raise ValueError(f'DTS import differs from pinned upstream: {name}')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--upstream', type=Path)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    previous = json.loads(STAMP.read_text()) if STAMP.exists() else None
    if previous:
        verify(previous)
    if args.check:
        if not previous:
            raise ValueError('No pinned DTS import')
        print('DTS sources verified: ' + previous['commit'])
        return
    if not args.upstream:
        parser.error('--upstream required')
    def git(*args):
        return subprocess.check_output(['git', '-C', str(args_upstream), *args])
    args_upstream = args.upstream.resolve()
    if git('status', '--porcelain', '--', 'crates'):
        raise ValueError('Commit upstream changes before importing')
    sources = {}
    for name in git('ls-tree', '-r', '--name-only', 'HEAD', 'crates').decode().splitlines():
        relative = name.removeprefix('crates/')
        if any(relative.startswith(f'baka-dtsx-{crate}/{folder}/')
               for crate in CRATES for folder in ('src', 'tests')):
            sources[relative] = git('show', 'HEAD:' + name)
    if not sources:
        raise ValueError('No DTS sources')
    for name in sources:
        if target(name).exists() and name not in (previous or {}).get('files', {}):
            raise ValueError('Unrecorded import destination: ' + name)
    for name in (previous or {}).get('files', {}):
        if name not in sources:
            target(name).unlink()
    for name, data in sources.items():
        target(name).parent.mkdir(parents=True, exist_ok=True)
        target(name).write_bytes(data)
    stamp = dict(repository='https://github.com/Zencok/baka-dtsx',
                 commit=git('rev-parse', 'HEAD').decode().strip(), patches=[],
                 files={n: hashlib.sha256(v).hexdigest() for n, v in sorted(sources.items())})
    STAMP.write_text(json.dumps(stamp, indent=2)+'\n', encoding='utf-8')
    verify(stamp)
    print(f'Imported {len(sources)} DTS source files')

if __name__ == '__main__':
    main()
