"""Update the versioned AV3A assets and checksum manifest for the Android APK."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', required=True, type=Path,
                        help='Directory containing compatible model.bin and lsf.bin')
    args = parser.parse_args()
    assets = {}
    for name, limit in [('model.bin', 32 * 1024 * 1024), ('lsf.bin', 43976)]:
        source = args.source / name
        with source.open('rb') as file:
            data = file.read(limit + 1)
        if not data or len(data) > limit:
            raise ValueError('Invalid AV3A asset size: ' + name)
        if name == 'lsf.bin' and (len(data) != 43976 or not data.startswith(b'AV3LSF01')):
            raise ValueError('Invalid AV3A LSF codebook')
        assets[name] = data
    target = ROOT / 'android/app/src/main/assets/av3a'
    target.mkdir(parents=True, exist_ok=True)
    for name, data in assets.items():
        (target / name).write_bytes(data)
    (target / 'assets.json').write_text(json.dumps({
        name: {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
        for name, data in assets.items()
    }, indent=2) + '\n', encoding='utf-8')
    print('Updated versioned AV3A model, LSF codebook and checksum manifest')


if __name__ == '__main__':
    main()
