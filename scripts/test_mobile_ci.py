"""Regression coverage for version triggers, signing and cache isolation."""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import ci_mobile as ci


class VersionTests(unittest.TestCase):
    def test_version_only_main_gate(self):
        self.assertTrue(ci.version_gate('push', 'refs/heads/main', '1.2.3+2', '1.2.3+1'))
        self.assertFalse(ci.version_gate('push', 'refs/heads/main', '1.2.3+1', '1.2.3+1'))
        self.assertFalse(ci.version_gate('push', 'refs/heads/feature', '1.2.3+2', '1.2.3+1'))
        self.assertTrue(ci.version_gate('push', 'refs/heads/main', '1.2.3+1'))

    def test_tags_match_exact_version_or_without_build(self):
        for tag in ('v1.2.3', 'v1.2.3+4'):
            self.assertTrue(ci.version_gate('push', 'refs/tags/' + tag, '1.2.3+4'))
        for tag in ('v1.2.4', 'v1.2.3+5', 'version1.2.3'):
            with self.assertRaises(ValueError):
                ci.version_gate('push', 'refs/tags/' + tag, '1.2.3+4')

    def test_manual_and_non_push_events(self):
        self.assertTrue(ci.version_gate('workflow_dispatch', 'refs/heads/main', '1.2.3'))
        self.assertFalse(ci.version_gate('pull_request', 'refs/heads/main', '1.2.3'))

    def test_pubspec_version_parsing(self):
        self.assertEqual(ci.read_version('name: app\nversion: 1.2.3-beta.1+4 # test\n'), '1.2.3-beta.1+4')
        for text in ('version: 1.2', 'version: 1.2.3+0', 'version: 01.2.3', 'name: app'):
            with self.assertRaises(ValueError):
                ci.read_version(text)


class SigningTests(unittest.TestCase):
    def test_no_secrets_means_unsigned_and_partial_configuration_fails(self):
        self.assertIsNone(ci.signing_values({}))
        for key in ci.SIGNING:
            with self.assertRaises(ValueError):
                ci.signing_values({key: 'present'})

    def test_invalid_base64_fails(self):
        values = dict.fromkeys(ci.SIGNING, 'present')
        values[ci.SIGNING[0]] = '!!invalid!!'
        with self.assertRaises(ValueError):
            ci.signing_values(values)

    def test_keystore_stays_in_runner_temp_and_cleanup(self):
        with tempfile.TemporaryDirectory() as temp:
            values = dict.fromkeys(ci.SIGNING, 'secret')
            values.update(RUNNER_TEMP=temp, GITHUB_ENV=str(Path(temp)/'env'), GITHUB_OUTPUT=str(Path(temp)/'output'))
            values[ci.SIGNING[0]] = base64.b64encode(b'keystore').decode()
            with patch.dict(os.environ, values, clear=True):
                ci.signing()
                path = Path(temp)/'baka-signing/release.jks'
                self.assertEqual(path.read_bytes(), b'keystore')
                self.assertIn(str(path), (Path(temp)/'env').read_text())
                self.assertNotIn('secret', (Path(temp)/'output').read_text())
                ci.signing(clean=True)
                self.assertFalse(path.exists())
                ci.signing(clean=True)


class CacheTests(unittest.TestCase):
    def test_xcode_and_slice_changes_invalidate_native_cache(self):
        def fingerprint(xcode, intel):
            with patch.object(ci, 'command', side_effect=lambda args, **kw: xcode if args[0] == 'xcodebuild' else 'same'), patch.object(ci, 'output') as output:
                ci.cache_identity('ios', intel)
                return output.call_args.args[0]['fingerprint']
        self.assertEqual(fingerprint('26.3', False), fingerprint('26.3', False))
        self.assertNotEqual(fingerprint('26.3', False), fingerprint('27.0', False))
        self.assertNotEqual(fingerprint('26.3', False), fingerprint('26.3', True))

    def test_external_actions_are_pinned(self):
        import re
        files = list((ci.ROOT/'.github/workflows').glob('*.yml')) + list((ci.ROOT/'.github/actions').glob('*/action.yml'))
        for file in files:
            for action in re.findall(r'uses:\s*(\S+)', file.read_text()):
                if not action.startswith('./'):
                    self.assertRegex(action, r'@[0-9a-f]{40}$')


class NativeLibraryCacheTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.sources = ["rust/Cargo.toml", "rust/vendor/quickjs.c",
                        "rust/crates/plugin/runtime.js", "scripts/build-release.ps1"]
        for name in self.sources:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
        tracked = patch.object(ci, "command", return_value="\0".join(self.sources) + "\0")
        self.command = tracked.start()
        self.addCleanup(tracked.stop)
        self.toolchain = "a" * 24
        for abi, machine in ci.NATIVE_LIBRARIES.items():
            data = bytearray(64)
            data[:7] = b"\x7fELF" + bytes((1 if abi == "armeabi-v7a" else 2, 1, 1))
            data[18:20] = machine.to_bytes(2, "little")
            path = self.library(abi)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)

    def library(self, abi="arm64-v8a"):
        return self.root / f"android/app/src/main/jniLibs/{abi}/libbaka_ffi.so"

    def record(self):
        ci.native_cache("record", self.toolchain, self.root)

    def verify(self):
        ci.native_cache("verify", self.toolchain, self.root)

    def test_ui_only_changes_reuse_both_verified_libraries(self):
        self.record()
        (self.root / "lib").mkdir()
        (self.root / "lib/ui.dart").write_text("new UI")
        self.verify()
        self.assertIn("rust", self.command.call_args.args[0])
        self.assertIn(".github/workflows/android-release.yml", self.command.call_args.args[0])

    def test_each_native_input_change_invalidates_cache(self):
        for name in self.sources:
            with self.subTest(name=name):
                self.record()
                path = self.root / name
                original = path.read_bytes()
                path.write_bytes(original + b"changed")
                with self.assertRaisesRegex(ValueError, "checksum changed"):
                    self.verify()
                path.write_bytes(original)

    def test_added_and_deleted_sources_invalidate_cache(self):
        self.record()
        new = self.root / "rust/new.rs"
        new.write_bytes(b"new source")
        self.command.return_value = "\0".join(self.sources + ["rust/new.rs"])
        with self.assertRaises(ValueError):
            self.verify()
        self.command.return_value = "\0".join(self.sources[:-1])
        with self.assertRaises(ValueError):
            self.verify()

    def test_toolchain_and_binary_changes_invalidate_cache(self):
        self.record()
        with self.assertRaises(ValueError):
            ci.native_cache("verify", "b" * 24, self.root)
        self.library().write_bytes(self.library().read_bytes() + b"corrupted")
        with self.assertRaises(ValueError):
            self.verify()

    def test_wrong_elf_class_is_rejected_for_each_arm_abi(self):
        for abi in ci.NATIVE_LIBRARIES:
            with self.subTest(abi=abi):
                path = self.library(abi)
                original = path.read_bytes()
                data = bytearray(original)
                data[4] = 2 if data[4] == 1 else 1
                path.write_bytes(data)
                with self.assertRaisesRegex(ValueError, "invalid " + abi):
                    self.record()
                path.write_bytes(original)

    def test_missing_wrong_arch_and_truncated_libraries_are_rejected(self):
        self.record()
        self.library().write_bytes(self.library("armeabi-v7a").read_bytes())
        with self.assertRaisesRegex(ValueError, "invalid arm64"):
            self.verify()
        self.library().write_bytes(b"\x7fELF")
        with self.assertRaises(ValueError):
            self.verify()
        self.library().unlink()
        with self.assertRaises(OSError):
            self.verify()


@unittest.skipUnless(shutil.which('pwsh'), 'PowerShell 7 is required')
class AndroidReleaseBuildTests(unittest.TestCase):
    def test_variants_archive_distinct_packages_and_symbols_and_restore_environment(self):
        script = (ci.ROOT / 'scripts/build-release.ps1').read_text(encoding='utf-8-sig')
        section = script[script.index('$commonFlutterArguments ='):script.index('$packages = Get-ChildItem')]
        harness = r'''
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProjectRoot = $env:TEST_BUILD_ROOT
$releaseRoot = Join-Path $ProjectRoot 'release'
$FlutterCommand = 'mock-flutter'
$version = '1.2.3+4'
$DisableDartObfuscation = $false
$IncludeTextureCompatibility = $env:TEST_TEXTURE -eq 'true'
$env:ORG_GRADLE_PROJECT_bakaMainRenderMode = 'original-mode'
$script:builds = @()
function Invoke-Checked {
    param($Program, [string[]]$Arguments, $WorkingDirectory)
    $mode = $env:ORG_GRADLE_PROJECT_bakaMainRenderMode
    $platforms = $Arguments[$Arguments.IndexOf('--target-platform') + 1]
    $script:builds += @{mode = $mode; platforms = $platforms}
    $output = Join-Path $ProjectRoot 'build/app/outputs/flutter-apk'
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    $abis = if ($platforms -eq 'android-arm64') { @('arm64-v8a') } else { @('arm64-v8a', 'armeabi-v7a') }
    foreach ($abi in $abis) {
        $apk = Join-Path $output "app-$abi-release.apk"
        if (Test-Path -LiteralPath $apk) { Remove-Item -LiteralPath $apk }
        $zip = [System.IO.Compression.ZipFile]::Open($apk, 'Create')
        try {
            $entry = $zip.CreateEntry("lib/$abi/libbaka_ffi.so")
            $writer = [System.IO.StreamWriter]::new($entry.Open())
            try { $writer.Write($mode) } finally { $writer.Dispose() }
        } finally { $zip.Dispose() }
    }
    $dart = $Arguments[$Arguments.IndexOf('--split-debug-info') + 1]
    Set-Content -LiteralPath (Join-Path $dart 'app.symbols') -Value $mode
    foreach ($directory in @('mapping/release', 'native-debug-symbols/release')) {
        $symbols = Join-Path $ProjectRoot "build/app/outputs/$directory"
        New-Item -ItemType Directory -Path $symbols -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $symbols 'proof.txt') -Value $mode
    }
}
'''
        finish = r'''
@{builds = @($script:builds); restored = $env:ORG_GRADLE_PROJECT_bakaMainRenderMode} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $ProjectRoot 'result.json')
'''
        for include_texture in (False, True):
            with self.subTest(include_texture=include_texture), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                test_script = root / 'build-test.ps1'
                test_script.write_text(harness + section + finish, encoding='utf-8')
                env = dict(os.environ, TEST_BUILD_ROOT=temp, TEST_TEXTURE=str(include_texture).lower())
                result = subprocess.run(['pwsh', '-NoProfile', '-File', str(test_script)],
                                        env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                result = json.loads((root / 'result.json').read_text(encoding='utf-8-sig'))
                expected = [{'mode': 'surface', 'platforms': 'android-arm,android-arm64'}]
                if include_texture:
                    expected.append({'mode': 'texture', 'platforms': 'android-arm64'})
                self.assertEqual(result['builds'], expected)
                self.assertEqual(result['restored'], 'original-mode')
                packages = list((root / 'release/packages').glob('*.apk'))
                self.assertEqual(len(packages), 3 if include_texture else 2)
                for package in packages:
                    mode = 'texture' if '-texture-' in package.name else 'surface'
                    abi = 'armeabi-v7a' if 'armeabi-v7a' in package.name else 'arm64-v8a'
                    with zipfile.ZipFile(package) as apk:
                        self.assertEqual(apk.namelist(), [f'lib/{abi}/libbaka_ffi.so'])
                        self.assertEqual(apk.read(apk.namelist()[0]), mode.encode())
                for variant in expected:
                    mode = variant['mode']
                    for relative in (f'dart-symbols/{mode}/app.symbols',
                                     f'symbols/{mode}/r8/proof.txt',
                                     f'symbols/{mode}/android-native/proof.txt'):
                        self.assertEqual((root / 'release' / relative).read_text().strip(), mode)


class ReleaseTests(unittest.TestCase):
    def make_inputs(self, root):
        import hashlib
        for platform, suffixes in {
            'android': ['arm64-v8a-release.apk', 'armeabi-v7a-release.apk',
                        'arm64-v8a-texture-release.apk'],
            'ios': ['unsigned.ipa'],
        }.items():
            folder = root / platform / 'nested'
            folder.mkdir(parents=True)
            lines = []
            for suffix in suffixes:
                name = f'BakaMusic-1.2.3+4-{suffix}'
                (folder / name).write_bytes(name.encode())
                lines.append(f'{hashlib.sha256(name.encode()).hexdigest()}  {name}\n')
            (folder / 'SHA256SUMS').write_text(''.join(lines))

    def test_exact_assets_and_combined_checksums(self):
        import publish_mobile as release
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            self.make_inputs(root / 'input')
            assets = release.prepare_assets(root / 'input', root / 'assets', '1.2.3+4')
            self.assertEqual(len(assets), 5)
            self.assertEqual(len((root / 'assets/SHA256SUMS').read_text().splitlines()), 4)
            self.assertIn(root / 'assets/BakaMusic-1.2.3+4-arm64-v8a-texture-release.apk', assets)
            self.assertTrue(all(p.parent == root / 'assets' for p in assets))

    def test_missing_extra_duplicate_and_corrupted_packages_fail_before_staging(self):
        import publish_mobile as release
        for case in ('missing', 'extra', 'duplicate', 'corrupted', 'bad-checksum'):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                self.make_inputs(root / 'input')
                apk = next((root / 'input/android').rglob('*.apk'))
                if case == 'missing':
                    apk.unlink()
                elif case == 'extra':
                    (apk.parent / 'app.aab').write_bytes(b'extra')
                elif case == 'duplicate':
                    (root / 'input/android' / apk.name).write_bytes(apk.read_bytes())
                elif case == 'corrupted':
                    apk.write_bytes(b'corrupted')
                else:
                    (apk.parent / 'SHA256SUMS').write_text('invalid')
                with self.assertRaises(ValueError):
                    release.prepare_assets(root / 'input', root / 'assets', '1.2.3+4')
                self.assertFalse((root / 'assets').exists())

    def test_old_x86_release_package_is_rejected(self):
        import publish_mobile as release
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            self.make_inputs(root / 'input')
            apk = next((root / 'input/android').rglob('*armeabi-v7a-release.apk'))
            apk.rename(apk.with_name(apk.name.replace('armeabi-v7a', 'x86_64')))
            with self.assertRaisesRegex(ValueError, "Unexpected android package set"):
                release.prepare_assets(root / 'input', root / 'assets', '1.2.3+4')
            self.assertFalse((root / 'assets').exists())

    def test_release_draft_upload_publish_order_and_prerelease(self):
        import publish_mobile as release
        from subprocess import CompletedProcess
        for ref, version, prerelease in (
            ('refs/heads/main', '1.2.3+4', 'false'),
            ('refs/tags/v1.2.3-beta+4', '1.2.3-beta+4', 'true'),
        ):
            calls = []
            def run(args, **kwargs):
                calls.append(args)
                code = 1 if args[:3] in (['git', 'rev-parse', '--verify'], ['gh', 'release', 'view']) else 0
                return CompletedProcess(args, code, stdout='')
            with patch.dict(os.environ, GITHUB_SHA='a' * 40, GITHUB_REF=ref):
                release.publish([Path('test.apk')], version, run=run)
            self.assertEqual([c[2] for c in calls[1:]], ['view', 'create', 'upload', 'edit'])
            self.assertIn('--draft', calls[2])
            self.assertIn(f'--prerelease={prerelease}', calls[-1])

    def test_upload_failure_does_not_publish_draft(self):
        import publish_mobile as release
        from subprocess import CalledProcessError, CompletedProcess
        calls = []
        def run(args, **kwargs):
            calls.append(args)
            if args[:3] == ['gh', 'release', 'upload']:
                raise CalledProcessError(1, args)
            return CompletedProcess(args, 1 if args[0] == 'git' or args[2] == 'view' else 0, stdout='')
        with patch.dict(os.environ, GITHUB_SHA='a' * 40, GITHUB_REF='refs/heads/main'):
            with self.assertRaises(CalledProcessError):
                release.publish([Path('test.apk')], '1.2.3+4', run=run)
        self.assertFalse(any(c[:3] == ['gh', 'release', 'edit'] for c in calls))

    def test_existing_release_is_updated_and_wrong_commit_is_rejected(self):
        import publish_mobile as release
        from unittest.mock import Mock
        from subprocess import CompletedProcess
        with patch.dict(os.environ, GITHUB_SHA='a' * 40, GITHUB_REF='refs/tags/v1.2.3'):
            run = Mock(return_value=CompletedProcess([], 0, stdout='b' * 40))
            with self.assertRaises(ValueError):
                release.publish([], '1.2.3+4', run=run)
            self.assertEqual(run.call_count, 1)
            run = Mock(return_value=CompletedProcess([], 0, stdout='a' * 40))
            release.publish([Path('test.apk')], '1.2.3+4', run=run)
            self.assertEqual([c.args[0][2] for c in run.call_args_list[1:]], ['view', 'upload', 'edit'])


class ReleaseHandoffTests(unittest.TestCase):
    def setUp(self):
        import publish_mobile as release
        from subprocess import CompletedProcess
        import json
        self.release = release
        self.completed = CompletedProcess
        self.json = json
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.version = '1.2.3+4'
        self.env = {
            'GITHUB_SHA': 'a' * 40, 'GITHUB_REF': 'refs/heads/main',
            'GITHUB_RUN_ID': '123', 'GITHUB_RUN_ATTEMPT': '2',
            'ANDROID_SIGNED': 'true',
        }
        env = patch.dict(os.environ, self.env, clear=True)
        env.start()
        self.addCleanup(env.stop)
        root = patch.object(release, 'ROOT', self.root)
        root.start()
        self.addCleanup(root.stop)
        self.calls = []
        self.stored = {}
        self.draft = None

    def run_gh(self, args, **kwargs):
        from subprocess import CalledProcessError
        self.calls.append(args)
        code, stdout = 0, ''
        if args[:3] == ['git', 'rev-parse', '--verify']:
            code = 1
        elif args[:3] == ['gh', 'release', 'view']:
            if args[3] == 'ci-mobile-123' and self.draft:
                stdout = self.json.dumps(self.draft)
            else:
                code = 1
        elif args[:3] == ['gh', 'release', 'create'] and args[3] == 'ci-mobile-123':
            self.draft = {'isDraft': True, 'targetCommitish': self.env['GITHUB_SHA']}
        elif args[:3] == ['gh', 'release', 'upload']:
            for value in args[4:-1]:
                path = Path(value)
                self.stored[(args[3], path.name)] = path.read_bytes()
        elif args[:3] == ['gh', 'release', 'download']:
            folder = Path(args[args.index('--dir') + 1])
            for i, arg in enumerate(args):
                if arg == '--pattern':
                    name = args[i + 1]
                    data = self.stored.get((args[3], name))
                    if data is None:
                        raise CalledProcessError(1, args)
                    (folder / name).write_bytes(data)
        if code and kwargs.get('check'):
            raise CalledProcessError(code, args)
        return self.completed(args, code, stdout=stdout)

    def build_and_upload(self, platform, *, upload=True):
        import hashlib
        if platform == 'android':
            folder = self.root / 'artifacts/release/build/packages'
        else:
            folder = self.root / 'build/ios-unsigned'
        folder.mkdir(parents=True)
        lines = []
        for template in self.release.EXPECTED[platform]:
            name = template.format(version=self.version)
            (folder / name).write_bytes(name.encode())
            lines.append(f'{hashlib.sha256(name.encode()).hexdigest()}  {name}\n')
        (folder / 'SHA256SUMS').write_text(''.join(lines))
        # Neither manifest/user instructions nor adjacent symbols are public assets.
        private = folder.parent / 'symbols'
        private.mkdir(exist_ok=True)
        (private / 'private-symbols').write_bytes(b'private')
        if platform == 'ios':
            (folder / 'manifest.json').write_text('{"private": true}')
        if upload:
            self.release.upload_platform(platform, self.version, run=self.run_gh)
        return folder

    def test_round_trip_keeps_private_files_out_and_verifies_before_publication(self):
        self.build_and_upload('android')
        self.build_and_upload('ios')
        self.assertFalse(any(c[:3] == ['gh', 'release', 'edit'] for c in self.calls))
        self.assertEqual(len(self.stored), 8)  # 4 packages, 2 sums, 2 receipts
        self.assertFalse(any('private' in name or name == 'manifest.json'
                             for _, name in self.stored))
        self.release.finalize_release(self.version, run=self.run_gh)
        final = {name for tag, name in self.stored if tag == 'v1.2.3+4'}
        self.assertEqual(len(final), 7)  # public packages, combined sums, receipts
        self.assertIn(f'BakaMusic-{self.version}-arm64-v8a-texture-release.apk', final)
        self.assertIn('SHA256SUMS', final)
        self.assertEqual(self.calls[-2][2], 'edit')
        self.assertEqual(self.calls[-1], ['gh', 'release', 'delete', 'ci-mobile-123', '--yes'])

    def test_failed_job_rerun_can_reuse_successful_platform_from_same_run(self):
        with patch.dict(os.environ, GITHUB_RUN_ATTEMPT='1'):
            self.build_and_upload('android')
        self.build_and_upload('ios')
        self.release.finalize_release(self.version, run=self.run_gh)
        self.assertTrue(any(c[:3] == ['gh', 'release', 'edit'] for c in self.calls))

    def test_wrong_source_run_version_future_attempt_or_corruption_blocks_publication(self):
        for field, value in [('sha', 'b' * 40), ('run_id', '999'),
                             ('version', '9.9.9'), ('platform', 'android'),
                             ('run_attempt', '3'), ('run_attempt', 2), ('package', b'bad')]:
            with self.subTest(field=field, value=value), tempfile.TemporaryDirectory() as temp:
                with patch.object(self.release, 'ROOT', Path(temp)):
                    original = self.root
                    self.root = Path(temp)
                    self.build_and_upload('android')
                    self.build_and_upload('ios')
                    if field == 'package':
                        name = f'BakaMusic-{self.version}-unsigned.ipa'
                        self.stored[('ci-mobile-123', name)] = value
                    else:
                        key = ('ci-mobile-123', 'ios-build.json')
                        receipt = self.json.loads(self.stored[key])
                        receipt[field] = value
                        self.stored[key] = self.json.dumps(receipt).encode()
                    start = len(self.calls)
                    with self.assertRaises(ValueError):
                        self.release.finalize_release(self.version, run=self.run_gh)
                    self.assertFalse(any(c[:3] in (['gh', 'release', 'upload'],
                                                   ['gh', 'release', 'edit'],
                                                   ['gh', 'release', 'delete'])
                                         for c in self.calls[start:]))
                    self.root = original

    def test_missing_platform_blocks_publication(self):
        from subprocess import CalledProcessError
        self.build_and_upload('android')
        with self.assertRaises(CalledProcessError):
            self.release.finalize_release(self.version, run=self.run_gh)
        self.assertFalse(any(c[:3] == ['gh', 'release', 'edit'] for c in self.calls))

    def test_missing_or_corrupt_texture_blocks_android_handoff(self):
        folder = self.build_and_upload('android', upload=False)
        texture = folder / f'BakaMusic-{self.version}-arm64-v8a-texture-release.apk'
        original = texture.read_bytes()
        for missing in (True, False):
            with self.subTest(missing=missing):
                if missing:
                    texture.unlink()
                else:
                    texture.write_bytes(b'corrupt')
                with self.assertRaises(ValueError):
                    self.release.upload_platform('android', self.version, run=self.run_gh)
                self.assertFalse((self.root / 'artifacts/publish/android').exists())
                self.assertEqual(self.calls, [])
                texture.write_bytes(original)

    def test_missing_texture_blocks_final_publication(self):
        from subprocess import CalledProcessError
        self.build_and_upload('android')
        self.build_and_upload('ios')
        name = f'BakaMusic-{self.version}-arm64-v8a-texture-release.apk'
        del self.stored[('ci-mobile-123', name)]
        start = len(self.calls)
        with self.assertRaises(CalledProcessError):
            self.release.finalize_release(self.version, run=self.run_gh)
        self.assertFalse(any(c[:3] in (['gh', 'release', 'upload'],
                                       ['gh', 'release', 'edit'],
                                       ['gh', 'release', 'delete'])
                             for c in self.calls[start:]))

    def test_corrupt_texture_blocks_final_publication(self):
        self.build_and_upload('android')
        self.build_and_upload('ios')
        name = f'BakaMusic-{self.version}-arm64-v8a-texture-release.apk'
        self.stored[('ci-mobile-123', name)] = b'corrupt'
        start = len(self.calls)
        with self.assertRaisesRegex(ValueError, 'Checksum mismatch'):
            self.release.finalize_release(self.version, run=self.run_gh)
        self.assertFalse((self.root / 'artifacts/publish/assets').exists())
        self.assertFalse(any(c[:3] in (['gh', 'release', 'upload'],
                                       ['gh', 'release', 'edit'],
                                       ['gh', 'release', 'delete'])
                             for c in self.calls[start:]))

    def test_staging_creation_race_rechecks_draft_and_source(self):
        from subprocess import CalledProcessError
        def race(args, **kwargs):
            result = self.run_gh(args, **kwargs)
            if args[:3] == ['gh', 'release', 'create']:
                raise CalledProcessError(1, args)
            return result
        self.assertEqual(self.release.ensure_staging_release(run=race), 'ci-mobile-123')
        self.draft['isDraft'] = False
        with self.assertRaises(ValueError):
            self.release.ensure_staging_release(run=self.run_gh)
        self.draft.update(isDraft=True, targetCommitish='b' * 40)
        with self.assertRaises(ValueError):
            self.release.ensure_staging_release(run=self.run_gh)

    def test_corrupt_platform_is_rejected_before_remote_upload(self):
        ReleaseTests.make_inputs(self, self.root / 'input')
        ipa = next((self.root / 'input/ios').rglob('*.ipa'))
        ipa.write_bytes(b'corrupt')
        with self.assertRaises(ValueError):
            self.release.prepare_platform_assets(
                self.root / 'input/ios', 'ios', self.version, self.root / 'stage')
        self.assertFalse((self.root / 'stage').exists())


if __name__ == '__main__':
    unittest.main()
