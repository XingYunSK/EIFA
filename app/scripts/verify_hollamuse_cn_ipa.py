#!/usr/bin/env python3
"""Check the exported archive identity before Codemagic uploads it."""

import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit


def verify(ipa):
    bundle = os.environ['HOLLAMUSE_IOS_BUNDLE_ID']
    team = os.environ['HOLLAMUSE_APPLE_TEAM_ID']
    version = os.environ['HOLLAMUSE_BUILD_VERSION']
    build = os.environ['HOLLAMUSE_BUILD_NUMBER']
    with tempfile.TemporaryDirectory() as directory:
        subprocess.run(['ditto', '-x', '-k', ipa, directory], check=True)
        (app,) = Path(directory, 'Payload').glob('*.app')
        targets = {bundle: app}
        for suffix, pattern in (('.widget', 'PlugIns/*.appex'), ('.watchapp', 'Watch/*.app')):
            (target,) = app.glob(pattern)
            targets[bundle + suffix] = target

        for identifier, target in targets.items():
            manifest = plistlib.loads((target / 'PrivacyInfo.xcprivacy').read_bytes())
            if not manifest.get('NSPrivacyAccessedAPITypes'):
                raise ValueError(f'Missing required-reason API declarations for {target.name}')
            info = plistlib.loads((target / 'Info.plist').read_bytes())
            if (info['CFBundleIdentifier'], info['CFBundleShortVersionString'], info['CFBundleVersion']) != (
                identifier, version, build
            ):
                raise ValueError(f'Unexpected bundle ID or version for {target.name}')
            entitlements = plistlib.loads(subprocess.check_output(
                ['codesign', '-d', '--entitlements', '-', str(target)], stderr=subprocess.DEVNULL
            ))
            if entitlements.get('com.apple.developer.team-identifier') != team:
                raise ValueError(f'Unexpected signing team for {target.name}')
            if entitlements.get('application-identifier') != f'{team}.{identifier}':
                raise ValueError(f'Unexpected signed application identifier for {target.name}')
            if target.suffix == '.appex' or target == app:
                if f'group.{bundle}' not in entitlements.get('com.apple.security.application-groups', []):
                    raise ValueError(f'Missing Hollamuse app group for {target.name}')
            if target == app:
                if entitlements.get('aps-environment') != 'production':
                    raise ValueError('Hollamuse release requires production push signing')
                share_host = urlsplit(os.environ['HOLLAMUSE_SHARE_BASE_URL'].strip()).hostname
                if entitlements.get('com.apple.developer.associated-domains') != [f'applinks:{share_host}']:
                    raise ValueError('Wrong associated domain in the Hollamuse release')

        firebase = plistlib.loads((app / 'GoogleService-Info.plist').read_bytes())
        configured = plistlib.loads(os.environ['HOLLAMUSE_GOOGLE_SERVICE_INFO_PLIST'].strip().encode())
        if firebase.get('BUNDLE_ID') != bundle or firebase.get('PROJECT_ID') != configured['PROJECT_ID']:
            raise ValueError('IPA does not contain the Hollamuse Firebase configuration')
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    print('Hollamuse IPA identity verified.')


if __name__ == '__main__':
    try:
        (_, ipa) = sys.argv
        verify(ipa)
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'Hollamuse IPA verification failed: {error}')
