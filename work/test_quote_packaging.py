"""Verify quote previews stay outside the signed update path."""

from pathlib import Path
import plistlib
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
import warnings
from zipfile import ZipFile

from quote_packaging import (APP_INFO, LOCAL_QUOTES, PREVIEW_QUOTE_ID, PREVIEW_QUOTE_KEY,
                             PUBLIC_QUOTES, QUOTE_RESOURCE, quote_source, require_public_quotes,
                             verify_archived_quotes)


class QuotePackagingTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.public = b'["published"]'
        self.local = b'["unreviewed"]'
        self.app = self.root / 'Pebble Wallpaper.app'
        self.resource = self.app / QUOTE_RESOURCE
        self.resource.parent.mkdir(parents=True)
        self.metadata = {'CFBundleIdentifier': 'app.painted-pebble.wallpaper'}

    def test_package_uses_public_quotes_until_preview_is_requested(self):
        (self.root / PUBLIC_QUOTES).write_bytes(self.public)
        with self.assertRaisesRegex(ValueError, 'Missing pet-quotes.local.json'):
            quote_source(self.root, preview=True)
        (self.root / LOCAL_QUOTES).write_bytes(self.local)
        self.assertEqual(quote_source(self.root, preview=False).read_bytes(), self.public)
        self.assertEqual(quote_source(self.root, preview=True).read_bytes(), self.local)

    def test_release_requires_matching_public_corpus_and_nonpreview_identity(self):
        with self.assertRaisesRegex(ValueError, 'app quote corpus must match'):
            require_public_quotes(self.app, self.metadata, self.public)
        self.resource.write_bytes(self.local)
        with self.assertRaisesRegex(ValueError, 'app quote corpus must match'):
            require_public_quotes(self.app, self.metadata, self.public)
        self.resource.write_bytes(self.public)
        require_public_quotes(self.app, self.metadata, self.public)
        for metadata in (dict(self.metadata, **{PREVIEW_QUOTE_KEY: True}),
                         {'CFBundleIdentifier': PREVIEW_QUOTE_ID}):
            with self.assertRaisesRegex(ValueError, 'local quote preview'):
                require_public_quotes(self.app, metadata, self.public)

    def test_release_cli_rejects_corpus_before_accessing_keychain(self):
        self.resource.write_bytes(self.local)
        metadata = dict(self.metadata, SUFeedURL='https://example.com/appcast.xml',
                        SUPublicEDKey='placeholder', SURequireSignedFeed=True,
                        CFBundleShortVersionString='1.38.3', CFBundleVersion='76')
        (self.app / APP_INFO).write_bytes(plistlib.dumps(metadata))
        release = Path(__file__).with_name('release_update.py')
        destination = self.root / 'output'
        result = subprocess.run([sys.executable, str(release), str(self.app), str(destination)],
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 2)
        self.assertIn('app quote corpus must match', result.stderr)
        self.assertFalse(destination.exists())

    def test_staged_archive_must_contain_one_matching_plist_and_public_corpus(self):
        info = plistlib.dumps(self.metadata)
        archive = self.root / 'app.zip'

        def write_archive(plist, quotes, *, duplicate=False):
            with ZipFile(archive, 'w') as bundle:
                bundle.writestr(f'{self.app.name}/{APP_INFO}', plist)
                if quotes is not None:
                    bundle.writestr(f'{self.app.name}/{QUOTE_RESOURCE}', quotes)
                if duplicate:
                    with warnings.catch_warnings():
                        warnings.filterwarnings('ignore', 'Duplicate name:', UserWarning)
                        bundle.writestr(f'{self.app.name}/{QUOTE_RESOURCE}', quotes)

        write_archive(info, self.public)
        verify_archived_quotes(archive, self.app.name, info, self.public)
        for bad_info, quotes, duplicate in ((info, self.local, False), (info, None, False),
                                            (info + b' ', self.public, False), (info, self.public, True)):
            with self.subTest(quotes=quotes, duplicate=duplicate, plist_matches=(bad_info == info)):
                write_archive(bad_info, quotes, duplicate=duplicate)
                with self.assertRaisesRegex(ValueError, 'staged update archive does not match'):
                    verify_archived_quotes(archive, self.app.name, info, self.public)


if __name__ == '__main__':
    unittest.main()
