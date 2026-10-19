"""Regression coverage for version triggers, signing and cache isolation."""
import base64
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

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


class ReleaseTests(unittest.TestCase):
    def make_inputs(self, root):
        import hashlib
        for platform, suffixes in {
            'android': ['arm64-v8a-release.apk', 'x86_64-release.apk'],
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
            self.assertEqual(len(assets), 4)
            self.assertEqual(len((root / 'assets/SHA256SUMS').read_text().splitlines()), 3)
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


if __name__ == '__main__':
    unittest.main()
