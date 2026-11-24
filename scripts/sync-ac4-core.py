"""Import a clean baka-ac4 core revision; refuse to overwrite local changes.

python scripts/sync-ac4-core.py --upstream ../baka-ac4
python scripts/sync-ac4-core.py --check
Only codec sources/tests/examples and upstream license/notices are synchronized.
The application's Cargo manifest and integration adapters are app-owned.
"""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "rust/crates/baka-ac4-core"
STAMP = DEST / "UPSTREAM.json"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def target(name):
    path = (DEST / name).resolve()
    if not path.is_relative_to(DEST.resolve()):
        raise ValueError("Invalid core import path")
    return path


def verify(stamp):
    expected_files = set(stamp["files"])
    actual_files = {name for name in ("LICENSE", "NOTICE") if (DEST / name).is_file()}
    for directory in ("src", "tests", "examples"):
        actual_files.update(
            path.relative_to(DEST).as_posix()
            for path in (DEST / directory).rglob("*") if path.is_file()
        )
    if actual_files != expected_files:
        raise ValueError(
            f"AC-4 import file set changed: extra={sorted(actual_files - expected_files)}, "
            f"missing={sorted(expected_files - actual_files)}"
        )
    for name, expected in stamp["files"].items():
        path = target(name)
        if not path.is_file() or digest(path.read_bytes()) != expected:
            raise ValueError(f"AC-4 import differs from pinned upstream: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    previous = json.loads(STAMP.read_text()) if STAMP.exists() else None
    if previous:
        verify(previous)
    if args.check:
        if not previous:
            raise ValueError("No pinned AC-4 import")
        print(f"AC-4 core verified: {previous['commit']}")
        return
    if not args.upstream:
        parser.error("--upstream is required for import")
    upstream = args.upstream.resolve()

    def git(*arguments):
        return subprocess.check_output(["git", "-C", str(upstream), *arguments])

    if git("status", "--porcelain", "--", "crates/baka-ac4-core", "LICENSE"):
        raise ValueError("Commit upstream core changes before importing")
    revision = git("rev-parse", "HEAD").decode().strip()
    names = git("ls-tree", "-r", "--name-only", "HEAD", "crates/baka-ac4-core").decode().splitlines()
    sources = {}
    prefix = "crates/baka-ac4-core/"
    for name in names:
        relative = name.removeprefix(prefix)
        if relative.startswith(("src/", "tests/", "examples/")):
            sources[relative] = git("show", f"HEAD:{name}")
    sources["LICENSE"] = git("show", "HEAD:LICENSE")
    sources["NOTICE"] = git("show", "HEAD:crates/baka-ac4-core/NOTICE")
    # Refuse unrecorded files at import destinations as well.
    for name in sources:
        path = target(name)
        if path.exists() and (not previous or name not in previous["files"]):
            raise ValueError(f"Unrecorded file at import destination: {name}")
    for name in (previous or {}).get("files", {}):
        if name not in sources:
            target(name).unlink()
    for name, data in sources.items():
        path = target(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    stamp = {
        "repository": "https://github.com/Zencok/baka-ac4",
        "commit": revision,
        "patches": [],
        "files": {name: digest(data) for name, data in sorted(sources.items())},
    }
    STAMP.write_text(json.dumps(stamp, indent=2) + "\n", encoding="utf-8")
    verify(stamp)
    print(f"Imported {len(sources)} files from {revision}")


if __name__ == "__main__":
    main()
