from hashlib import sha256
from io import BytesIO
from pathlib import Path
import stat
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZipInfo

from verify_release import (APP_NAME, Release, parse_feed, verify_bundle_matches_archive,
                            verify_candidate, verify_previous_build, verify_published)


current = Release('example/pebble', 'https://github.com/example/pebble/releases/latest/download/appcast.xml',
                  'test-key', '1.38.3', '76')


def appcast(release, archive_url=None):
    url = archive_url or release.asset_url(release.zip_name)
    signed = (f'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
              f'<channel><item><sparkle:version>{release.build}</sparkle:version>'
              f'<sparkle:shortVersionString>{release.version}</sparkle:shortVersionString>'
              f'<enclosure url="{url}" length="8" sparkle:edSignature="fake-archive-signature"/>'
              f'</item></channel></rss>').encode()
    return signed + f'<!-- sparkle-signatures:\nedSignature: fake\nlength: {len(signed)}\n-->\n'.encode()


class VerifyReleaseTests(unittest.TestCase):
    def test_feed_requires_expected_build_and_immutable_archive_url(self):
        signed, signature, length, archive_signature = parse_feed(appcast(current), current)
        self.assertTrue(signed.endswith(b'</rss>'))
        self.assertEqual((signature, length, archive_signature), ('fake', 8, 'fake-archive-signature'))
        with self.assertRaisesRegex(ValueError, 'immutable ZIP URL'):
            parse_feed(appcast(current, current.feed), current)
        with self.assertRaisesRegex(ValueError, 'version and Build'):
            parse_feed(appcast(current).replace(b'>76<', b'>75<'), current)

    def test_feed_and_archive_length_checks(self):
        feed = appcast(current)
        with self.assertRaisesRegex(ValueError, 'signed appcast trailer'):
            parse_feed(feed + b'unexpected suffix', current)
        with self.assertRaisesRegex(ValueError, 'ZIP length'):
            verify_candidate(current, feed, b'short')

    def test_candidate_build_must_exceed_signed_latest_build(self):
        with patch('verify_release.latest_release', return_value={'tag_name': current.tag}), \
             patch('verify_release.read_public', return_value=appcast(current)), \
             patch('verify_release.verify_signatures') as verify:
            with self.assertRaisesRegex(ValueError, 'must exceed published Build 76'):
                verify_previous_build(current)
            verify.assert_called_once()

    def test_dmg_requires_same_files_and_symlinks_as_signed_archive(self):
        def archive(executable, link_target, metadata=b''):
            data = BytesIO()
            with ZipFile(data, 'w') as bundle:
                bundle.writestr(f'{APP_NAME}/Contents/MacOS/Pebble', executable)
                link = ZipInfo(f'{APP_NAME}/Contents/MacOS/current')
                link.create_system = 3
                link.external_attr = (stat.S_IFLNK | 0o755) << 16
                bundle.writestr(link, link_target)
                if metadata:
                    bundle.writestr(f'{APP_NAME}/Contents/MacOS/._Pebble', metadata)
            return data.getvalue()

        with TemporaryDirectory() as directory:
            app = Path(directory) / APP_NAME
            binaries = app / 'Contents/MacOS'
            binaries.mkdir(parents=True)
            executable = binaries / 'Pebble'
            executable.write_bytes(b'build 76')
            (binaries / 'current').symlink_to('Pebble')
            signed = archive(b'build 76', 'Pebble')
            verify_bundle_matches_archive(app, signed)
            verify_bundle_matches_archive(app, archive(b'build 76', 'Pebble',
                                                        bytes.fromhex('0005160700020000')))
            with self.assertRaisesRegex(ValueError, r'Unexpected ZIP bundle entry: Contents/MacOS/\._Pebble'):
                verify_bundle_matches_archive(app, archive(b'build 76', 'Pebble', b'ordinary file'))
            with self.assertRaisesRegex(ValueError, 'differ: Contents/MacOS/current'):
                verify_bundle_matches_archive(app, archive(b'build 76', 'old'))
            executable.write_bytes(b'old build')
            with self.assertRaisesRegex(ValueError, 'differ: Contents/MacOS/Pebble'):
                verify_bundle_matches_archive(app, signed)
            executable.write_bytes(b'build 76')
            (binaries / 'local-preview').write_text('extra file')
            with self.assertRaisesRegex(ValueError, 'missing from ZIP: Contents/MacOS/local-preview'):
                verify_bundle_matches_archive(app, signed)

    def test_public_latest_requires_matching_asset_bytes(self):
        assets = {'appcast.xml': appcast(current), current.zip_name: b'zipbytes', current.dmg_name: b'dmg'}
        metadata = [{'name': name, 'state': 'uploaded', 'browser_download_url': current.asset_url(name),
                     'digest': 'sha256:' + sha256(data).hexdigest(), 'size': len(data)}
                    for name, data in assets.items()]
        with patch('verify_release.latest_release', return_value={'tag_name': current.tag, 'assets': metadata}), \
             patch('verify_release.read_public', side_effect=lambda url, **_: assets[url.rsplit('/', 1)[-1]]), \
             patch('verify_release.verify_candidate') as verify, \
             patch('verify_release.verify_disk_image') as image:
            verify_published(current)
            verify.assert_called_once_with(current, assets['appcast.xml'], assets[current.zip_name])
            image.assert_called_once()
            assets[current.dmg_name] = b'bad'
            with self.assertRaisesRegex(ValueError, 'size or SHA256'):
                verify_published(current)


if __name__ == '__main__':
    unittest.main()
