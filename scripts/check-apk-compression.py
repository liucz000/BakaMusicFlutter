"""Validate release APK compression coverage and CRCs (not APK signatures)."""
import collections
import pathlib
import sys
import zipfile


def check(path):
    exceptions = {
        "resources.arsc",
        "assets/dexopt/baseline.prof",
        "assets/dexopt/baseline.profm",
    }
    with zipfile.ZipFile(path) as apk:
        bad = apk.testzip()
        if bad:
            raise ValueError(f"CRC failure: {bad}")
        if apk.getinfo("resources.arsc").compress_type != zipfile.ZIP_STORED:
            raise ValueError("resources.arsc must remain STORE")
        counts = collections.Counter()
        for entry in apk.infolist():
            counts[entry.compress_type] += 1
            if entry.is_dir() or entry.filename.startswith("META-INF/"):
                continue
            expected = zipfile.ZIP_STORED if entry.filename in exceptions else zipfile.ZIP_DEFLATED
            if entry.compress_type != expected:
                raise ValueError(f"Unexpected compression method: {entry.filename}")
        print(f"PASS {path}: {path.stat().st_size / 1048576:.2f} MiB; "
              f"DEFLATE={counts[zipfile.ZIP_DEFLATED]}, STORE={counts[zipfile.ZIP_STORED]}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("Usage: python scripts/check-apk-compression.py APK [APK ...]")
    for argument in sys.argv[1:]:
        check(pathlib.Path(argument))
