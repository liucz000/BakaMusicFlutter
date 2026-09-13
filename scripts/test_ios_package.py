"""Host-only package regression fixtures; no Apple tools or real IPA builds."""

from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import plistlib
import stat
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import ios_build as build
import ios_ffi as ffi
import ios_package as package
from test_ios_build import fixture, write


class FakeAppleTools:
    def __init__(self):
        self.calls = []
        self.arches = {}
        self.platforms = {}
        self.minimums = {}
        self.commit = "synthetic-commit"
        self.nm = "_baka_probe\n"
        self.exports = "exports:\n0x00003000 _baka_probe\n"

    def run(self, args, **kwargs):
        args = [str(arg) for arg in args]
        self.calls.append(args)
        if args == ["git", "rev-parse", "HEAD"]:
            return self.commit
        name = Path(args[-1]).name
        if args[:3] == ["xcrun", "lipo", "-archs"]:
            return self.arches.get(name, "arm64")
        if args[:2] == ["xcrun", "nm"]:
            return self.nm
        if args[:3] == ["xcrun", "dyld_info", "-exports"]:
            return self.exports
        if args[:3] == ["xcrun", "vtool", "-show-build"]:
            return (
                "Load command 8\n cmd LC_BUILD_VERSION\n"
                f" platform {self.platforms.get(name, 'IOS')}\n"
                f" minos {self.minimums.get(name, '15.0')}\n sdk 26.0\n"
                " ntools 1\n tool LD\n version 1230.1.3\n"
            )
        raise AssertionError(f"Unexpected synthetic command: {args}")


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="ios-package-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        fixture(self.root)
        self.app = self.root / package.DEFAULT_APP
        self.output = self.root / package.DEFAULT_OUTPUT
        self.metadata_path = self.root / "ios/Rust/Frameworks/build.json"
        self.info = {
            "CFBundleExecutable": "Runner",
            "CFBundlePackageType": "APPL",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "DTPlatformName": "iphoneos",
            "CFBundleIdentifier": "cc.baka.music",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "1",
            "MinimumOSVersion": "15.0",
        }
        for name in (
            "Runner",
            "Frameworks/App.framework/App",
            "Frameworks/Flutter.framework/Flutter",
        ):
            path = self.app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"\xcf\xfa\xed\xfeSYNTHETIC-MACHO-ONLY")
            path.chmod(0o755)
        (self.app / "Info.plist").write_bytes(plistlib.dumps(self.info))
        write(self.app / "assets/歌曲.txt", "Unicode fixture")
        self.metadata = {
            "schema": 1,
            "generatedBy": build.GENERATOR,
            "profile": "release",
            "minimumIos": "15.0",
            "rendererEnabled": False,
            "symbols": ["baka_probe"],
            "headerSha256": build.sha256(self.root / ffi.HEADER),
            "sourceCommit": "synthetic-commit",
            "sourceDirty": False,
            "toolVersions": {"xcode": "synthetic version"},
        }
        write(self.metadata_path, json.dumps(self.metadata))
        self.refresh_receipt()
        self.tools = FakeAppleTools()
        platform = patch.object(package.sys, "platform", "darwin")
        platform.start()
        self.addCleanup(platform.stop)

    def refresh_receipt(self):
        build.write_app_receipt(self.app, root=self.root)

    def run_package(self, **kwargs):
        return package.package(root=self.root, run=self.tools.run, **kwargs)

    def test_packages_payload_checksum_provenance_without_touching_source(self):
        before = build.bundle_sha256(self.app)
        ipa = self.run_package()
        self.assertEqual(ipa.name, "BakaMusic-0.1.0+1-unsigned.ipa")
        self.assertEqual(build.bundle_sha256(self.app), before)
        self.assertEqual(
            {file.name for file in self.output.iterdir()},
            {ipa.name, "SHA256SUMS", "manifest.json", "README.txt"},
        )
        manifest = json.loads((self.output / "manifest.json").read_text())
        self.assertTrue(manifest["requiresUserSigning"])
        self.assertFalse(manifest["deviceTested"])
        self.assertEqual(manifest["sourceCommit"], "synthetic-commit")
        self.assertEqual(manifest["sha256"], build.sha256(ipa))
        self.assertEqual(
            (self.output / "SHA256SUMS").read_text(),
            f"{build.sha256(ipa)}  {ipa.name}\n",
        )
        with zipfile.ZipFile(ipa) as archive:
            self.assertIsNone(archive.testzip())
            self.assertTrue(
                all(
                    name.startswith("Payload/Runner.app/")
                    for name in archive.namelist()
                )
            )
            self.assertEqual(
                archive.read("Payload/Runner.app/assets/歌曲.txt"), b"Unicode fixture"
            )
            entry = archive.getinfo("Payload/Runner.app/Runner")
            self.assertEqual(entry.create_system, 3)
            self.assertTrue(stat.S_ISREG(entry.external_attr >> 16))
            self.assertEqual(
                stat.S_IMODE(entry.external_attr >> 16),
                stat.S_IMODE((self.app / "Runner").stat().st_mode),
            )
        audited = [
            args[-1]
            for args in self.tools.calls
            if args[:3] == ["xcrun", "vtool", "-show-build"]
        ]
        self.assertEqual(
            {Path(name).name for name in audited}, {"Runner", "App", "Flutter"}
        )
        self.assertFalse(list(self.output.parent.glob(".ios-package-*")))

    def test_repeat_package_replaces_only_owned_output_and_is_deterministic(self):
        ipa = self.run_package()
        first = ipa.read_bytes()
        (self.output / "old-package-file").write_text("previous generated output")
        self.assertEqual(self.run_package().read_bytes(), first)
        self.assertFalse((self.output / "old-package-file").exists())

    def test_small_entries_use_standard_zip_for_signing_tool_compatibility(self):
        ipa = self.run_package()
        with zipfile.ZipFile(ipa) as archive:
            for entry in archive.infolist():
                self.assertLess(entry.extract_version, zipfile.ZIP64_VERSION)

    def test_large_entries_still_enable_zip64_when_needed(self):
        # Exercise size-based ZIP64 selection without a multi-gigabyte fixture.
        with patch.object(zipfile, "ZIP64_LIMIT", 128):
            ipa = self.run_package()
        with zipfile.ZipFile(ipa) as archive:
            entry = archive.getinfo("Payload/Runner.app/Info.plist")
            self.assertEqual(entry.extract_version, zipfile.ZIP64_VERSION)
            self.assertEqual(
                archive.read(entry), (self.app / "Info.plist").read_bytes()
            )

    def test_invalid_plist_platform_version_and_executable_are_rejected(self):
        for key, value in (
            ("CFBundleSupportedPlatforms", ["iPhoneSimulator"]),
            ("DTPlatformName", "iphonesimulator"),
            ("CFBundlePackageType", "FMWK"),
            ("CFBundleShortVersionString", "../outside"),
            ("CFBundleVersion", "$(FLUTTER_BUILD_NUMBER)"),
            ("MinimumOSVersion", "14.0"),
            ("MinimumOSVersion", 15),
            ("CFBundleIdentifier", "$(PRODUCT_BUNDLE_IDENTIFIER)"),
            ("CFBundleExecutable", "../Runner"),
            ("CFBundleExecutable", r"..\Runner"),
            ("CFBundleExecutable", 9),
        ):
            with self.subTest(key=key, value=value):
                (self.app / "Info.plist").write_bytes(
                    plistlib.dumps({**self.info, key: value})
                )
                with self.assertRaises(ffi.IntegrationError):
                    self.run_package()
                self.assertFalse(self.output.exists())

    def test_debug_kernel_extensions_and_signing_material_are_rejected(self):
        for relative in (
            "Frameworks/App.framework/flutter_assets/kernel_blob.bin",
            "PlugIns/Widget.appex/Info.plist",
            "embedded.mobileprovision",
            "private.p8",
            "private.p12",
            "private.key",
            "private.keystore",
            "_CodeSignature/CodeResources",
        ):
            with self.subTest(relative=relative):
                path = self.app / relative
                write(path, "fixture")
                with self.assertRaises(ffi.IntegrationError):
                    self.run_package()
                path.unlink()
                # Empty extension/signature directories must also be rejected.
                if ".appex/" in relative:
                    path.parent.rmdir()
                if relative.startswith("_CodeSignature/"):
                    path.parent.rmdir()
                self.assertFalse(self.output.exists())

    def test_missing_or_non_macho_aot_binary_is_rejected(self):
        binary = self.app / "Frameworks/App.framework/App"
        binary.unlink()
        with self.assertRaisesRegex(ffi.IntegrationError, "Missing app/AOT"):
            self.run_package()
        binary.write_bytes(b"not an AOT binary")
        with self.assertRaisesRegex(ffi.IntegrationError, "must be Mach-O"):
            self.run_package()

    def test_nested_simulator_or_other_platform_is_rejected_even_for_arm64(self):
        for platform in ("IOSSIMULATOR", "MACOS", "MACCATALYST", "7", "UNKNOWN"):
            with self.subTest(platform=platform):
                self.tools.platforms["Flutter"] = platform
                with self.assertRaisesRegex(
                    ffi.IntegrationError, "device Mach-O platform"
                ):
                    self.run_package()
                self.assertFalse(self.output.exists())

    def test_each_framework_architecture_and_minimum_os_are_checked(self):
        for arch in ("x86_64", "arm64 x86_64", "arm64e"):
            with self.subTest(arch=arch):
                self.tools.arches["App"] = arch
                with self.assertRaisesRegex(ffi.IntegrationError, "Only arm64"):
                    self.run_package()
        self.tools.arches.clear()
        self.tools.minimums["App"] = "16.0"
        with self.assertRaisesRegex(ffi.IntegrationError, "minimum OS exceeds"):
            self.run_package()

    def test_missing_ffi_definition_or_export_stops_packaging(self):
        self.tools.nm = "_other\n"
        with self.assertRaisesRegex(ffi.IntegrationError, "missing ABI"):
            self.run_package()
        self.tools.nm = "_baka_probe\n"
        self.tools.exports = "_baka_probe\n"
        with self.assertRaisesRegex(ffi.IntegrationError, "dyld exports"):
            self.run_package()

    def test_receipt_is_required_and_must_describe_unsigned_release(self):
        receipt_path = self.root / build.APP_RECEIPT
        receipt = json.loads(receipt_path.read_text())
        for key, value in (
            ("profile", "debug"),
            ("codeSigning", True),
            ("generatedBy", "other"),
            ("schema", 2),
        ):
            with self.subTest(key=key):
                receipt_path.write_text(json.dumps({**receipt, key: value}))
                with self.assertRaisesRegex(ffi.IntegrationError, "Stale or changed"):
                    self.run_package()
        receipt_path.unlink()
        with self.assertRaises(FileNotFoundError):
            self.run_package()

    def test_changed_app_metadata_or_resource_invalidates_receipt(self):
        for relative in ("Runner", "Info.plist", "assets/歌曲.txt"):
            with self.subTest(relative=relative):
                path = self.app / relative
                original = path.read_bytes()
                if relative == "Info.plist":
                    path.write_bytes(
                        plistlib.dumps({**self.info, "CFBundleVersion": "2"})
                    )
                else:
                    path.write_bytes(original + b"changed")
                with self.assertRaisesRegex(ffi.IntegrationError, "Stale or changed"):
                    self.run_package()
                path.write_bytes(original)

    def test_changed_rust_provenance_abi_and_commit_are_rejected(self):
        for key, value in (
            ("rendererEnabled", True),
            ("profile", "debug"),
            ("headerSha256", "wrong"),
            ("symbols", ["other"]),
        ):
            with self.subTest(key=key):
                self.metadata_path.write_text(json.dumps({**self.metadata, key: value}))
                self.refresh_receipt()
                with self.assertRaisesRegex(ffi.IntegrationError, "Stale or changed"):
                    self.run_package()
        self.metadata_path.write_text(json.dumps(self.metadata))
        self.refresh_receipt()
        self.tools.commit = "different-checkout"
        with self.assertRaisesRegex(ffi.IntegrationError, "commit differs"):
            self.run_package()

    def test_bad_metadata_does_not_replace_a_previous_package(self):
        ipa = self.run_package()
        previous = ipa.read_bytes()
        self.metadata_path.write_text(
            json.dumps({**self.metadata, "sourceDirty": True})
        )
        with self.assertRaisesRegex(ffi.IntegrationError, "Stale or changed"):
            self.run_package()
        self.assertEqual(ipa.read_bytes(), previous)

    def test_app_changed_during_zip_keeps_previous_output(self):
        ipa = self.run_package()
        previous = ipa.read_bytes()
        write_ipa = package.write_ipa

        def mutate(app, files, output):
            write_ipa(app, files, output)
            write(app / "assets/歌曲.txt", "changed during packaging")

        with patch.object(package, "write_ipa", mutate):
            with self.assertRaisesRegex(
                ffi.IntegrationError, "App changed while packaging"
            ):
                self.run_package()
        self.assertEqual(ipa.read_bytes(), previous)
        self.assertFalse(list(self.output.parent.glob(".ios-package-*")))

    def test_failed_publish_rolls_back_previous_package(self):
        ipa = self.run_package()
        previous = ipa.read_bytes()
        rename = Path.rename

        def fail_staged_rename(path, destination):
            if path.name == "package" and Path(destination) == self.output:
                raise OSError("synthetic rename failure")
            return rename(path, destination)

        with patch.object(Path, "rename", fail_staged_rename):
            with self.assertRaisesRegex(OSError, "synthetic rename failure"):
                self.run_package()
        self.assertEqual(ipa.read_bytes(), previous)
        self.assertFalse(list(self.output.parent.glob(".ios-package-*")))

    def test_unrecognized_output_is_preserved(self):
        write(self.output / "keep.txt", "user data")
        with self.assertRaisesRegex(ffi.IntegrationError, "not a recognized"):
            self.run_package()
        self.assertEqual((self.output / "keep.txt").read_text(), "user data")
        self.assertEqual(len(list(self.output.iterdir())), 1)

    def test_failed_rollback_retains_recoverable_previous_package(self):
        ipa = self.run_package()
        previous = ipa.read_bytes()
        rename = Path.rename

        def fail_new_and_restore(path, destination):
            if (
                path.name in ("package", "previous")
                and Path(destination) == self.output
            ):
                raise OSError("synthetic destination unavailable")
            return rename(path, destination)

        with patch.object(Path, "rename", fail_new_and_restore):
            with self.assertRaisesRegex(
                package.PackageRollbackError, "staging has been retained"
            ):
                self.run_package()
        retained = list(self.output.parent.glob(".ios-package-*/previous"))
        self.assertEqual(len(retained), 1)
        self.assertEqual((retained[0] / ipa.name).read_bytes(), previous)

    def test_output_and_staging_stay_inside_build_and_outside_the_app(self):
        for output in (
            self.root,
            self.root / "build",
            self.root.parent / "outside",
            self.app / "package",
            self.app.parent,
        ):
            with self.subTest(output=output):
                with self.assertRaises(ffi.IntegrationError):
                    self.run_package(output=output)
        outside = self.root / "elsewhere/package"
        outside.mkdir(parents=True)
        with self.assertRaises(ffi.IntegrationError):
            package.publish(outside, self.output, root=self.root)

    def create_symlink(self, target, link):
        try:
            link.symlink_to(target)
        except OSError as error:
            self.skipTest(f"Host symlink creation not available: {error}")

    def test_contained_relative_symlink_is_preserved_in_zip(self):
        link = self.app / "assets/link.txt"
        self.create_symlink("歌曲.txt", link)
        self.refresh_receipt()
        ipa = self.run_package()
        with zipfile.ZipFile(ipa) as archive:
            entry = archive.getinfo("Payload/Runner.app/assets/link.txt")
            self.assertTrue(stat.S_ISLNK(entry.external_attr >> 16))
            self.assertEqual(archive.read(entry), "歌曲.txt".encode("utf-8"))

    def test_external_and_broken_symlinks_are_rejected(self):
        outside = self.root / "outside.txt"
        outside.write_text("untouched")
        link = self.app / "external.txt"
        self.create_symlink(os.path.relpath(outside, self.app), link)
        with self.assertRaisesRegex(ffi.IntegrationError, "Symlink leaves"):
            self.run_package()
        link.unlink()
        self.create_symlink("missing.txt", link)
        with self.assertRaisesRegex(ffi.IntegrationError, "Symlink leaves"):
            self.run_package()
        self.assertEqual(outside.read_text(), "untouched")

    def test_symlink_output_is_rejected_before_writes(self):
        outside = self.root / "outside"
        outside.mkdir()
        try:
            self.output.symlink_to(outside, target_is_directory=True)
        except OSError as error:
            self.skipTest(f"Host symlink creation not available: {error}")
        with self.assertRaisesRegex(ffi.IntegrationError, "inside repository build"):
            self.run_package()
        self.assertFalse(list(outside.iterdir()))


class PackagePolicyTests(unittest.TestCase):
    def test_linker_tool_version_is_distinct_from_minimum_ios(self):
        def run(args):
            if "-archs" in args:
                return "arm64"
            return (
                "Runner:\nLoad command 10\n"
                "      cmd LC_BUILD_VERSION\n"
                "  cmdsize 32\n"
                " platform IOS\n"
                "    minos 15.0\n"
                "      sdk 26.3\n"
                "   ntools 1\n"
                "     tool LD\n"
                "  version 1230.1.3\n"
            )

        package.audit_device_binary(Path("Runner"), "15.0", run=run)

    def test_legacy_device_load_command_and_version_validation(self):
        def run(args):
            if "-archs" in args:
                return "arm64"
            return " cmd LC_VERSION_MIN_IPHONEOS\n version 13.0\n sdk 18.0\n"

        package.audit_device_binary(Path("Flutter"), "15.0", run=run)
        for output in (
            "",
            " cmd LC_VERSION_MIN_MACOSX\n version 15.0\n",
            " platform IOS\n minos unknown\n",
        ):
            with self.subTest(output=output):
                with self.assertRaises(ffi.IntegrationError):
                    package.audit_device_binary(
                        Path("Flutter"),
                        "15.0",
                        run=lambda args: "arm64" if "-archs" in args else output,
                    )

    def test_non_mac_execution_stops_without_tools_or_artifacts(self):
        with patch.object(package.sys, "platform", "win32"):
            with self.assertRaisesRegex(ffi.IntegrationError, "requires macOS"):
                package.package(run=lambda *args, **kwargs: self.fail("external tool"))

    def test_plan_has_no_tools_or_writes(self):
        with patch.object(
            package.sys, "argv", ["ios_package.py", "--plan"]
        ), patch.object(
            package, "package", side_effect=AssertionError("packaging")
        ), redirect_stdout(
            io.StringIO()
        ) as output:
            self.assertEqual(package.main(), 0)
        self.assertIn("Payload/Runner.app/", output.getvalue())
        self.assertIn("Plan only", output.getvalue())


if __name__ == "__main__":
    unittest.main()
