#!/usr/bin/env python3
"""Build the Release Rust XCFramework and unsigned iOS app on macOS (Python 3.11+)."""

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import stat
import sys
import tempfile
import tomllib

from ios_ffi import (
    HEADER,
    ROOT,
    IntegrationError,
    audit_app,
    audit_archive,
    check_sources,
    command_output,
)

MIN_IOS = "15.0"
GENERATOR = "scripts/ios_build.py"
APP_RECEIPT = Path("build/ios-rust/app-build.json")


@dataclass(frozen=True)
class Target:
    triple: str
    sdk: str
    arch: str


DEVICE = Target("aarch64-apple-ios", "iphoneos", "arm64")
SIMULATOR = Target("aarch64-apple-ios-sim", "iphonesimulator", "arm64")
INTEL_SIMULATOR = Target("x86_64-apple-ios", "iphonesimulator", "x86_64")


def build_targets(include_intel=False):
    return [DEVICE, SIMULATOR] + ([INTEL_SIMULATOR] if include_intel else [])


def cargo_command(target):
    # Override the crate types for this invocation only. Android's cdylib and
    # host lib declarations remain unchanged. Never enable the archived renderer.
    return [
        "cargo",
        "rustc",
        "-p",
        "baka-ffi",
        "--lib",
        "--release",
        "--locked",
        "--target",
        target.triple,
        "--no-default-features",
        "--crate-type",
        "staticlib",
        "--",
        "--print",
        "native-static-libs",
    ]


def target_environment(
    target, sdk_root, clang, ar, libclang, *, root=ROOT, environ=None
):
    env = dict(os.environ if environ is None else environ)
    # Cross-target compiler flags must not leak from a developer's Android or
    # desktop shell. Preserve PATH/DEVELOPER_DIR, but make native inputs explicit.
    for key, value in env.items():
        custom_flags = (
            key
            in (
                "RUSTFLAGS",
                "CARGO_ENCODED_RUSTFLAGS",
                "CARGO_BUILD_RUSTFLAGS",
                "CFLAGS",
                "CXXFLAGS",
                "CPPFLAGS",
                "TARGET_CFLAGS",
                "TARGET_CXXFLAGS",
            )
            or key.startswith(
                ("BINDGEN_EXTRA_CLANG_ARGS", "CFLAGS_", "CXXFLAGS_", "CPPFLAGS_")
            )
            or (key.startswith("CARGO_TARGET_") and key.endswith("_RUSTFLAGS"))
        )
        if value and custom_flags:
            raise IntegrationError(f"Remove {key} for the reproducible iOS build")
    suffix = target.triple.replace("-", "_")
    env.update(
        {
            "SDKROOT": str(sdk_root),
            "IPHONEOS_DEPLOYMENT_TARGET": MIN_IOS,
            "CC_" + suffix: str(clang),
            "AR_" + suffix: str(ar),
            "CC_" + target.triple: str(clang),
            "AR_" + target.triple: str(ar),
            "CARGO_TARGET_" + suffix.upper() + "_LINKER": str(clang),
            "CARGO_TARGET_DIR": str(root / "build/ios-rust/cargo"),
            "LIBCLANG_PATH": str(libclang),
            "CLANG_PATH": str(clang),
            "CARGO_TERM_COLOR": "never",
        }
    )
    return env


def native_libraries(output):
    notes = re.findall(r"native-static-libs:\s*([^\r\n]+)", output)
    if not notes:
        raise IntegrationError(
            "Rust did not report native-static-libs; keep the compiler output for diagnosis"
        )
    libraries, frameworks = set(), set()
    for note in notes:
        args = iter(shlex.split(note))
        for arg in args:
            if arg == "-framework":
                name = next(args, "")
                bucket = frameworks
            elif arg.startswith("-l") and len(arg) > 2:
                name, bucket = arg[2:], libraries
            else:
                raise IntegrationError(f"Review new Rust native linker flag: {arg}")
            if not re.fullmatch(r"[A-Za-z0-9_+.-]+", name):
                raise IntegrationError(f"Invalid Rust native library name: {name}")
            bucket.add(name)
    return {"libraries": sorted(libraries), "frameworks": sorted(frameworks)}


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def bundle_sha256(app):
    """Hash paths, bytes, symlink targets and modes without following links."""
    app = Path(app)
    digest = hashlib.sha256()
    for path in sorted(app.rglob("*")):
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode):
            content = os.readlink(path)
        elif stat.S_ISREG(mode):
            content = sha256(path)
        elif stat.S_ISDIR(mode):
            content = None
        else:
            raise IntegrationError(f"Unexpected app bundle file type: {path}")
        record = [
            path.relative_to(app).as_posix(),
            stat.S_IFMT(mode),
            stat.S_IMODE(mode),
            content,
        ]
        digest.update(json.dumps(record, ensure_ascii=True).encode("utf-8") + b"\n")
    return digest.hexdigest()


def write_app_receipt(app, *, root=ROOT):
    """Tie packaging to the exact app produced by the unsigned Release command."""
    destination = root / APP_RECEIPT
    if not destination.resolve().is_relative_to(root.resolve()):
        raise IntegrationError("App receipt must stay inside the repository")
    metadata = root / "ios/Rust/Frameworks/build.json"
    receipt = {
        "schema": 1,
        "generatedBy": GENERATOR,
        "profile": "release",
        "codeSigning": False,
        "appBundleSha256": bundle_sha256(app),
        "rustBuildSha256": sha256(metadata),
    }
    destination.parent.mkdir(parents=True, exist_ok=True)
    # The build command has completed and its ABI passed before publishing this
    # receipt. A subsequent changed/partial build fails the package hash gate.
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=destination.parent, delete=False
    ) as file:
        temporary = Path(file.name)
        json.dump(receipt, file, indent=2)
        file.write("\n")
    try:
        temporary.replace(destination)
    finally:
        temporary.unlink(missing_ok=True)


def validate_xcframework(
    framework, include_intel, symbols, *, root=ROOT, run=command_output, llvm_nm=None
):
    framework = Path(framework).resolve()
    info = plistlib.loads((framework / "Info.plist").read_bytes())
    expected = {
        "device": {"arm64"},
        "simulator": {"arm64", "x86_64"} if include_intel else {"arm64"},
    }
    seen = set()
    for library in info.get("AvailableLibraries", []):
        variant = library.get("SupportedPlatformVariant", "device")
        if (
            library.get("SupportedPlatform") != "ios"
            or variant not in expected
            or variant in seen
        ):
            raise IntegrationError(
                "XCFramework must contain one iOS device slice and one simulator slice"
            )
        seen.add(variant)
        arches = library.get("SupportedArchitectures", [])
        if set(arches) != expected[variant]:
            raise IntegrationError(f"Unexpected {variant} architectures: {arches}")
        folder = (framework / library["LibraryIdentifier"]).resolve()
        binary = (folder / library["LibraryPath"]).resolve()
        header = (folder / library["HeadersPath"] / "baka_ffi.h").resolve()
        if not all(path.is_relative_to(framework) for path in (folder, binary, header)):
            raise IntegrationError("XCFramework contains a path outside its bundle")
        if binary.name != "libbaka_ffi.a" or not binary.is_file():
            raise IntegrationError("XCFramework slice must contain libbaka_ffi.a")
        if header.read_bytes() != (root / HEADER).read_bytes():
            raise IntegrationError("XCFramework header differs from the production ABI")
        audit_archive(binary, sorted(arches), symbols, run=run, llvm_nm=llvm_nm)
    if seen != set(expected):
        raise IntegrationError("XCFramework is missing the device or simulator slice")


def publish_frameworks(staged, *, root=ROOT):
    """Replace only our generated directory, with rollback on a failed rename."""
    parent = (root / "ios/Rust").resolve()
    if not parent.is_relative_to(root.resolve()):
        raise IntegrationError(
            "Rust artifact directory must stay inside the repository"
        )
    staged = Path(staged)
    destination = parent / "Frameworks"
    if staged.is_symlink() or destination.is_symlink():
        raise IntegrationError("Generated Frameworks directories must not be symlinks")
    staged = staged.resolve()
    if (
        staged.name != "Frameworks"
        or not staged.is_relative_to(parent)
        or not staged.parent.name.startswith(".build-")
        or staged.parent.parent != parent
    ):
        raise IntegrationError("Staged Frameworks must be inside ios/Rust/.build-*/")
    previous = staged.parent / "previous"
    if destination.exists():
        marker = destination / "build.json"
        if (
            not marker.is_file()
            or json.loads(marker.read_text(encoding="utf-8")).get("generatedBy")
            != GENERATOR
        ):
            raise IntegrationError(
                "Existing ios/Rust/Frameworks is not a recognized generated artifact"
            )
        destination.rename(previous)
    try:
        staged.rename(destination)
    except OSError:
        if previous.exists():
            previous.rename(destination)
        raise


def print_plan(include_intel, rust_only):
    print(f"iOS {MIN_IOS}; Rust Release staticlib; renderer feature disabled")
    targets = build_targets(include_intel)
    print("rustup target add " + " ".join(t.triple for t in targets))
    print("rustup component add llvm-tools-preview (pinned Rust toolchain)")
    for target in targets:
        print(
            f"[{target.sdk}/{target.arch}] SDKROOT=xcrun --sdk {target.sdk} --show-sdk-path"
        )
        print("  (cwd: rust) " + shlex.join(cargo_command(target)))
        print(
            f"  <Rust llvm-nm> --arch={target.arch} --defined-only "
            "--extern-only --just-symbol-name <libbaka_ffi.a>"
        )
    if include_intel:
        print(
            "xcrun lipo -create <arm64 simulator .a> <x86_64 simulator .a> -output <simulator .a>"
        )
    print(
        "xcodebuild -create-xcframework -library <device .a> -headers <Headers> -library <simulator .a> -headers <Headers> -output <BakaFfi.xcframework>"
    )
    print(
        "Validate each packaged slice; publish ios/Rust/Frameworks and native library metadata with rollback"
    )
    if not rust_only:
        print("flutter pub get --enforce-lockfile")
        print("flutter build ios --config-only --release --no-codesign --no-pub")
        print("(cwd: ios) pod install")
        print("flutter build ios --release --no-codesign --no-pub")
        print("python3 scripts/ios_ffi.py app build/ios/iphoneos/Runner.app")
        print(f"Record unsigned Release app and Rust metadata hashes in {APP_RECEIPT}")
    print(
        "Plan only: no toolchain, artifact, simulator, device or signing verification performed"
    )


def rust_llvm_nm(rust, *, run=command_output):
    """Read Rust archives with the LLVM version that produced their bitcode."""
    run(["rustup", "component", "add", "llvm-tools-preview"], cwd=rust)
    sysroot = Path(run(["rustc", "--print", "sysroot"], cwd=rust).strip())
    host = run(["rustc", "--print", "host-tuple"], cwd=rust).strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]+", host):
        raise IntegrationError(f"Invalid Rust host tuple: {host}")
    nm = sysroot / "lib/rustlib" / host / "bin/llvm-nm"
    if not nm.is_file():
        raise IntegrationError(f"Rust llvm-tools-preview did not provide {nm}")
    return nm


def build(*, include_intel=False, rust_only=False, root=ROOT, run=command_output):
    symbols = check_sources(root)
    if sys.platform != "darwin":
        raise IntegrationError(
            "Execution requires macOS with Xcode; use --plan for host-side inspection"
        )
    if (root / "pubspec_overrides.yaml").exists():
        raise IntegrationError(
            "Remove pubspec_overrides.yaml before a reproducible iOS build"
        )
    rust_pod = root / "ios/Rust"
    if not rust_pod.resolve().is_relative_to(root.resolve()):
        raise IntegrationError(
            "Rust artifact directory must stay inside the repository"
        )
    rust = root / "rust"
    pin = tomllib.loads((rust / "rust-toolchain.toml").read_text(encoding="utf-8"))[
        "toolchain"
    ]["channel"]
    version = run(["rustc", "--version"], cwd=rust).strip()
    if not version.startswith(f"rustc {pin} "):
        raise IntegrationError(f"Expected Rust {pin}; got {version}")
    versions = {"rustc": version, "xcode": run(["xcodebuild", "-version"]).strip()}
    llvm_nm = rust_llvm_nm(rust, run=run)
    versions["llvmNm"] = run([llvm_nm, "--version"]).strip()
    if not rust_only:
        versions["flutter"] = run(["flutter", "--version"], cwd=root).strip()
        versions["cocoapods"] = run(["pod", "--version"], cwd=root).strip()
    targets = build_targets(include_intel)
    # SDK/tool discovery is independent for device and simulator. Match libclang
    # to Xcode's actual Clang executable, not a Homebrew/host installation.
    environments = {}
    for sdk in sorted({t.sdk for t in targets}):
        sdk_root = Path(run(["xcrun", "--sdk", sdk, "--show-sdk-path"]).strip())
        clang = Path(run(["xcrun", "--sdk", sdk, "--find", "clang"]).strip())
        ar = Path(run(["xcrun", "--sdk", sdk, "--find", "ar"]).strip())
        libclang = clang.parent.parent / "lib"
        if (
            not sdk_root.is_dir()
            or not clang.is_file()
            or not ar.is_file()
            or not (libclang / "libclang.dylib").is_file()
        ):
            raise IntegrationError(
                f"Incomplete {sdk} Xcode SDK/clang/libclang installation"
            )
        versions[sdk] = run(["xcrun", "--sdk", sdk, "--show-sdk-version"]).strip()
        for target in targets:
            if target.sdk == sdk:
                environments[target.triple] = target_environment(
                    target, sdk_root, clang, ar, libclang, root=root
                )

    run(["rustup", "target", "add", *[t.triple for t in targets]], cwd=rust)
    rust_pod.mkdir(parents=True, exist_ok=True)
    logs = root / "build/ios-rust/logs"
    logs.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".build-", dir=rust_pod) as temporary:
        stage = Path(temporary).resolve()
        if stage.parent != rust_pod.resolve():
            raise IntegrationError("Unexpected Rust staging directory")
        frameworks = stage / "Frameworks"
        frameworks.mkdir()
        archives, linkage, hashes = {}, {"libraries": set(), "frameworks": set()}, {}
        for target in targets:
            print(f"Building Rust Release: {target.triple}", flush=True)
            try:
                output = run(
                    cargo_command(target), cwd=rust, env=environments[target.triple]
                )
            except IntegrationError as error:
                (logs / f"{target.triple}.log").write_text(str(error), encoding="utf-8")
                raise
            (logs / f"{target.triple}.log").write_text(output, encoding="utf-8")
            for key, values in native_libraries(output).items():
                linkage[key].update(values)
            archive = (
                root / "build/ios-rust/cargo" / target.triple / "release/libbaka_ffi.a"
            )
            audit_archive(archive, [target.arch], symbols, run=run, llvm_nm=llvm_nm)
            hashes[target.triple] = sha256(archive)
            archives[target.triple] = archive
        simulator = archives[SIMULATOR.triple]
        if include_intel:
            (stage / "simulator").mkdir()
            simulator = stage / "simulator/libbaka_ffi.a"
            run(
                [
                    "xcrun",
                    "lipo",
                    "-create",
                    archives[SIMULATOR.triple],
                    archives[INTEL_SIMULATOR.triple],
                    "-output",
                    simulator,
                ]
            )
        framework = frameworks / "BakaFfi.xcframework"
        run(
            [
                "xcodebuild",
                "-create-xcframework",
                "-library",
                archives[DEVICE.triple],
                "-headers",
                root / HEADER.parent,
                "-library",
                simulator,
                "-headers",
                root / HEADER.parent,
                "-output",
                framework,
            ]
        )
        validate_xcframework(
            framework, include_intel, symbols, root=root, run=run, llvm_nm=llvm_nm
        )
        metadata = {
            "schema": 1,
            "generatedBy": GENERATOR,
            "profile": "release",
            "minimumIos": MIN_IOS,
            "rendererEnabled": False,
            "builtAt": datetime.now(timezone.utc).isoformat(),
            "sourceCommit": run(["git", "rev-parse", "HEAD"], cwd=root).strip(),
            "sourceDirty": bool(
                run(
                    ["git", "status", "--porcelain", "--untracked-files=normal"],
                    cwd=root,
                ).strip()
            ),
            "toolVersions": versions,
            "symbols": symbols,
            "headerSha256": sha256(root / HEADER),
            "archiveSha256": hashes,
            "nativeLibraries": {key: sorted(values) for key, values in linkage.items()},
        }
        (frameworks / "build.json").write_text(
            json.dumps(metadata, indent=2) + "\n", encoding="utf-8"
        )
        publish_frameworks(frameworks, root=root)
    print("Rust XCFramework published; no signing material was used", flush=True)
    if not rust_only:
        print(run(["flutter", "pub", "get", "--enforce-lockfile"], cwd=root))
        # Flutter does not fingerprint this local podspec or build.json. Always
        # refresh pod integration after preparing Generated.xcconfig, otherwise
        # new ABI roots or native system dependencies can remain stale.
        print(
            run(
                [
                    "flutter",
                    "build",
                    "ios",
                    "--config-only",
                    "--release",
                    "--no-codesign",
                    "--no-pub",
                ],
                cwd=root,
            )
        )
        print(run(["pod", "install"], cwd=root / "ios"))
        print(
            run(
                ["flutter", "build", "ios", "--release", "--no-codesign", "--no-pub"],
                cwd=root,
            )
        )
        app = root / "build/ios/iphoneos/Runner.app"
        binary = audit_app(app, symbols, run=run)
        write_app_receipt(app, root=root)
        print(f"Unsigned device Release link gate passed: {binary}")
        print(
            "Simulator/device launch, free-account signing and renewal remain separate acceptance gates"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--rust-only",
        action="store_true",
        help="Prepare Rust/pod artifacts without building Flutter",
    )
    parser.add_argument(
        "--include-intel-simulator",
        action="store_true",
        help="Also build x86_64 and combine simulator architectures only",
    )
    parser.add_argument(
        "--plan",
        action="store_true",
        help="Print the build plan without running external tools or writing artifacts",
    )
    args = parser.parse_args()
    try:
        if args.plan:
            check_sources()
            print_plan(args.include_intel_simulator, args.rust_only)
        else:
            build(include_intel=args.include_intel_simulator, rust_only=args.rust_only)
    except (IntegrationError, OSError, ValueError, KeyError) as error:
        print(f"iOS build failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
