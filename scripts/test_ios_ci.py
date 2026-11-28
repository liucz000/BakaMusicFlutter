"""Static workflow contracts; use actionlint separately for YAML/Actions syntax."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IosCiTests(unittest.TestCase):
    def setUp(self):
        self.workflow = (ROOT / ".github/workflows/ios-unsigned.yml").read_text(
            encoding="utf-8"
        )

    def test_manual_draft_upload_without_apple_signing_secrets_or_publication(self):
        self.assertIn("  workflow_dispatch:", self.workflow)
        self.assertNotRegex(
            self.workflow,
            r"(?m)^  (?:push|pull_request|pull_request_target|release|schedule):",
        )
        self.assertIn("permissions:\n  contents: write", self.workflow)
        self.assertIn("persist-credentials: false", self.workflow)
        for forbidden in (
            "secrets.",
            "security import",
            "-exportArchive",
            "gh release",
            "macos-latest",
        ):
            self.assertNotIn(forbidden, self.workflow)
        self.assertIn("publish_mobile.py upload --platform ios", self.workflow)
        self.assertNotIn("publish_mobile.py finalize", self.workflow)

    def test_actions_and_flutter_are_immutable_and_runner_is_macos(self):
        actions = re.findall(r"uses:\s*(\S+)", self.workflow)
        for action in actions:
            if action.startswith('./'):
                continue
            self.assertRegex(
                action,
                r"^actions/(checkout|setup-python|upload-artifact|cache(?:/restore|/save)?)@[0-9a-f]{40}$",
            )
        self.assertIn("runs-on: macos-15", self.workflow)
        self.assertIn(
            "DEVELOPER_DIR: /Applications/Xcode_26.3.app/Contents/Developer",
            self.workflow,
        )
        self.assertIn("timeout-minutes: 120", self.workflow)
        flutter = (ROOT / '.github/actions/setup-flutter/action.yml').read_text()
        self.assertIn("FLUTTER_VERSION: '3.50.1'", flutter)
        self.assertIn(
            "FLUTTER_REVISION: ae9b586f34a8443573f82ef57c3bf914a908cbf7",
            flutter,
        )
        self.assertIn(
            'test "$(git -C "$sdk" rev-parse HEAD)" = "$FLUTTER_REVISION"',
            flutter,
        )
        self.assertIn("rust/rust-toolchain.toml", self.workflow)

    def test_flutter_requirements_and_cache_keys_match_the_pinned_sdk(self):
        flutter = (ROOT / '.github/actions/setup-flutter/action.yml').read_text(
            encoding="utf-8"
        )
        version = re.search(r"FLUTTER_VERSION: '([^']+)'", flutter).group(1)
        revision = re.search(r"FLUTTER_REVISION: ([0-9a-f]{40})", flutter).group(1)
        pubspec = (ROOT / 'pubspec.yaml').read_text(encoding="utf-8")
        lock = (ROOT / 'pubspec.lock').read_text(encoding="utf-8")
        readme = (ROOT / 'README.md').read_text(encoding="utf-8")
        sdk_tests = (ROOT / 'test/flutter_build_sdk_test.dart').read_text(
            encoding="utf-8"
        )
        dart = re.search(r"(?m)^  sdk: \^([0-9.]+)$", pubspec).group(1)

        self.assertEqual(dart, '3.14.0')
        self.assertIn(f"  flutter: '>={version}'", pubspec)
        self.assertIn(f'  dart: ">={dart} <4.0.0"', lock)
        self.assertIn(f'  flutter: ">={version}"', lock)
        self.assertIn(f'Flutter-{version}-', readme)
        self.assertIn(f'Flutter **{version}**, including Dart **{dart}**', readme)
        self.assertIn(f"createSdk('current sdk', '{version}', '{dart}')", sdk_tests)
        self.assertIn(f"sdk: ^{dart}\\n  flutter: '>={version}'", sdk_tests)
        self.assertIn(
            'key: flutter-v1-${{ runner.os }}-${{ runner.arch }}-'
            '${{ inputs.platform }}-' + revision,
            flutter,
        )
        pub_prefix = 'pub-v1-${{ runner.os }}-${{ runner.arch }}-' + revision[:10]
        self.assertIn('key: ' + pub_prefix + "-${{ hashFiles('pubspec.lock') }}", flutter)
        self.assertIn('restore-keys: ' + pub_prefix + '-', flutter)

    def test_checks_precede_build_and_packaging_precedes_ipa_upload(self):
        positions = [
            self.workflow.index(text)
            for text in (
                "python3 -m unittest discover",
                "flutter pub get --enforce-lockfile",
                "flutter analyze --no-pub",
                "flutter test --no-pub",
                "bash scripts/build-ios.sh",
                "bash scripts/package-ios-unsigned.sh",
                "name: Upload unsigned IPA directly to the draft GitHub Release",
            )
        ]
        self.assertEqual(positions, sorted(positions))
        for workflow in (self.workflow, (ROOT / '.github/workflows/android-release.yml').read_text()):
            self.assertIn("flutter analyze --no-pub --no-fatal-infos lib test", workflow)
            self.assertNotIn("--no-fatal-warnings", workflow)
        upload = self.workflow.split("name: Upload unsigned IPA directly", 1)[
            1
        ].split("name: Save Cargo progress", 1)[0]
        self.assertNotIn("always()", upload)
        self.assertNotIn("continue-on-error", upload)
        self.assertIn("publish_mobile.py upload --platform ios", upload)
        diagnostics = self.workflow.split("name: Keep private build diagnostics", 1)[1]
        self.assertIn("if: always()", diagnostics)
        self.assertIn("continue-on-error: true", diagnostics)

    def test_diagnostics_keep_actual_versions_and_locks_not_entire_checkout(self):
        for text in (
            "xcodebuild -version",
            "pod --version",
            "build/ios-rust/app-build.json",
            "ios/Rust/Frameworks/build.json",
            "ios/Podfile.lock",
            "ios/**/Package.resolved",
        ):
            self.assertIn(text, self.workflow)
        self.assertNotIn("include-hidden-files: true", self.workflow)
        self.assertNotRegex(self.workflow, r"(?m)^\s+path: (?:\.|\*\*)\s*$")


if __name__ == "__main__":
    unittest.main()
