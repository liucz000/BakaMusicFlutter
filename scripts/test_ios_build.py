"""Host regression tests with synthetic tools; never Apple build evidence.

Run: python -m unittest discover -s scripts -p 'test_ios_*.py' -v
"""

from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import tempfile
import tomllib
import unittest
from unittest.mock import patch

import ios_build as build
import ios_ffi as ffi


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def fixture(root):
    write(root / "lib/main.dart", "import 'ffi.dart';\n")
    write(
        root / "lib/ffi.dart",
        "final call = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>), Pointer<Utf8> Function(Pointer<Utf8>)>('baka_probe');\n",
    )
    write(
        root / "rust/crates/baka-ffi/src/lib.rs",
        '#[unsafe(no_mangle)]\npub unsafe extern "C" fn baka_probe(input: *const c_char) -> *mut c_char { todo!() }\n',
    )
    write(root / "rust/rust-toolchain.toml", '[toolchain]\nchannel = "1.100.0"\n')
    write(
        root / ffi.SWIFT_TEST,
        f"class RunnerTests {{\n{ffi.SYMBOLS_BEGIN}\n{ffi.SYMBOLS_END}\n}}\n",
    )
    ffi.check_sources(root, generate=True)


class SourceInventoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="ios-source-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        fixture(self.root)

    def test_real_production_inventory_matches_rust_types_and_swift(self):
        symbols = ffi.check_sources()
        self.assertEqual(len(symbols), 61)
        self.assertIn("baka_entity_storage_codec", symbols)
        self.assertIn("baka_search_text", symbols)
        self.assertIn("baka_download_coordinator", symbols)
        self.assertIn("baka_lyric_follow_current_line", symbols)
        self.assertIn("baka_sleep_timer", symbols)
        self.assertIn("baka_ios_background_download_policy", symbols)
        self.assertIn("baka_wallpaper", symbols)
        self.assertIn("baka_lyric_word_frames", symbols)
        self.assertIn("baka_lyric_line_scale", symbols)
        self.assertIn("baka_lyric_group_blur", symbols)
        self.assertIn("baka_lyric_edge_blur", symbols)
        self.assertIn("baka_lyric_mask_alpha", symbols)
        self.assertIn("baka_lyric_secondary_alpha", symbols)
        self.assertIn("baka_lyric_non_dynamic", symbols)
        self.assertIn("baka_lyric_group_opacity", symbols)
        self.assertIn("baka_lyric_line_alpha", symbols)
        self.assertIn("baka_lyric_subline_motion", symbols)
        self.assertIn("baka_lyric_interlude_frame", symbols)
        self.assertIn("baka_lyric_interlude_motion", symbols)
        for symbol in ("baka_lyric_follow_new", "baka_lyric_follow_frame",
                       "baka_lyric_follow_free", "baka_lyric_follow_spring",
                       "baka_lyric_background_motion"):
            self.assertIn(symbol, symbols)
        for symbol in ("baka_visualization_new", "baka_visualization_update",
                       "baka_visualization_reset", "baka_visualization_free"):
            self.assertIn(symbol, symbols)
        self.assertFalse(any(s.startswith(ffi.ARCHIVED_PREFIXES) for s in symbols))
        self.assertIn("size_t count", ffi.header_text())
        self.assertIn("bool seek", ffi.header_text())

    def test_native_swift_calls_are_included_in_header_link_and_export_inventory(self):
        write(
            self.root / "ios/Runner/Scopes.swift",
            "func publish() { baka_directory_scope_register() }\n",
        )
        with self.assertRaisesRegex(ffi.IntegrationError, "no unmangled Rust"):
            ffi.check_sources(self.root)
        write(
            self.root / "rust/crates/baka-ffi/src/scopes.rs",
            '#[unsafe(no_mangle)]\npub unsafe extern "C" fn baka_directory_scope_register(url: *const c_void) -> i32 { 0 }\n',
        )
        self.assertEqual(
            ffi.check_sources(self.root, generate=True),
            ["baka_directory_scope_register", "baka_probe"],
        )
        self.assertIn("const void * url", ffi.header_text(self.root))
        self.assertIn(
            "baka_directory_scope_register", (self.root / ffi.SWIFT_TEST).read_text()
        )

    def test_new_dart_symbol_without_rust_definition_fails(self):
        write(
            self.root / "lib/ffi.dart",
            "final call = lib.lookupFunction<Void Function(), void Function()>('baka_new');",
        )
        with self.assertRaisesRegex(ffi.IntegrationError, "no unmangled Rust"):
            ffi.check_sources(self.root)

    def test_changed_rust_signature_requires_regeneration(self):
        rust = self.root / "rust/crates/baka-ffi/src/lib.rs"
        write(rust, rust.read_text().replace("*const c_char", "i64"))
        with self.assertRaisesRegex(ffi.IntegrationError, "inventory drift"):
            ffi.check_sources(self.root)
        ffi.check_sources(self.root, generate=True)
        self.assertIn("int64_t input", (self.root / ffi.HEADER).read_text())
        ffi.check_sources(self.root)

    def test_unmangled_marker_is_required(self):
        rust = self.root / "rust/crates/baka-ffi/src/lib.rs"
        write(rust, rust.read_text().replace("#[unsafe(no_mangle)]", ""))
        with self.assertRaisesRegex(ffi.IntegrationError, "no unmangled Rust"):
            ffi.check_sources(self.root)

    def test_unsupported_abi_type_fails_closed(self):
        with self.assertRaisesRegex(ffi.IntegrationError, "Review new Rust ABI type"):
            ffi.c_type("Vec<u8>")

    def test_duplicate_rust_export_is_rejected(self):
        source = (self.root / "rust/crates/baka-ffi/src/lib.rs").read_text()
        write(self.root / "rust/crates/baka-ffi/src/extra.rs", source)
        with self.assertRaisesRegex(ffi.IntegrationError, "Duplicate Rust ABI"):
            ffi.check_sources(self.root)

    def test_non_literal_lookup_needs_explicit_review(self):
        write(
            self.root / "lib/ffi.dart",
            "lib.lookupFunction<Void Function(), void Function()>(symbolName);",
        )
        with self.assertRaisesRegex(ffi.IntegrationError, "literal Baka FFI"):
            ffi.dart_symbols(self.root)

    def test_conditional_import_export_part_and_cycles_are_followed(self):
        write(
            self.root / "lib/main.dart",
            "import 'ffi.dart' if (dart.library.io) 'alternate.dart';\nexport 'package:baka_music/barrel.dart';\n",
        )
        write(self.root / "lib/alternate.dart", "part 'part.dart';\n")
        write(self.root / "lib/part.dart", "part of 'alternate.dart';\n")
        write(self.root / "lib/barrel.dart", "export 'main.dart';\n")
        self.assertEqual(len(ffi.production_dart_files(self.root)), 5)
        self.assertEqual(ffi.dart_symbols(self.root), ["baka_probe"])

    def test_archived_unreachable_code_stays_excluded(self):
        write(
            self.root / "lib/archived.dart",
            "final call = lib.lookupFunction<Void Function(), void Function()>('baka_lyric_scene_create');",
        )
        self.assertEqual(ffi.dart_symbols(self.root), ["baka_probe"])
        write(
            self.root / "lib/main.dart", "import 'ffi.dart';\nimport 'archived.dart';\n"
        )
        with self.assertRaisesRegex(ffi.IntegrationError, "Archived renderer"):
            ffi.dart_symbols(self.root)

    def test_import_outside_lib_is_rejected(self):
        write(self.root / "lib/main.dart", "import '../outside.dart';")
        with self.assertRaisesRegex(ffi.IntegrationError, "Invalid local Dart import"):
            ffi.production_dart_files(self.root)

    def test_swift_test_inventory_drift_is_rejected(self):
        path = self.root / ffi.SWIFT_TEST
        write(path, path.read_text().replace('"baka_probe",', '"baka_old",'))
        with self.assertRaisesRegex(ffi.IntegrationError, "inventory drift"):
            ffi.check_sources(self.root)


class LinkInspectionTests(unittest.TestCase):
    def test_nm_counts_definitions_not_diagnostics_or_undefined_symbols(self):
        output = "archive(foo.o):\n_baka_probe\n                 U _baka_missing\nwarning: _baka_missing\n"
        self.assertEqual(ffi.nm_symbols(output), {"baka_probe"})

    def test_dyld_export_trie_is_checked_separately_from_nm(self):
        output = "exports:\n    0x00003210  _baka_probe\n    0x00004000  _other\nwarning: _baka_missing\n"
        self.assertEqual(ffi.export_symbols(output), {"_baka_probe"})
        self.assertEqual(ffi.export_symbols("_baka_probe\n"), set())

    def test_missing_symbol_in_one_fat_slice_is_not_hidden_by_other_slice(self):
        def run(args):
            if "-archs" in args:
                return "arm64 x86_64"
            return "_baka_probe\n" if "arm64" in args else "_baka_other\n"

        with self.assertRaisesRegex(ffi.IntegrationError, r"x86_64.*missing ABI"):
            ffi.audit_archive(
                Path("sim.a"), ["arm64", "x86_64"], ["baka_probe"], run=run
            )

    def test_unexpected_architecture_and_renderer_symbols_fail(self):
        with self.assertRaisesRegex(ffi.IntegrationError, "expected"):
            ffi.audit_archive(
                Path("device.a"), ["arm64"], ["baka_probe"], run=lambda args: "x86_64"
            )
        with self.assertRaisesRegex(ffi.IntegrationError, "Archived renderer"):
            ffi.require_symbols(
                {"baka_probe", "baka_lyric_scene_create"}, ["baka_probe"], "fixture"
            )

    def test_app_gate_rejects_nlist_only_exports_and_bad_executable_paths(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "Runner.app"
            app.mkdir()
            info = app / "Info.plist"
            info.write_bytes(plistlib.dumps({"CFBundleExecutable": "Runner"}))

            def run(args):
                if "-archs" in args:
                    return "arm64"
                return "_baka_probe\n"

            with self.assertRaisesRegex(ffi.IntegrationError, "dyld exports"):
                ffi.audit_app(app, ["baka_probe"], run=run)
            for executable in ("../Runner", "/Runner", ".", "..", ""):
                with self.subTest(executable=executable):
                    info.write_bytes(plistlib.dumps({"CFBundleExecutable": executable}))
                    with self.assertRaisesRegex(
                        ffi.IntegrationError, "Invalid app executable"
                    ):
                        ffi.audit_app(app, ["baka_probe"], run=run)


class BuildPolicyTests(unittest.TestCase):
    def test_required_targets_and_optional_intel(self):
        self.assertEqual(build.build_targets(), [build.DEVICE, build.SIMULATOR])
        self.assertEqual(build.build_targets(True)[-1], build.INTEL_SIMULATOR)
        for target in build.build_targets(True):
            args = build.cargo_command(target)
            self.assertIn("--release", args)
            self.assertIn("--locked", args)
            self.assertIn("--no-default-features", args)
            self.assertNotIn("--features", args)
            self.assertEqual(args[args.index("--crate-type") + 1], "staticlib")

    def test_device_and_simulator_get_separate_sdk_and_compiler_environment(self):
        for target in build.build_targets(True):
            with self.subTest(target=target.triple):
                env = build.target_environment(
                    target,
                    Path("SDK path") / target.sdk,
                    "Xcode clang",
                    "Xcode ar",
                    "Xcode lib",
                    environ={
                        "PATH": "kept",
                        "SDKROOT": "MacOSX.sdk",
                        "CC_" + target.triple: "old",
                    },
                )
                self.assertEqual(env["SDKROOT"], str(Path("SDK path") / target.sdk))
                self.assertEqual(env["CC_" + target.triple], "Xcode clang")
                self.assertEqual(env["IPHONEOS_DEPLOYMENT_TARGET"], "15.0")
                self.assertEqual(env["PATH"], "kept")
                self.assertEqual(env["LIBCLANG_PATH"], "Xcode lib")

    def test_ambient_target_flags_are_rejected(self):
        for key in (
            "RUSTFLAGS",
            "CARGO_ENCODED_RUSTFLAGS",
            "CARGO_TARGET_AARCH64_APPLE_IOS_RUSTFLAGS",
            "CFLAGS",
            "CFLAGS_aarch64-apple-ios",
            "BINDGEN_EXTRA_CLANG_ARGS",
            "BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios_sim",
        ):
            with self.subTest(key=key), self.assertRaisesRegex(
                ffi.IntegrationError, re.escape(key)
            ):
                build.target_environment(
                    build.DEVICE, "sdk", "clang", "ar", "lib", environ={key: "override"}
                )

    def test_native_link_requirements_are_parsed_and_deduplicated(self):
        output = "note: native-static-libs: -lSystem -lc -lSystem -framework Security -framework CoreFoundation\n"
        self.assertEqual(
            build.native_libraries(output),
            {
                "libraries": ["System", "c"],
                "frameworks": ["CoreFoundation", "Security"],
            },
        )

    def test_new_or_incomplete_native_link_flags_fail_closed(self):
        for output in (
            "no note",
            "note: native-static-libs: -framework",
            "note: native-static-libs: -Wl,-flag",
            "note: native-static-libs: -l/path",
            "note: native-static-libs: -framework 'name with spaces'",
        ):
            with self.subTest(output=output), self.assertRaises(ffi.IntegrationError):
                build.native_libraries(output)

    def test_plan_has_no_external_commands_or_filesystem_writes(self):
        with patch(
            "ios_build.command_output", side_effect=AssertionError("external command")
        ), patch.object(
            build.sys, "argv", ["ios_build.py", "--plan", "--include-intel-simulator"]
        ), redirect_stdout(
            io.StringIO()
        ) as output:
            self.assertEqual(build.main(), 0)
        self.assertIn("x86_64-apple-ios", output.getvalue())
        self.assertIn("--no-codesign", output.getvalue())
        self.assertNotIn("package-ios-unsigned", output.getvalue())

    def test_non_mac_execution_stops_before_toolchain_or_artifact_changes(self):
        with patch.object(build.sys, "platform", "win32"):
            with self.assertRaisesRegex(ffi.IntegrationError, "requires macOS"):
                build.build(run=lambda *args, **kwargs: self.fail("external command"))

    def test_ios_only_bindgen_feature_and_no_renderer_default(self):
        manifest = tomllib.loads(
            (ffi.ROOT / "rust/crates/baka-plugin-host/Cargo.toml").read_text()
        )
        self.assertNotIn("bindgen", manifest["dependencies"]["rquickjs"]["features"])
        self.assertEqual(
            manifest["target"]['cfg(target_os = "ios")']["dependencies"]["rquickjs"][
                "features"
            ],
            ["bindgen"],
        )
        ffi_manifest = tomllib.loads(
            (ffi.ROOT / "rust/crates/baka-ffi/Cargo.toml").read_text()
        )
        self.assertEqual(ffi_manifest["features"]["default"], [])
        vendor = (ffi.ROOT / "rust/vendor/rquickjs-sys/build.rs").read_text()
        self.assertIn('if target_os == "ios"', vendor)
        self.assertIn("let compiler = builder.get_compiler();", vendor)
        self.assertIn(".detect_include_paths(!ios)", vendor)

    def test_pod_roots_only_production_symbols_and_preserves_other_exports(self):
        pod = (ffi.ROOT / "ios/Rust/BakaFfi.podspec").read_text()
        code = "\n".join(
            line for line in pod.splitlines() if not line.lstrip().startswith("#")
        )
        self.assertIn('"-Wl,-u,_#{name}"', code)
        self.assertNotIn("-all_load", code)
        self.assertNotIn("exported_symbols_list", code)
        self.assertIn("s.static_framework = true", code)
        self.assertIn("Digest::SHA256.file", code)
        self.assertIn("native.fetch('libraries')", code)
        self.assertEqual(
            (ffi.ROOT / "ios/Podfile").read_text().count("pod 'BakaFfi'"), 1
        )
        for mode in ("Debug", "Release"):
            self.assertIn(
                '#include "BakaFfi.xcconfig"',
                (ffi.ROOT / f"ios/Flutter/{mode}.xcconfig").read_text(),
            )
        self.assertIn(
            "STRIP_STYLE = non-global",
            (ffi.ROOT / "ios/Flutter/BakaFfi.xcconfig").read_text(),
        )


class FakeMac:
    """Deterministic synthetic CLI responses, not a compiler or Apple SDK."""

    def __init__(self, root, *, fail_target=None):
        self.root, self.fail_target, self.calls, self.arches = root, fail_target, [], {}
        self.toolchain = root / "synthetic Xcode/usr"
        self.rust_sysroot = root / "synthetic Rust"
        self.rust_nm = self.rust_sysroot / "lib/rustlib/aarch64-apple-darwin/bin/llvm-nm"
        write(self.rust_nm, "fixture")
        for filename in ("bin/clang", "bin/ar", "lib/libclang.dylib"):
            write(self.toolchain / filename, "fixture")
        for sdk in ("iphoneos", "iphonesimulator"):
            (root / "synthetic SDK" / sdk).mkdir(parents=True)

    def run(self, args, **kwargs):
        args = [str(a) for a in args]
        self.calls.append((args, kwargs))
        if args[:2] == ["rustc", "--version"]:
            return "rustc 1.100.0 (fixture)"
        if args == ["rustc", "--print", "sysroot"]:
            return str(self.rust_sysroot)
        if args == ["rustc", "--print", "host-tuple"]:
            return "aarch64-apple-darwin"
        if args[:3] == ["rustup", "component", "add"]:
            return ""
        if args[0] == str(self.rust_nm):
            if args[1:] == ["--version"]:
                return "Rust LLVM fixture"
            return "_baka_probe\n"
        if args == ["xcodebuild", "-version"]:
            return "Xcode fixture"
        if args in (["flutter", "--version"], ["pod", "--version"]):
            return "tool version fixture"
        if args == ["pod", "install"]:
            return "fixture pod installation"
        if args[:2] == ["rustup", "target"]:
            return ""
        if args[:2] == ["xcrun", "--sdk"]:
            if args[-1] == "--show-sdk-path":
                return str(self.root / "synthetic SDK" / args[2])
            if args[-1] == "--show-sdk-version":
                return "fixture"
            return str(self.toolchain / "bin" / args[-1])
        if args[:2] == ["cargo", "rustc"]:
            triple = args[args.index("--target") + 1]
            if self.fail_target == triple:
                raise ffi.IntegrationError("fixture compilation failure")
            self.assert_sdk(triple, kwargs["env"])
            path = self.root / "build/ios-rust/cargo" / triple / "release/libbaka_ffi.a"
            write(path, "synthetic archive")
            self.arches[str(path)] = (
                ["x86_64"] if triple.startswith("x86_64") else ["arm64"]
            )
            return "note: native-static-libs: -lSystem -liconv -framework Security\n"
        if args[:3] == ["xcrun", "lipo", "-archs"]:
            return " ".join(self.arches[args[-1]])
        if args[:3] == ["xcrun", "lipo", "-create"]:
            self.arches[args[-1]] = ["arm64", "x86_64"]
            write(Path(args[-1]), "synthetic fat archive")
            return ""
        if args[:2] == ["xcrun", "nm"]:
            return "_baka_probe\n"
        if args[:2] == ["xcodebuild", "-create-xcframework"]:
            output = Path(args[-1])
            libraries = [args[i + 1] for i, a in enumerate(args) if a == "-library"]
            available = []
            for index, library in enumerate(libraries):
                identifier = "device" if index == 0 else "simulator"
                binary = output / identifier / "libbaka_ffi.a"
                header = output / identifier / "Headers/baka_ffi.h"
                write(binary, "synthetic packaged archive")
                header.parent.mkdir()
                shutil.copyfile(self.root / ffi.HEADER, header)
                self.arches[str(binary)] = self.arches[library]
                entry = {
                    "LibraryIdentifier": identifier,
                    "LibraryPath": "libbaka_ffi.a",
                    "HeadersPath": "Headers",
                    "SupportedArchitectures": self.arches[library],
                    "SupportedPlatform": "ios",
                }
                if index:
                    entry["SupportedPlatformVariant"] = "simulator"
                available.append(entry)
            (output / "Info.plist").write_bytes(
                plistlib.dumps({"AvailableLibraries": available})
            )
            return ""
        if args[:3] == ["git", "rev-parse", "HEAD"]:
            return "synthetic-commit"
        if args[:2] == ["git", "status"]:
            return " M fixture"
        if args[:3] == ["flutter", "pub", "get"]:
            return "fixture dependencies"
        if args[:3] == ["flutter", "build", "ios"]:
            if "--config-only" in args:
                return "fixture Flutter configuration"
            app = self.root / "build/ios/iphoneos/Runner.app"
            write(app / "Runner", "synthetic Mach-O")
            (app / "Info.plist").write_bytes(
                plistlib.dumps({"CFBundleExecutable": "Runner"})
            )
            self.arches[str(app / "Runner")] = ["arm64"]
            return "fixture unsigned build"
        if args[:3] == ["xcrun", "dyld_info", "-exports"]:
            return "exports:\n0x00003000 _baka_probe\n"
        raise AssertionError(f"Unexpected synthetic command: {args}")

    def assert_sdk(self, triple, env):
        expected = "iphoneos" if triple == build.DEVICE.triple else "iphonesimulator"
        if Path(env["SDKROOT"]).name != expected:
            raise AssertionError("wrong SDK selected")


class BuildWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="ios-workflow-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        fixture(self.root)
        self.addCleanup(patch.stopall)
        patch.object(build.sys, "platform", "darwin").start()
        patch.dict(os.environ, {}, clear=True).start()

    def run_build(self, *, intel=False, rust_only=True, fake=None):
        fake = fake or FakeMac(self.root)
        with redirect_stdout(io.StringIO()):
            build.build(
                include_intel=intel, rust_only=rust_only, root=self.root, run=fake.run
            )
        return fake

    def test_complete_rust_workflow_publishes_only_after_both_slices_pass(self):
        fake = self.run_build()
        folder = self.root / "ios/Rust/Frameworks"
        metadata = json.loads((folder / "build.json").read_text())
        self.assertEqual(metadata["profile"], "release")
        self.assertFalse(metadata["rendererEnabled"])
        self.assertEqual(metadata["headerSha256"], build.sha256(self.root / ffi.HEADER))
        self.assertEqual(metadata["symbols"], ["baka_probe"])
        self.assertEqual(metadata["toolVersions"]["llvmNm"], "Rust LLVM fixture")
        self.assertEqual(
            set(metadata["archiveSha256"]),
            {build.DEVICE.triple, build.SIMULATOR.triple},
        )
        self.assertTrue(metadata["sourceDirty"])
        self.assertEqual(metadata["nativeLibraries"]["frameworks"], ["Security"])
        self.assertFalse(any(args[0] == "flutter" for args, _ in fake.calls))
        self.assertFalse(list((self.root / "ios/Rust").glob(".build-*")))
        inspections = [
            args for args, _ in fake.calls
            if args[0] == str(fake.rust_nm) and args[-1].endswith(".a")
        ]
        self.assertEqual(len(inspections), 4)
        self.assertTrue(all("--arch=arm64" in args for args in inspections))
        self.assertFalse(any(args[:2] == ["xcrun", "nm"] for args, _ in fake.calls))

    def test_missing_matching_rust_nm_stops_before_build_or_publish(self):
        fake = FakeMac(self.root)
        fake.rust_nm.unlink()
        with self.assertRaisesRegex(ffi.IntegrationError, "llvm-tools-preview"):
            self.run_build(fake=fake)
        self.assertFalse(any(args[:2] == ["cargo", "rustc"] for args, _ in fake.calls))
        self.assertFalse((self.root / "ios/Rust/Frameworks").exists())

    def test_optional_intel_combines_only_simulator_inputs(self):
        fake = self.run_build(intel=True)
        merge = next(
            args for args, _ in fake.calls if args[:3] == ["xcrun", "lipo", "-create"]
        )
        self.assertIn(build.SIMULATOR.triple, merge[3])
        self.assertIn(build.INTEL_SIMULATOR.triple, merge[4])
        final = self.root / "ios/Rust/Frameworks/BakaFfi.xcframework/Info.plist"
        info = plistlib.loads(final.read_bytes())
        self.assertEqual(
            info["AvailableLibraries"][0]["SupportedArchitectures"], ["arm64"]
        )
        self.assertEqual(
            info["AvailableLibraries"][1]["SupportedArchitectures"], ["arm64", "x86_64"]
        )

    def test_default_workflow_builds_unsigned_release_and_checks_dyld_exports(self):
        fake = self.run_build(rust_only=False)
        commands = [args for args, _ in fake.calls]
        self.assertIn(["flutter", "pub", "get", "--enforce-lockfile"], commands)
        self.assertIn(
            ["flutter", "build", "ios", "--release", "--no-codesign", "--no-pub"],
            commands,
        )
        config = [
            "flutter",
            "build",
            "ios",
            "--config-only",
            "--release",
            "--no-codesign",
            "--no-pub",
        ]
        self.assertLess(commands.index(config), commands.index(["pod", "install"]))
        self.assertLess(
            commands.index(["pod", "install"]),
            commands.index(
                ["flutter", "build", "ios", "--release", "--no-codesign", "--no-pub"]
            ),
        )
        self.assertEqual(commands[-1][:3], ["xcrun", "dyld_info", "-exports"])
        receipt = json.loads((self.root / build.APP_RECEIPT).read_text())
        self.assertEqual(receipt["profile"], "release")
        self.assertFalse(receipt["codeSigning"])
        self.assertEqual(
            receipt["appBundleSha256"],
            build.bundle_sha256(self.root / "build/ios/iphoneos/Runner.app"),
        )
        self.assertEqual(
            receipt["rustBuildSha256"],
            build.sha256(self.root / "ios/Rust/Frameworks/build.json"),
        )

    def test_failed_second_slice_preserves_previous_published_artifacts_and_log(self):
        destination = self.root / "ios/Rust/Frameworks"
        write(destination / "build.json", json.dumps({"generatedBy": build.GENERATOR}))
        write(destination / "keep", "previous build")
        fake = FakeMac(self.root, fail_target=build.SIMULATOR.triple)
        with self.assertRaisesRegex(
            ffi.IntegrationError, "fixture compilation failure"
        ):
            self.run_build(fake=fake)
        self.assertEqual((destination / "keep").read_text(), "previous build")
        self.assertIn(
            "fixture compilation failure",
            (
                self.root / f"build/ios-rust/logs/{build.SIMULATOR.triple}.log"
            ).read_text(),
        )

    def test_unknown_existing_output_is_not_overwritten(self):
        destination = self.root / "ios/Rust/Frameworks"
        write(destination / "user-file", "keep")
        with self.assertRaisesRegex(
            ffi.IntegrationError, "not a recognized generated artifact"
        ):
            self.run_build()
        self.assertEqual((destination / "user-file").read_text(), "keep")

    def test_known_previous_output_is_replaced_after_validation(self):
        destination = self.root / "ios/Rust/Frameworks"
        write(destination / "build.json", json.dumps({"generatedBy": build.GENERATOR}))
        write(destination / "old", "previous build")
        self.run_build()
        self.assertFalse((destination / "old").exists())
        self.assertTrue((destination / "BakaFfi.xcframework").is_dir())

    def test_publish_rejects_external_staging_path_and_rolls_back_failed_rename(self):
        with self.assertRaisesRegex(ffi.IntegrationError, "Staged Frameworks"):
            build.publish_frameworks(self.root / "outside", root=self.root)
        destination = self.root / "ios/Rust/Frameworks"
        write(destination / "build.json", json.dumps({"generatedBy": build.GENERATOR}))
        write(destination / "keep", "previous build")
        staged = self.root / "ios/Rust/.build-test/Frameworks"
        staged.mkdir(parents=True)
        staged = staged.resolve()
        original = Path.rename

        def rename(path, target):
            if path == staged:
                raise OSError("fixture failed rename")
            return original(path, target)

        with patch.object(Path, "rename", rename), self.assertRaisesRegex(
            OSError, "failed rename"
        ):
            build.publish_frameworks(staged, root=self.root)
        self.assertEqual((destination / "keep").read_text(), "previous build")

    def test_local_dependency_override_stops_before_tools(self):
        write(self.root / "pubspec_overrides.yaml", "fixture")
        with self.assertRaisesRegex(ffi.IntegrationError, "pubspec_overrides"):
            build.build(
                root=self.root,
                run=lambda *args, **kwargs: self.fail("external command"),
            )

    def test_xcframework_missing_or_wrong_platform_slice_is_rejected(self):
        self.run_build()
        framework = self.root / "ios/Rust/Frameworks/BakaFfi.xcframework"
        path = framework / "Info.plist"
        original = plistlib.loads(path.read_bytes())
        for mutation in (
            "missing",
            "wrong-platform",
            "duplicate",
            "wrong-arch",
            "path-traversal",
        ):
            info = json.loads(json.dumps(original))
            libraries = info["AvailableLibraries"]
            if mutation == "missing":
                libraries.pop()
            elif mutation == "wrong-platform":
                libraries[1]["SupportedPlatform"] = "macos"
            elif mutation == "duplicate":
                libraries[1].pop("SupportedPlatformVariant")
            elif mutation == "wrong-arch":
                libraries[1]["SupportedArchitectures"] = ["x86_64"]
            else:
                libraries[1]["LibraryIdentifier"] = "../../outside"
            path.write_bytes(plistlib.dumps(info))
            with self.subTest(mutation=mutation), self.assertRaises(
                ffi.IntegrationError
            ):
                build.validate_xcframework(
                    framework,
                    False,
                    ["baka_probe"],
                    root=self.root,
                    run=lambda args: "arm64" if "-archs" in args else "_baka_probe",
                )


if __name__ == "__main__":
    unittest.main()
