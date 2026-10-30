#!/usr/bin/env python3
"""Version gates, toolchain cache identities and temporary Android CI signing."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[1]
VERSION = re.compile(
    r"(?P<name>(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)"
    r"(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?)(?:\+(?P<build>[1-9]\d*))?"
)
SIGNING = (
    "BAKA_ANDROID_KEYSTORE_BASE64", "BAKA_ANDROID_STORE_PASSWORD",
    "BAKA_ANDROID_KEY_ALIAS", "BAKA_ANDROID_KEY_PASSWORD",
)


def read_version(text):
    match = re.search(r"(?m)^version:\s*([^\s#]+)\s*(?:#.*)?$", text)
    if not match or not VERSION.fullmatch(match[1]):
        raise ValueError("pubspec.yaml needs a SemVer version with an optional positive build number")
    return match[1]


def version_gate(event, ref, current, previous=None):
    if ref.startswith("refs/tags/"):
        tag = ref.removeprefix("refs/tags/")
        core = VERSION.fullmatch(current)["name"]
        if tag not in ("v" + current, "v" + core):
            raise ValueError(f"Version tag {tag!r} does not match pubspec version {current}")
        return True
    if event in ("workflow_dispatch", "workflow_call"):
        return True
    return event == "push" and ref == "refs/heads/main" and current != previous


def output(values):
    lines = "".join(f"{key}={value}\n" for key, value in values.items())
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as file:
            file.write(lines)
    print(lines, end="")


def command(args, *, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def versions(always=False):
    current = read_version((ROOT / "pubspec.yaml").read_text(encoding="utf-8"))
    event, ref = os.environ.get("GITHUB_EVENT_NAME", "workflow_dispatch"), os.environ.get("GITHUB_REF", "")
    previous = None
    if not always and event == "push" and ref == "refs/heads/main":
        payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
        before = payload.get("before", "")
        if not re.fullmatch(r"[0-9a-f]{40}", before):
            raise ValueError("Push event has no valid previous commit")
        if before != "0" * 40:
            previous = read_version(command(["git", "show", f"{before}:pubspec.yaml"], cwd=ROOT))
    build = version_gate("workflow_dispatch" if always else event, ref, current, previous)
    rust = tomllib.loads((ROOT / "rust/rust-toolchain.toml").read_text())["toolchain"]["channel"]
    output({"build": str(build).lower(), "version": current, "rust": rust})


def cache_identity(platform, intel):
    identity = {"platform": platform, "rust": command(["rustc", "-vV"], cwd=ROOT / "rust")}
    if platform == "ios":
        identity.update({
            "xcode": command(["xcodebuild", "-version"]),
            "deviceSdk": command(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"]),
            "simulatorSdk": command(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"]),
            "clang": command(["xcrun", "clang", "--version"]),
            "intelSimulator": intel,
        })
    else:
        ndk = Path(os.environ["ANDROID_NDK_HOME"])
        identity.update({
            "ndk": (ndk / "source.properties").read_text(),
            "clang": command([str(ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/clang"), "--version"]),
            "api": 24, "targets": ["arm64-v8a", "armeabi-v7a"],
        })
    digest = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()[:24]
    output({"fingerprint": digest})


NATIVE_LIBRARIES = {
    "arm64-v8a": 183,
    "armeabi-v7a": 40,
}
NATIVE_MANIFEST = "artifacts/android-native-cache.json"


def native_source_identity(root=ROOT):
    # Track complete inputs, including vendored C/JS, Cargo profiles, locks,
    # toolchain pins and the commands which select targets/features/API levels.
    paths = command([
        "git", "ls-files", "-z", "--", "rust", "scripts/build-release.ps1",
        "scripts/resolve-flutter.ps1", "scripts/ci_mobile.py",
        ".github/workflows/android-release.yml",
    ], cwd=root).split("\0")
    digest = hashlib.sha256()
    for name in sorted(filter(None, paths)):
        data = (root / name).read_bytes()
        digest.update(name.encode() + b"\0" + str(len(data)).encode() + b"\0" + data)
    return digest.hexdigest()


def native_library_manifest(toolchain, root=ROOT):
    if not re.fullmatch(r"[0-9a-f]{24}", toolchain):
        raise ValueError("Native cache requires the actual Android toolchain fingerprint")
    libraries = {}
    for abi, machine in NATIVE_LIBRARIES.items():
        data = (root / f"android/app/src/main/jniLibs/{abi}/libbaka_ffi.so").read_bytes()
        elf_class = 1 if abi == "armeabi-v7a" else 2
        if (len(data) < 20 or data[:7] != b"\x7fELF" + bytes((elf_class, 1, 1))
                or int.from_bytes(data[18:20], "little") != machine):
            raise ValueError(f"Native cache contains an invalid {abi} ELF library")
        libraries[abi] = hashlib.sha256(data).hexdigest()
    return {"schema": 1, "source": native_source_identity(root),
            "toolchain": toolchain, "libraries": libraries}


def native_cache(mode, toolchain=None, root=ROOT):
    if mode == "key":
        output({"source": native_source_identity(root)})
        return
    path = root / NATIVE_MANIFEST
    expected = native_library_manifest(toolchain or "", root)
    if mode == "verify":
        if json.loads(path.read_text(encoding="utf-8")) != expected:
            raise ValueError("Native cache source, toolchain or library checksum changed")
        print("Verified both cached Android native libraries against current inputs")
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(expected, sort_keys=True) + "\n", encoding="utf-8")


def signing_values(environment):
    present = [bool(environment.get(key)) for key in SIGNING]
    if any(present) and not all(present):
        raise ValueError("Configure all four BAKA_ANDROID signing secrets, or none")
    if not all(present):
        return None
    data = base64.b64decode(environment[SIGNING[0]], validate=True)
    if not data:
        raise ValueError("Android keystore is empty")
    return data


def signing(clean=False):
    path = Path(os.environ["RUNNER_TEMP"]) / "baka-signing/release.jks"
    if clean:
        path.unlink(missing_ok=True)
        return
    data = signing_values(os.environ)
    if data is None:
        output({"signed": "false"})
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as file:
        file.write(data)
    path.chmod(0o600)
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as file:
        file.write(f"BAKA_ANDROID_STORE_FILE={path}\n")
    output({"signed": "true"})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("version").add_argument("--always", action="store_true")
    cache = sub.add_parser("cache")
    cache.add_argument("--platform", choices=("android", "ios"), required=True)
    cache.add_argument("--intel", action="store_true")
    native = sub.add_parser("android-native-cache")
    native.add_argument("mode", choices=("key", "record", "verify"))
    native.add_argument("--toolchain")
    sub.add_parser("signing").add_argument("--clean", action="store_true")
    args = parser.parse_args()
    try:
        if args.action == "version":
            versions(args.always)
        elif args.action == "cache":
            cache_identity(args.platform, args.intel)
        elif args.action == "android-native-cache":
            native_cache(args.mode, args.toolchain)
        else:
            signing(args.clean)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f"Mobile CI failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
