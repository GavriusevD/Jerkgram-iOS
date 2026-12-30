#!/usr/bin/env python3
"""Turns the unsigned device build into the IPA that is signed on the phone.

Adds the Telegram API credentials to the Info.plist of the app and of every extension and drops the placeholder
profiles. Like the authors' IPA, the result has no signature.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

BUNDLE_ID = 'com.gavriusevd.jerkgramtest'
VERSION = '2.0.0'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    arguments = parser.parse_args()

    api_id = os.environ.get('TELEGRAM_API_ID', '').strip()
    api_hash = os.environ.get('TELEGRAM_API_HASH', '').strip()
    if not api_id or not api_hash:
        raise SystemExit('Add the repository secrets TELEGRAM_API_ID and TELEGRAM_API_HASH, then re-run the failed job.')
    if re.fullmatch(r'[1-9][0-9]{0,9}', api_id) is None:
        raise SystemExit('TELEGRAM_API_ID must be the number from my.telegram.org.')
    if re.fullmatch(r'[0-9a-f]{32}', api_hash) is None:
        raise SystemExit('TELEGRAM_API_HASH must be the 32 characters from my.telegram.org.')

    destination = arguments.destination.resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory() as temporary:
        staging = Path(temporary)
        subprocess.run(['unzip', '-q', str(arguments.source.resolve()), 'Payload/*', '-d', str(staging)], check=True)
        app, = (staging / 'Payload').glob('*.app')
        for profile in app.rglob('embedded.mobileprovision'):
            profile.unlink()

        report = []
        for bundle in [*sorted(app.rglob('*.appex')), app]:
            path = bundle / 'Info.plist'
            info = plistlib.loads(path.read_bytes())
            identifier = info['CFBundleIdentifier']
            if identifier != BUNDLE_ID and not identifier.startswith(BUNDLE_ID + '.'):
                raise SystemExit('Unexpected bundle: {}'.format(identifier))
            info['ForkTestApiId'] = api_id
            info['ForkTestApiHash'] = api_hash
            if bundle == app:
                info['JerkgramProductTechnicalVersion'] = VERSION
                info['JerkgramProductDisplayVersion'] = VERSION
            path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            report.append((identifier, info.get('CFBundleDisplayName')))
        subprocess.run(['zip', '-q', '-r', '-y', str(destination), 'Payload'], cwd=staging, check=True)

    print(json.dumps({
        'version': info['CFBundleShortVersionString'],
        'build': info['CFBundleVersion'],
        'minimum_os': info['MinimumOSVersion'],
        'bundles': report,
        'megabytes': round(destination.stat().st_size / 1e6, 1),
        'sha256': hashlib.sha256(destination.read_bytes()).hexdigest(),
    }, indent=2, ensure_ascii=False))


if __name__ == '__main__':
    main()
