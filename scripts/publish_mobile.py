#!/usr/bin/env python3
"""Publish only the three mobile packages after verifying per-platform checksums."""

import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess

from ci_mobile import ROOT, VERSION, read_version


def prepare_assets(source, destination, version):
    """Reject missing, duplicate, unexpected or corrupted packages before publishing."""
    expected = {
        "android": {
            f"BakaMusic-{version}-arm64-v8a-release.apk",
            f"BakaMusic-{version}-armeabi-v7a-release.apk",
        },
        "ios": {f"BakaMusic-{version}-unsigned.ipa"},
    }
    verified = []
    for platform, names in expected.items():
        files = [p for p in (source / platform).rglob("*") if p.is_file()]
        packages = [p for p in files if p.name != "SHA256SUMS"]
        if len(packages) != len(names) or {p.name for p in packages} != names:
            raise ValueError(
                f"Unexpected {platform} package set; expected {sorted(names)}"
            )
        sums = [p for p in files if p.name == "SHA256SUMS"]
        if len(sums) != 1:
            raise ValueError(f"Expected one {platform} SHA256SUMS")
        checksums = {}
        for line in sums[0].read_text(encoding="utf-8").splitlines():
            match = re.fullmatch(r"([0-9a-f]{64})  ([^/\\]+)", line)
            if not match or match[2] in checksums:
                raise ValueError(f"Invalid {platform} checksum entry")
            checksums[match[2]] = match[1]
        if set(checksums) != names:
            raise ValueError(f"Unexpected {platform} checksum package set")
        for package in packages:
            with package.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            if digest != checksums[package.name] or package.stat().st_size == 0:
                raise ValueError(f"Checksum mismatch or empty package: {package.name}")
            verified.append((package, digest))
    destination.mkdir(parents=True, exist_ok=False)
    lines = []
    for package, digest in sorted(verified):
        shutil.copyfile(package, destination / package.name)
        lines.append(f"{digest}  {package.name}\n")
    checksum_file = destination / "SHA256SUMS"
    checksum_file.write_text("".join(lines), encoding="utf-8")
    return sorted(destination.iterdir())


def publish(assets, version, *, run=subprocess.run):
    sha = os.environ["GITHUB_SHA"]
    ref = os.environ["GITHUB_REF"]
    tag = (
        ref.removeprefix("refs/tags/")
        if ref.startswith("refs/tags/")
        else f"v{version}"
    )
    if tag not in (f"v{version}", f"v{VERSION.fullmatch(version)['name']}"):
        raise ValueError("Release tag does not match the package version")
    existing_tag = run(
        ["git", "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}"],
        text=True,
        capture_output=True,
    )
    if existing_tag.returncode == 0 and existing_tag.stdout.strip() != sha:
        raise ValueError(
            "Release tag points to another source commit; bump the version"
        )
    exists = run(["gh", "release", "view", tag], capture_output=True).returncode == 0
    if not exists:
        run(
            [
                "gh",
                "release",
                "create",
                tag,
                "--target",
                sha,
                "--draft",
                "--title",
                f"BakaMusic {version}",
                "--generate-notes",
                "--notes",
                "Android: armeabi-v7a / arm64-v8a APK. Check signing status in the build artifact name.\n"
                "iOS: unsigned IPA; sign with your own Apple account before installation.\n"
                "Verify downloads against SHA256SUMS. See docs/IOS_SELF_SIGNING.md.",
            ],
            check=True,
        )
    run(["gh", "release", "upload", tag, *map(str, assets), "--clobber"], check=True)
    prerelease = "-" in VERSION.fullmatch(version)["name"]
    run(
        [
            "gh",
            "release",
            "edit",
            tag,
            "--draft=false",
            f"--prerelease={str(prerelease).lower()}",
        ],
        check=True,
    )


def main():
    version = read_version((ROOT / "pubspec.yaml").read_text(encoding="utf-8"))
    assets = prepare_assets(
        ROOT / "artifacts/publish/input", ROOT / "artifacts/publish/assets", version
    )
    publish(assets, version)


if __name__ == "__main__":
    main()
