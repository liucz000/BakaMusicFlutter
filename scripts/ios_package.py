#!/usr/bin/env python3
"""Audit and package the unsigned device Release app for user-side signing."""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import sys
import tempfile
import zipfile

from ios_build import (
    APP_RECEIPT,
    GENERATOR as BUILD_GENERATOR,
    MIN_IOS,
    bundle_sha256,
    sha256,
)
from ios_ffi import (
    HEADER,
    ROOT,
    IntegrationError,
    audit_app,
    check_sources,
    command_output,
)

GENERATOR = "scripts/ios_package.py"
DEFAULT_APP = Path("build/ios/iphoneos/Runner.app")
DEFAULT_OUTPUT = Path("build/ios-unsigned")
MACHO_MAGIC = {
    b"\xfe\xed\xfa\xce",
    b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
    b"\xca\xfe\xba\xbf",
    b"\xbf\xba\xfe\xca",
}
PRIVATE_SUFFIXES = {
    ".p12",
    ".p8",
    ".key",
    ".jks",
    ".keystore",
    ".mobileprovision",
    ".provisionprofile",
}


class PackageRollbackError(IntegrationError):
    """Keep the staging directory when the previous output needs recovery."""


def build_path(path, *, root=ROOT):
    root = root.resolve()
    candidate = root / path
    resolved = candidate.resolve()
    build = (root / "build").resolve()
    if (
        candidate.is_symlink()
        or not build.is_relative_to(root)
        or build == root
        or resolved == build
        or not resolved.is_relative_to(build)
    ):
        raise IntegrationError(
            "App and output paths must stay inside repository build/"
        )
    return resolved


def inspect_bundle(app):
    """Single app, no private signing files/debug kernel, contained symlinks."""
    if (
        not app.is_dir()
        or app.suffix != ".app"
        or any(c in app.name for c in "\\:")
        or any(ord(c) < 32 for c in app.name)
    ):
        raise IntegrationError("Expected an existing device .app bundle")
    files, binaries = [], []
    for path in sorted(app.rglob("*")):
        relative = path.relative_to(app)
        if any(
            "\\" in part or ":" in part or any(ord(c) < 32 for c in part)
            for part in relative.parts
        ):
            raise IntegrationError(f"Invalid archive path: {relative}")
        if any(part.lower().endswith(".appex") for part in relative.parts):
            raise IntegrationError("This release supports one app, without extensions")
        if path.suffix.lower() in PRIVATE_SUFFIXES:
            raise IntegrationError(f"Signing material found in app: {relative}")
        if relative.parts[0] == "_CodeSignature":
            raise IntegrationError(
                "Rebuild the app with --no-codesign before packaging"
            )
        if path.name == "kernel_blob.bin":
            raise IntegrationError(
                "Debug Dart kernel found; a Release AOT app is required"
            )
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode):
            target = os.readlink(path)
            if (
                os.path.isabs(target)
                or not path.resolve().is_relative_to(app)
                or not path.exists()
            ):
                raise IntegrationError(
                    f"Symlink leaves the app or is broken: {relative}"
                )
        elif stat.S_ISREG(mode):
            with path.open("rb") as file:
                if file.read(4) in MACHO_MAGIC:
                    binaries.append(path)
        elif not stat.S_ISDIR(mode):
            raise IntegrationError(f"Unexpected app bundle file type: {relative}")
        files.append(path)
    return files, binaries


def app_info(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if (
        not isinstance(info, dict)
        or info.get("CFBundlePackageType") != "APPL"
        or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]
        or info.get("DTPlatformName") != "iphoneos"
    ):
        raise IntegrationError("Info.plist must describe an iPhoneOS device app")
    for key in ("CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
        if not isinstance(info.get(key), str) or not re.fullmatch(
            r"\d+(?:\.\d+){0,3}", info[key]
        ):
            raise IntegrationError(f"Invalid app version field: {key}")
    if version_tuple(info["MinimumOSVersion"]) < version_tuple(MIN_IOS):
        raise IntegrationError(f"App minimum iOS version must be at least {MIN_IOS}")
    if not re.fullmatch(
        r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", str(info.get("CFBundleIdentifier", ""))
    ):
        raise IntegrationError("Invalid app bundle identifier")
    executable = info.get("CFBundleExecutable", "")
    if (
        not isinstance(executable, str)
        or not executable
        or executable in (".", "..")
        or "/" in executable
        or "\\" in executable
    ):
        raise IntegrationError("Invalid app executable name")
    for binary in (
        app / executable,
        app / "Frameworks/App.framework/App",
        app / "Frameworks/Flutter.framework/Flutter",
    ):
        if not binary.is_file() or binary.is_symlink():
            raise IntegrationError(f"Missing app/AOT/engine binary: {binary.name}")
    return info


def version_tuple(value):
    if not re.fullmatch(r"\d+(?:\.\d+){0,3}", value):
        raise IntegrationError(f"Invalid OS version: {value}")
    return tuple(map(int, value.split("."))) + (0,) * (3 - value.count("."))


def audit_device_binary(binary, minimum_ios, *, run=command_output):
    if run(["xcrun", "lipo", "-archs", binary]).split() != ["arm64"]:
        raise IntegrationError(
            f"Only arm64 device binaries belong in this IPA: {binary.name}"
        )
    output = run(["xcrun", "vtool", "-show-build", binary])
    platforms = re.findall(r"^\s*platform\s+(\S+)", output, re.MULTILINE)
    commands = re.findall(r"^\s*cmd\s+(\S+)", output, re.MULTILINE)
    # Older arm64 device frameworks may use LC_VERSION_MIN_IPHONEOS. An arm64
    # simulator is a different platform even though its architecture is equal.
    if commands == ["LC_BUILD_VERSION"]:
        valid = platforms == ["IOS"]
        # LC_BUILD_VERSION also has a `version` field for every build tool;
        # only `minos` describes the deployment target of this binary.
        version_field = "minos"
    else:
        valid = commands == ["LC_VERSION_MIN_IPHONEOS"] and not platforms
        version_field = "version"
    if not valid:
        raise IntegrationError(f"Expected iOS device Mach-O platform: {binary.name}")
    versions = re.findall(rf"^\s*{version_field}\s+(\S+)", output, re.MULTILINE)
    if len(versions) != 1 or version_tuple(versions[0]) > version_tuple(minimum_ios):
        raise IntegrationError(
            f"Mach-O minimum OS exceeds the app deployment target: {binary.name}"
        )


def build_provenance(app, symbols, *, root=ROOT, run=command_output):
    metadata_path = root / "ios/Rust/Frameworks/build.json"
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    receipt = json.loads((root / APP_RECEIPT).read_text(encoding="utf-8"))
    if (
        not isinstance(metadata, dict)
        or not isinstance(receipt, dict)
        or metadata.get("schema") != 1
        or metadata.get("generatedBy") != BUILD_GENERATOR
        or metadata.get("profile") != "release"
        or metadata.get("minimumIos") != MIN_IOS
        or metadata.get("rendererEnabled") is not False
        or metadata.get("symbols") != symbols
        or metadata.get("headerSha256") != sha256(root / HEADER)
        or receipt.get("schema") != 1
        or receipt.get("generatedBy") != BUILD_GENERATOR
        or receipt.get("profile") != "release"
        or receipt.get("codeSigning") is not False
        or receipt.get("rustBuildSha256") != sha256(metadata_path)
        or receipt.get("appBundleSha256") != bundle_sha256(app)
    ):
        raise IntegrationError(
            "Stale or changed Release app/ABI; rerun scripts/build-ios.sh"
        )
    commit = run(["git", "rev-parse", "HEAD"], cwd=root).strip()
    if metadata.get("sourceCommit") != commit:
        raise IntegrationError(
            "Build commit differs from checkout; rebuild before packaging"
        )
    return metadata, receipt


def write_ipa(app, files, output):
    # Explicit Unix types/modes preserve executable bits even in the ZIP
    # downloaded by a Windows user. Relative framework links stay symlinks.
    with zipfile.ZipFile(
        output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9
    ) as archive:
        for path in files:
            details = path.lstat()
            mode = details.st_mode
            name = f"Payload/{app.name}/{path.relative_to(app).as_posix()}"
            if stat.S_ISDIR(mode):
                name += "/"
            entry = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = mode << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            if stat.S_ISDIR(mode):
                entry.external_attr |= 0x10
                archive.writestr(entry, b"")
            elif stat.S_ISLNK(mode):
                archive.writestr(entry, os.readlink(path).encode("utf-8"))
            else:
                # Known sizes let zipfile opt into ZIP64 only when necessary,
                # keeping normal IPA entries compatible with signing tools.
                entry.file_size = details.st_size
                with path.open("rb") as source, archive.open(entry, "w") as target:
                    for chunk in iter(lambda: source.read(1024 * 1024), b""):
                        target.write(chunk)
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() is not None:
            raise IntegrationError("IPA ZIP integrity check failed")


def publish(staged, destination, *, root=ROOT):
    """Replace only a recognized generated directory, preserving it on failure."""
    destination = build_path(destination, root=root)
    staged = build_path(staged, root=root)
    if (
        staged.name != "package"
        or not staged.parent.name.startswith(".ios-package-")
        or staged.parent.parent != destination.parent
    ):
        raise IntegrationError("Unexpected package staging path")
    previous = staged.parent / "previous"
    if destination.exists():
        marker = destination / "manifest.json"
        if (
            not marker.is_file()
            or json.loads(marker.read_text(encoding="utf-8")).get("generatedBy")
            != GENERATOR
        ):
            raise IntegrationError(
                "Existing output is not a recognized generated IPA directory"
            )
        destination.rename(previous)
    try:
        staged.rename(destination)
    except OSError:
        if previous.exists():
            try:
                previous.rename(destination)
            except OSError as error:
                raise PackageRollbackError(
                    f"Restore the previous generated package from {previous}; staging has been retained"
                ) from error
        raise


def package(*, app=DEFAULT_APP, output=DEFAULT_OUTPUT, root=ROOT, run=command_output):
    if sys.platform != "darwin":
        raise IntegrationError(
            "Packaging requires macOS Apple tools; use --plan on this host"
        )
    root = root.resolve()
    app, output = build_path(app, root=root), build_path(output, root=root)
    if app.is_relative_to(output) or output.is_relative_to(app):
        raise IntegrationError("App and package output must be separate directories")
    files, binaries = inspect_bundle(app)
    info = app_info(app)
    required = {
        app / info["CFBundleExecutable"],
        app / "Frameworks/App.framework/App",
        app / "Frameworks/Flutter.framework/Flutter",
    }
    if not required.issubset(binaries):
        raise IntegrationError("App/AOT/engine executables must be Mach-O binaries")
    symbols = check_sources(root)
    metadata, receipt = build_provenance(app, symbols, root=root, run=run)
    audit_app(app, symbols, run=run)
    for binary in binaries:
        audit_device_binary(binary, info["MinimumOSVersion"], run=run)

    name = f"BakaMusic-{info['CFBundleShortVersionString']}+{info['CFBundleVersion']}-unsigned.ipa"
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(
        tempfile.mkdtemp(prefix=".ios-package-", dir=output.parent)
    ).resolve()
    keep_staging = False
    try:
        staged = temporary / "package"
        staged.mkdir()
        ipa = staged / name
        write_ipa(app, files, ipa)
        if bundle_sha256(app) != receipt["appBundleSha256"]:
            raise IntegrationError("App changed while packaging; rerun the build")
        checksum = sha256(ipa)
        manifest = {
            "schema": 1,
            "generatedBy": GENERATOR,
            "packagedAt": datetime.now(timezone.utc).isoformat(),
            "artifact": name,
            "sha256": checksum,
            "bytes": ipa.stat().st_size,
            "bundleIdentifier": info["CFBundleIdentifier"],
            "version": info["CFBundleShortVersionString"],
            "buildNumber": info["CFBundleVersion"],
            "minimumIos": info["MinimumOSVersion"],
            "sourceCommit": metadata["sourceCommit"],
            "sourceDirty": metadata.get("sourceDirty", True),
            "requiresUserSigning": True,
            "deviceTested": False,
            "appBundleSha256": receipt["appBundleSha256"],
            "machOBinaries": [path.relative_to(app).as_posix() for path in binaries],
            "rustBuild": metadata,
        }
        (staged / "manifest.json").write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        (staged / "SHA256SUMS").write_text(f"{checksum}  {name}\n", encoding="utf-8")
        (staged / "README.txt").write_text(
            "BakaMusic unsigned iOS testing build\n\n"
            "Extract the GitHub artifact ZIP first. Verify the IPA against SHA256SUMS.\n"
            "Sign the .ipa on your own computer using your own Apple account.\n"
            "No Apple account, certificate, or provisioning profile is required in CI.\n"
            "Back up data before updates; prefer the same signing identity and Bundle ID.\n"
            "Free-account signing needs renewal. This package is not device-test evidence.\n"
            "See README.md#ios-installation in the source repository for installation guidance.\n",
            encoding="utf-8",
        )
        publish(staged, output, root=root)
    except PackageRollbackError:
        keep_staging = True
        raise
    finally:
        if not keep_staging:
            # Delete only the exact generated staging directory, never a
            # computed parent or a symlink outside the workspace.
            checked = build_path(temporary, root=root)
            if checked.parent != output.parent or not checked.name.startswith(
                ".ios-package-"
            ):
                raise IntegrationError("Unexpected package cleanup directory")
            shutil.rmtree(checked)
    return output / name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=DEFAULT_APP)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument(
        "--plan", action="store_true", help="Describe packaging without tools or writes"
    )
    args = parser.parse_args()
    try:
        if args.plan:
            print(
                "Require the exact unsigned Release app receipt from scripts/build-ios.sh"
            )
            print(
                "Check device Info.plist, AOT binaries, all Mach-O platforms and active FFI exports"
            )
            print(
                "Reject extensions, private signing files, escaping symlinks and Debug kernels"
            )
            print(
                f"ZIP Payload/{args.app.name}/ -> {args.output}/BakaMusic-VERSION+BUILD-unsigned.ipa"
            )
            print("Publish IPA + SHA256SUMS + manifest.json + README.txt with rollback")
            print(
                "Plan only; Apple build, signing and device tests have not been performed"
            )
        else:
            print(
                f"Unsigned IPA ready for user-side signing: {package(app=args.app, output=args.output)}"
            )
    except (
        IntegrationError,
        OSError,
        ValueError,
        KeyError,
        TypeError,
        RuntimeError,
    ) as error:
        print(f"iOS packaging failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
