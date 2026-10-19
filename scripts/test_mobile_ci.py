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


if __name__ == '__main__':
    unittest.main()
