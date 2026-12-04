"""Check signed Pebble release assets offline and against the public GitHub release."""

import argparse
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import subprocess
from tempfile import TemporaryDirectory
from urllib.error import URLError
from urllib.request import Request, urlopen
from xml.etree import ElementTree as ET
from zipfile import BadZipFile, ZipFile


WORK = Path(__file__).resolve().parent
SPARKLE = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
FEED_SIGNATURE = re.compile(
    rb'<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\s*\Z'
)
VERSION = r'[0-9]+(?:\.[0-9]+){1,2}'
BUILD = r'[1-9][0-9]*'
MAX_ASSET_SIZE = 128 * 1024 * 1024
APP_NAME = 'Pebble Wallpaper.app'
APPLEDOUBLE_HEADER = bytes.fromhex('0005160700020000')


@dataclass(frozen=True)
class Release:
    repo: str
    feed: str
    key: str
    version: str
    build: str

    @property
    def tag(self):
        return f'v{self.version}-{self.build}'

    @property
    def zip_name(self):
        return f'Pebble-Wallpaper-{self.version}-{self.build}.zip'

    @property
    def dmg_name(self):
        return f'Pebble-Wallpaper-Installer-{self.version}-{self.build}.dmg'

    def asset_url(self, name):
        return f'https://github.com/{self.repo}/releases/download/{self.tag}/{name}'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_config(path):
    config = json.loads(path.read_text())
    feed = config['feed']
    match = re.fullmatch(r'https://github\.com/([\w.-]+/[\w.-]+)/releases/latest/download/appcast\.xml', feed)
    require(match, 'The update feed must be a GitHub Releases Latest appcast')
    release = Release(match[1], feed, config['public_key'], config['version'], str(config['build']))
    require(re.fullmatch(VERSION, release.version) and re.fullmatch(BUILD, release.build),
            'Invalid release version or Build')
    return release


def read_public(url, max_size=MAX_ASSET_SIZE):
    request = Request(url, headers={'User-Agent': 'Pebble-Release-Verification',
                                    'Cache-Control': 'no-cache'})
    with urlopen(request, timeout=45) as response:
        require(response.url.startswith('https://'), f'Insecure asset redirect: {url}')
        data = response.read(max_size + 1)
    require(0 < len(data) <= max_size, f'Unexpected asset size: {url}')
    return data


def verify_signatures(key, files):
    with TemporaryDirectory(prefix='pebble-verify-release-') as directory:
        arguments = ['swift', str(WORK / 'verify_release_signatures.swift'), key]
        for filename, data, signature in files:
            path = Path(directory) / filename
            path.write_bytes(data)
            arguments.extend([str(path), signature])
        subprocess.run(arguments, check=True, timeout=90)


def parse_feed(data, release):
    match = FEED_SIGNATURE.search(data)
    require(match and int(match[2]) == match.start(), 'Missing or invalid signed appcast trailer')
    signed = data[:match.start()]
    root = ET.fromstring(signed)
    entries = root.findall('./channel/item')
    require(len(entries) == 1, 'Appcast must contain a single full release')
    entry = entries[0]
    require(entry.findtext(SPARKLE + 'version') == release.build and
            entry.findtext(SPARKLE + 'shortVersionString') == release.version,
            f'Appcast version and Build must match {release.tag}')
    enclosures = entry.findall('enclosure')
    require(len(enclosures) == 1 and enclosures[0].get('url') == release.asset_url(release.zip_name),
            'Appcast must point to this version’s immutable ZIP URL')
    enclosure = enclosures[0]
    signature = enclosure.get(SPARKLE + 'edSignature')
    length = enclosure.get('length', '')
    require(signature and re.fullmatch(BUILD, length), 'Missing ZIP signature or byte count')
    return signed, match[1].decode('ascii'), int(length), signature


def verify_candidate(release, feed, archive):
    signed, feed_signature, length, archive_signature = parse_feed(feed, release)
    require(length == len(archive), 'Appcast ZIP length differs from the actual archive')
    verify_signatures(release.key, [('appcast.xml', signed, feed_signature),
                                    (release.zip_name, archive, archive_signature)])
    with ZipFile(BytesIO(archive)) as bundle:
        info = plistlib.loads(bundle.read(f'{APP_NAME}/Contents/Info.plist'))
    metadata = {
        'CFBundleIdentifier': 'app.painted-pebble.wallpaper',
        'CFBundleShortVersionString': release.version,
        'CFBundleVersion': release.build,
        'SUFeedURL': release.feed,
        'SUPublicEDKey': release.key,
        'SURequireSignedFeed': True,
        'SUVerifyUpdateBeforeExtraction': True,
    }
    for name, expected in metadata.items():
        require(info.get(name) == expected, f'ZIP Info.plist mismatch: {name}')


def verify_bundle_matches_archive(app, archive):
    require(app.is_dir() and not app.is_symlink(), f'DMG is missing {APP_NAME}')
    actual = {}
    paths = set()
    for directory, subdirs, files in os.walk(app, followlinks=False):
        for name in [*subdirs, *files]:
            path = Path(directory) / name
            relative = path.relative_to(app).as_posix()
            paths.add(relative)
            if path.is_symlink():
                actual[relative] = ('link', os.fsencode(path.readlink()))
            elif path.is_file():
                actual[relative] = ('file', sha256(path.read_bytes()).digest())

    prefix = f'{APP_NAME}/'
    seen = set()
    with ZipFile(BytesIO(archive)) as bundle:
        for entry in bundle.infolist():
            if entry.is_dir() or not entry.filename.startswith(prefix):
                continue
            relative = entry.filename[len(prefix):]
            require(relative not in seen, f'Duplicate ZIP bundle entry: {relative}')
            seen.add(relative)
            data = bundle.read(entry)
            expected = actual.get(relative)
            path = PurePosixPath(relative)
            # ditto serializes macOS metadata next to the actual item in the ZIP.
            # The mounted DMG keeps that metadata attached to the item instead.
            if (expected is None and path.name.startswith('._') and len(path.name) > 2
                    and path.with_name(path.name[2:]).as_posix() in paths
                    and data.startswith(APPLEDOUBLE_HEADER)):
                continue
            require(expected is not None, f'Unexpected ZIP bundle entry: {relative}')
            value = ('link', data) if stat.S_ISLNK(entry.external_attr >> 16) else ('file', sha256(data).digest())
            require(value == expected, f'DMG and ZIP bundle differ: {relative}')
    missing = actual.keys() - seen
    require(not missing, f'DMG bundle entries missing from ZIP: {", ".join(sorted(missing))}')


def verify_disk_image(dmg, archive):
    subprocess.run(['hdiutil', 'verify', str(dmg)], check=True, timeout=90, stdout=subprocess.DEVNULL)
    with TemporaryDirectory(prefix='pebble-verify-dmg-') as mountpoint:
        subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse', '-noautoopen',
                        '-mountpoint', mountpoint, str(dmg)], check=True, timeout=90, stdout=subprocess.DEVNULL)
        try:
            verify_bundle_matches_archive(Path(mountpoint) / APP_NAME, archive)
        finally:
            subprocess.run(['hdiutil', 'detach', mountpoint], check=True, timeout=90, stdout=subprocess.DEVNULL)


def latest_release(release):
    response = subprocess.check_output(
        ['gh', 'api', '--hostname', 'github.com', f'repos/{release.repo}/releases/latest'], timeout=45
    )
    latest = json.loads(response)
    require(latest.get('draft') is False and latest.get('prerelease') is False,
            'GitHub Latest must be a published stable release')
    return latest


def verify_previous_build(release):
    latest = latest_release(release)
    match = re.fullmatch(fr'v({VERSION})-({BUILD})', latest['tag_name'])
    require(match, 'The current Latest tag must include its version and Build')
    previous = Release(release.repo, release.feed, release.key, *match.groups())
    data = read_public(release.feed, max_size=1024 * 1024)
    signed, signature, _, _ = parse_feed(data, previous)
    verify_signatures(release.key, [('appcast.xml', signed, signature)])
    require(int(release.build) > int(previous.build),
            f'Candidate Build {release.build} must exceed published Build {previous.build}')


def verify_published(release):
    latest = latest_release(release)
    require(latest['tag_name'] == release.tag, f'{release.tag} is not GitHub Latest')
    assets = {asset['name']: asset for asset in latest['assets']}
    remote = {}
    for filename in ('appcast.xml', release.zip_name, release.dmg_name):
        asset = assets.get(filename)
        require(asset and asset.get('state') == 'uploaded' and
                asset.get('browser_download_url') == release.asset_url(filename),
                f'Latest is missing the expected asset: {filename}')
        url = release.feed if filename == 'appcast.xml' else release.asset_url(filename)
        data = read_public(url, max_size=min(asset['size'], MAX_ASSET_SIZE))
        require(asset['size'] == len(data) and asset.get('digest') == 'sha256:' + sha256(data).hexdigest(),
                f'Public download disagrees with GitHub’s asset size or SHA256: {filename}')
        remote[filename] = data
    verify_candidate(release, remote['appcast.xml'], remote[release.zip_name])
    with TemporaryDirectory(prefix='pebble-published-dmg-') as directory:
        dmg = Path(directory) / release.dmg_name
        dmg.write_bytes(remote[release.dmg_name])
        verify_disk_image(dmg, remote[release.zip_name])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=('candidate', 'preflight', 'published'))
    parser.add_argument('--config', type=Path, default=WORK / 'update-release.json')
    parser.add_argument('--signed-dir', type=Path, help='Directory containing the signed appcast.xml and ZIP')
    parser.add_argument('--dmg', type=Path, help='Candidate DMG path')
    args = parser.parse_args()
    try:
        release = read_config(args.config)
        if args.phase == 'published':
            verify_published(release)
        else:
            require(args.signed_dir and args.dmg, 'Candidate and preflight checks require --signed-dir and --dmg')
            require(args.dmg.name == release.dmg_name and args.dmg.stat().st_size > 0,
                    f'Expected a nonempty DMG named {release.dmg_name}')
            archive = (args.signed_dir / release.zip_name).read_bytes()
            verify_candidate(release, (args.signed_dir / 'appcast.xml').read_bytes(), archive)
            verify_disk_image(args.dmg, archive)
            if args.phase == 'preflight':
                verify_previous_build(release)
    except (ValueError, OSError, URLError, KeyError, ET.ParseError, BadZipFile,
            plistlib.InvalidFileException, subprocess.SubprocessError) as error:
        parser.exit(1, f'Release verification failed: {error}\n')
    print(f'{release.tag}: {args.phase} verification passed')


if __name__ == '__main__':
    main()
