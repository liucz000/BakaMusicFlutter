#!/usr/bin/env python3
"""Hand off mobile installers through draft Releases and verify before publication."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

from ci_mobile import ROOT, VERSION, read_version


EXPECTED = {
    "android": {
        "BakaMusic-{version}-arm64-v8a-release.apk",
        "BakaMusic-{version}-armeabi-v7a-release.apk",
        "BakaMusic-{version}-arm64-v8a-texture-release.apk",
    },
    "ios": {"BakaMusic-{version}-unsigned.ipa"},
}


def release_tag(version):
    ref = os.environ["GITHUB_REF"]
    tag = (
        ref.removeprefix("refs/tags/")
        if ref.startswith("refs/tags/")
        else f"v{version}"
    )
    if tag not in (f"v{version}", f"v{VERSION.fullmatch(version)['name']}"):
        raise ValueError("Release tag does not match the package version")
    return tag


def ensure_release(version, *, run=subprocess.run):
    """Create the final versioned draft while preserving the source-tag guard."""
    tag = release_tag(version)
    sha = os.environ["GITHUB_SHA"]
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
                "Android: Surface armeabi-v7a / arm64-v8a APKs; Texture arm64-v8a compatibility APK for Zhuo Yi Tong. Signing status is recorded in android-build.json.\n"
                "iOS: unsigned IPA; sign with your own Apple account before installation.\n"
                "Verify downloads against SHA256SUMS. See README.md#ios-installation in the source repository.",
            ],
            check=True,
        )
    return tag


def _verify_platform(source, platform, version):
    expected = {name.format(version=version) for name in EXPECTED[platform]}
    files = [p for p in source.rglob("*") if p.is_file()]
    packages = [p for p in files if p.name != "SHA256SUMS"]
    if len(packages) != len(expected) or {p.name for p in packages} != expected:
        raise ValueError(f"Unexpected {platform} package set; expected {sorted(expected)}")
    sums = [p for p in files if p.name == "SHA256SUMS"]
    if len(sums) != 1:
        raise ValueError(f"Expected one {platform} SHA256SUMS")
    checksums = {}
    for line in sums[0].read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  ([^/\\]+)", line)
        if not match or match[2] in checksums:
            raise ValueError(f"Invalid {platform} checksum entry")
        checksums[match[2]] = match[1]
    if set(checksums) != expected:
        raise ValueError(f"Unexpected {platform} checksum package set")
    for package in packages:
        with package.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        if digest != checksums[package.name] or package.stat().st_size == 0:
            raise ValueError(f"Checksum mismatch or empty package: {package.name}")
    return sorted(packages), sums[0], checksums


def prepare_platform_assets(source, platform, version, destination):
    """Validate one build output and stage uniquely named Release assets."""
    packages, checksum_file, _ = _verify_platform(source, platform, version)
    destination.mkdir(parents=True, exist_ok=False)
    staged = []
    for package in packages:
        target = destination / package.name
        shutil.copyfile(package, target)
        staged.append(target)
    checksum_target = destination / f"{platform}-SHA256SUMS"
    shutil.copyfile(checksum_file, checksum_target)
    staged.append(checksum_target)
    return staged


def build_identity(platform, version):
    return {
        "platform": platform,
        "version": version,
        "sha": os.environ["GITHUB_SHA"],
        "run_id": os.environ["GITHUB_RUN_ID"],
        "run_attempt": os.environ["GITHUB_RUN_ATTEMPT"],
    }


def staging_tag():
    run_id = os.environ["GITHUB_RUN_ID"]
    attempt = os.environ["GITHUB_RUN_ATTEMPT"]
    if not re.fullmatch(r"[0-9]+", run_id) or not re.fullmatch(r"[0-9]+", attempt):
        raise ValueError("Invalid workflow run identity")
    # Keep successful platform uploads available when only failed jobs are rerun.
    return f"ci-mobile-{run_id}"


def ensure_staging_release(*, run=subprocess.run):
    """Only installer packages and allowlisted metadata go into this private draft."""
    tag = staging_tag()
    sha = os.environ["GITHUB_SHA"]
    result = run(
        ["gh", "release", "view", tag, "--json", "isDraft,targetCommitish"],
        capture_output=True, text=True,
    )
    if result.returncode == 0:
        release = json.loads(result.stdout)
        if not release["isDraft"] or release["targetCommitish"] != sha:
            raise ValueError("Staging release must be a draft for this source commit")
    else:
        try:
            run(
                ["gh", "release", "create", tag, "--target", sha, "--draft",
                 "--title", f"Mobile build {tag}", "--notes",
                 "Temporary package handoff for one workflow run; not a published release."],
                check=True,
            )
        except subprocess.CalledProcessError:
            # A failed-jobs rerun can start both platform uploads without rerunning
            # the successful prepare job. Accept a concurrent creation only after
            # checking that it is still a draft for this exact source commit.
            result = run(
                ["gh", "release", "view", tag, "--json", "isDraft,targetCommitish"],
                capture_output=True, text=True, check=True,
            )
            release = json.loads(result.stdout)
            if not release["isDraft"] or release["targetCommitish"] != sha:
                raise ValueError("Staging release must be a draft for this source commit")
    return tag


def upload_platform(platform, version, *, run=subprocess.run):
    """Validate and upload a platform's build directly to the draft Release."""
    if platform == "android":
        folders = list((ROOT / "artifacts/release").glob("*/packages"))
        if len(folders) != 1:
            raise ValueError("Expected exactly one Android package directory")
        source = folders[0]
    elif platform == "ios":
        source = ROOT / "build/ios-unsigned"
    else:
        raise ValueError(f"Unknown platform: {platform}")
    # iOS packaging also writes private diagnostics beside the public files.
    # Copy only its installer/checksum before applying the strict package check.
    if platform == "ios":
        selected = ROOT / "artifacts/publish/ios-input"
        selected.mkdir(parents=True, exist_ok=False)
        for package in [*source.glob("*.ipa"), *source.glob("SHA256SUMS")]:
            shutil.copyfile(package, selected / package.name)
        source = selected
    stage = ROOT / "artifacts/publish" / platform
    assets = prepare_platform_assets(source, platform, version, stage)
    identity = build_identity(platform, version)
    if platform == "android":
        signed = os.environ["ANDROID_SIGNED"]
        if signed not in ("true", "false"):
            raise ValueError("Android signing status is required")
        identity["signed"] = signed == "true"
    receipt = stage / f"{platform}-build.json"
    receipt.write_text(json.dumps(identity, indent=2) + "\n", encoding="utf-8")
    assets.append(receipt)
    tag = ensure_staging_release(run=run)
    run(["gh", "release", "upload", tag, *map(str, assets), "--clobber"], check=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as stream:
            stream.write(
                f"\n{platform} packages uploaded to draft Release `{tag}`. "
                "Only a successful combined build publishes the final version.\n"
            )


def publish_release(version, *, run=subprocess.run):
    tag = release_tag(version)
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


def prepare_assets(source, destination, version):
    """Reject missing, duplicate, unexpected or corrupted packages before publishing."""
    verified = []
    for platform in EXPECTED:
        packages, _, checksums = _verify_platform(source / platform, platform, version)
        verified.extend((package, checksums[package.name]) for package in packages)
    destination.mkdir(parents=True, exist_ok=False)
    lines = []
    for package, digest in sorted(verified):
        shutil.copyfile(package, destination / package.name)
        lines.append(f"{digest}  {package.name}\n")
    checksum_file = destination / "SHA256SUMS"
    checksum_file.write_text("".join(lines), encoding="utf-8")
    return sorted(destination.iterdir())


def publish(assets, version, *, run=subprocess.run):
    tag = ensure_release(version, run=run)
    run(["gh", "release", "upload", tag, *map(str, assets), "--clobber"], check=True)
    publish_release(version, run=run)


def finalize_release(version, *, run=subprocess.run):
    """Recheck this run's successful platform uploads, then publish."""
    tag = ensure_staging_release(run=run)
    source = ROOT / "artifacts/publish/input"
    receipts = []
    for platform in EXPECTED:
        folder = source / platform
        folder.mkdir(parents=True, exist_ok=False)
        patterns = [name.format(version=version) for name in sorted(EXPECTED[platform])]
        patterns += [f"{platform}-SHA256SUMS", f"{platform}-build.json"]
        args = ["gh", "release", "download", tag, "--dir", str(folder)]
        for pattern in patterns:
            args += ["--pattern", pattern]
        run(args, check=True)
        receipt = folder / f"{platform}-build.json"
        identity = json.loads(receipt.read_text(encoding="utf-8"))
        expected = build_identity(platform, version)
        attempt = identity.get("run_attempt", "")
        if (any(identity.get(key) != value for key, value in expected.items()
                if key != "run_attempt")
                or not isinstance(attempt, str)
                or not re.fullmatch(r"[1-9][0-9]*", attempt)
                or int(attempt) > int(expected["run_attempt"])):
            raise ValueError(f"Wrong {platform} workflow/source identity")
        if platform == "android" and type(identity.get("signed")) is not bool:
            raise ValueError("Missing Android signing status")
        saved = ROOT / "artifacts/publish" / receipt.name
        receipt.rename(saved)
        receipts.append(saved)
        (folder / f"{platform}-SHA256SUMS").rename(folder / "SHA256SUMS")
    assets = prepare_assets(source, ROOT / "artifacts/publish/assets", version)
    publish([*assets, *receipts], version, run=run)
    # Delete the unpublished handoff only after the final Release upload succeeds.
    run(["gh", "release", "delete", tag, "--yes"], check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", nargs="?", choices=("prepare", "upload", "finalize"))
    parser.add_argument("--platform", choices=("android", "ios"))
    args = parser.parse_args()
    version = read_version((ROOT / "pubspec.yaml").read_text(encoding="utf-8"))
    if args.action == "prepare":
        ensure_staging_release()
    elif args.action == "upload":
        if not args.platform:
            parser.error("upload requires --platform")
        upload_platform(args.platform, version)
    elif args.action == "finalize":
        finalize_release(version)
    else:
        assets = prepare_assets(
            ROOT / "artifacts/publish/input", ROOT / "artifacts/publish/assets", version
        )
        publish(assets, version)


if __name__ == "__main__":
    main()
