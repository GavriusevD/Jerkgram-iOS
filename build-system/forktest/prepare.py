#!/usr/bin/env python3
"""Prepares a test build of this fork on a machine that has no Apple identity.

Writes the build configuration, placeholder provisioning profiles and build-input/ci.bazelrc. The build rules want a
profile for every bundle, but nothing here comes from Apple: the finished IPA is signed again on the phone.
"""

import argparse
import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
BUNDLE_ID = 'com.gavriusevd.jerkgramtest'
TEAM_ID = 'FORKTEST01'
TEMPLATE_BUNDLE_ID = 'ph.telegra.Telegraph'


def write_profiles(output):
    (output / 'profiles').mkdir(parents=True, exist_ok=True)
    (output / 'certs').mkdir(exist_ok=True)
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
    with tempfile.TemporaryDirectory() as temporary:
        key, certificate = Path(temporary) / 'key.pem', Path(temporary) / 'certificate.pem'
        subprocess.run([
            'openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '7',
            '-subj', '/CN=Placeholder for an unsigned test build', '-keyout', str(key), '-out', str(certificate),
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        certificate_der = subprocess.check_output(['openssl', 'x509', '-in', str(certificate), '-outform', 'der'])
        for template in sorted((ROOT / 'build-system/fake-codesigning/profiles').glob('*.mobileprovision')):
            profile = plistlib.loads(subprocess.check_output(
                ['openssl', 'smime', '-inform', 'der', '-verify', '-noverify', '-in', str(template)],
                stderr=subprocess.DEVNULL))
            team = profile['TeamIdentifier'][0]
            profile['Name'] = 'Placeholder'
            profile['CreationDate'] = now - datetime.timedelta(days=1)
            profile['ExpirationDate'] = now + datetime.timedelta(days=7)
            profile['DeveloperCertificates'] = [certificate_der]
            profile.pop('DER-Encoded-Profile', None)
            data = plistlib.dumps(profile).replace(TEMPLATE_BUNDLE_ID.encode(), BUNDLE_ID.encode())
            data = data.replace(team.encode(), TEAM_ID.encode())
            subprocess.run([
                'openssl', 'smime', '-sign', '-nodetach', '-binary', '-outform', 'der',
                '-signer', str(certificate), '-inkey', str(key), '-out', str(output / 'profiles' / template.name),
            ], input=data, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--placeholder-api', action='store_true', help='package.py adds the real credentials to the finished build')
    parser.add_argument('--unsigned', action='store_true', help='for device builds: skip code signing')
    arguments = parser.parse_args()

    if arguments.placeholder_api:
        api_id, api_hash = '1', '0' * 32
    else:
        api_id = os.environ.get('TELEGRAM_API_ID', '').strip()
        api_hash = os.environ.get('TELEGRAM_API_HASH', '').strip()
        if re.fullmatch(r'[1-9][0-9]{0,9}', api_id) is None:
            raise SystemExit('TELEGRAM_API_ID must be a number')
        if re.fullmatch(r'[0-9a-f]{32}', api_hash) is None:
            raise SystemExit('TELEGRAM_API_HASH must be 32 hexadecimal characters')

    output = ROOT / 'build-input/forktest'
    output.mkdir(parents=True, exist_ok=True)
    (output / 'configuration.json').write_text(json.dumps({
        'bundle_id': BUNDLE_ID,
        'api_id': api_id,
        'api_hash': api_hash,
        'team_id': TEAM_ID,
        'is_internal_build': 'false',
        'is_appstore_build': 'false',
        'appstore_id': '0',
        'app_specific_url_scheme': 'jerkgramtest',
        'premium_iap_product_id': '',
        'enable_siri': False,
        'enable_icloud': False,
    }))
    write_profiles(output / 'codesigning')

    cache = Path.home() / 'Library/Caches/forktest-bazel-repository'
    cache.mkdir(parents=True, exist_ok=True)
    options = ['build --jobs=3', 'common --repository_cache={}'.format(cache)]
    if arguments.unsigned:
        options.append('build --features=disable_legacy_signing')
    (ROOT / 'build-input/ci.bazelrc').write_text('\n'.join(options) + '\n')
    print('Prepared {} without an Apple identity'.format(BUNDLE_ID))


if __name__ == '__main__':
    main()
