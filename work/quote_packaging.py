"""Use one explicitly public corpus for DMGs and signed update archives."""

from pathlib import Path
from zipfile import ZipFile


PUBLIC_QUOTES = 'pet-quotes.json'
LOCAL_QUOTES = 'pet-quotes.local.json'
PREVIEW_QUOTE_KEY = 'PebbleLocalQuotesPreview'
PREVIEW_QUOTE_ID = 'app.painted-pebble.wallpaper.quotepreview'
QUOTE_RESOURCE = f'Contents/Resources/{PUBLIC_QUOTES}'
APP_INFO = 'Contents/Info.plist'


def quote_source(work: Path, *, preview: bool) -> Path:
    source = work / (LOCAL_QUOTES if preview else PUBLIC_QUOTES)
    if not source.is_file():
        raise ValueError(f'Missing {source.name}')
    return source


def require_public_quotes(app: Path, metadata: dict, public_quotes: bytes) -> None:
    if PREVIEW_QUOTE_KEY in metadata or metadata.get('CFBundleIdentifier') == PREVIEW_QUOTE_ID:
        raise ValueError('A local quote preview cannot be signed for update distribution')
    resource = app / QUOTE_RESOURCE
    if not resource.is_file() or resource.read_bytes() != public_quotes:
        raise ValueError(f'The app quote corpus must match work/{PUBLIC_QUOTES} in the release checkout')


def verify_archived_quotes(archive: Path, app_name: str, info: bytes, public_quotes: bytes) -> None:
    with ZipFile(archive) as bundle:
        names = bundle.namelist()
        for path, expected in ((APP_INFO, info), (QUOTE_RESOURCE, public_quotes)):
            member = f'{app_name}/{path}'
            if (names.count(member) != 1 or bundle.getinfo(member).file_size != len(expected)
                    or bundle.read(member) != expected):
                raise ValueError(f'The staged update archive does not match the release app: {member}')
