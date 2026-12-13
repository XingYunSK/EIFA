#!/usr/bin/env python3
"""Prepare the independent Hollamuse iOS release with explicit CI inputs."""

import json
import os
import plistlib
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit


UPSTREAM_DOMAINS = ('omi.me', 'omiapi.com')


def required(key):
    value = os.environ.get(key, '').strip()
    if not value:
        raise ValueError(f'{key} is required')
    return value


def matching(key, pattern):
    value = required(key)
    if not re.fullmatch(pattern, value):
        raise ValueError(f'{key} has an invalid format')
    return value


def release_url(key, *, origin=False):
    value = required(key)
    uri = urlsplit(value)
    host = (uri.hostname or '').rstrip('.')
    if (
        uri.scheme != 'https'
        or not re.fullmatch(r'(?:[a-z0-9][a-z0-9-]*\.)+[a-z][a-z0-9-]*', host)
        or host == 'localhost'
        or uri.username is not None
        or uri.password is not None
        or uri.port is not None
        or uri.query
        or uri.fragment
        or any(char.isspace() for char in value)
        or any(host == domain or host.endswith(f'.{domain}') for domain in UPSTREAM_DOMAINS)
        or (origin and uri.path not in ('', '/'))
    ):
        raise ValueError(f'{key} must be a Hollamuse HTTPS ' + ('origin' if origin else 'URL'))
    return (value.rstrip('/') + '/' if origin else value), host


def prepare(app_dir):
    bundle = matching('HOLLAMUSE_IOS_BUNDLE_ID', r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+){2,}')
    if bundle.lower().startswith(('com.friend-app-with-wearable.', 'com.omi.')):
        raise ValueError('HOLLAMUSE_IOS_BUNDLE_ID must be registered for Hollamuse')
    team = matching('HOLLAMUSE_APPLE_TEAM_ID', r'[A-Z0-9]{10}')
    store_id = matching('HOLLAMUSE_APP_STORE_ID', r'[1-9][0-9]+')
    if store_id == '6502156163':
        raise ValueError('HOLLAMUSE_APP_STORE_ID points to Omi')
    api_url, _ = release_url('HOLLAMUSE_API_BASE_URL', origin=True)
    share_url, share_host = release_url('HOLLAMUSE_SHARE_BASE_URL', origin=True)
    privacy_url, _ = release_url('HOLLAMUSE_PRIVACY_URL')
    terms_url, _ = release_url('HOLLAMUSE_TERMS_URL')
    support_url, _ = release_url('HOLLAMUSE_SUPPORT_URL')
    plist_bytes = required('HOLLAMUSE_GOOGLE_SERVICE_INFO_PLIST').encode()
    try:
        firebase = plistlib.loads(plist_bytes)
    except (ValueError, plistlib.InvalidFileException):
        raise ValueError('HOLLAMUSE_GOOGLE_SERVICE_INFO_PLIST must contain the Firebase iOS plist') from None
    if not isinstance(firebase, dict) or firebase.get('BUNDLE_ID') != bundle:
        raise ValueError('Firebase iOS BUNDLE_ID must match HOLLAMUSE_IOS_BUNDLE_ID')
    project = firebase.get('PROJECT_ID', '')
    if not isinstance(project, str) or not re.fullmatch(r'[a-z0-9][a-z0-9-]*', project) or project in {
        'based-hardware', 'based-hardware-dev', 'based-hardware-prod', 'demo-omi-local'
    }:
        raise ValueError('The Firebase plist must identify a Hollamuse project')
    for key in ('GOOGLE_APP_ID', 'GCM_SENDER_ID', 'API_KEY'):
        if not isinstance(firebase.get(key), str) or not firebase[key].strip():
            raise ValueError(f'Firebase iOS plist is missing {key}')
    reverse_client_id = firebase.get('REVERSED_CLIENT_ID', bundle)
    if not isinstance(reverse_client_id, str) or not re.fullmatch(r'[A-Za-z0-9.-]+', reverse_client_id):
        raise ValueError('Firebase REVERSED_CLIENT_ID has an invalid format')

    build_version = matching('HOLLAMUSE_BUILD_VERSION', r'[0-9]+(?:\.[0-9]+){2}')
    build_number = matching('HOLLAMUSE_BUILD_NUMBER', r'[1-9][0-9]*')
    consent = {key: required(key) for key in ('HOLLAMUSE_AI_DISCLOSURE_ZH', 'HOLLAMUSE_AI_DISCLOSURE_EN')}
    consent_version = matching('HOLLAMUSE_AI_CONSENT_VERSION', r'[A-Za-z0-9._-]+')
    health_metrics = ','.join(metric.strip() for metric in os.environ.get('HOLLAMUSE_ES100_HEALTH_METRICS', '').split(','))
    if set(health_metrics.split(',')) - {'', 'heart', 'oxygen', 'bloodPressure', 'stress', 'mood', 'hrv', 'steps', 'calories', 'sleep'}:
        raise ValueError('HOLLAMUSE_ES100_HEALTH_METRICS contains an unknown metric')
    defines = {
        'HOLLAMUSE_CN_RELEASE': True,
        'HOLLAMUSE_APP_STORE_ID': store_id,
        'HOLLAMUSE_PRIVACY_URL': privacy_url,
        'HOLLAMUSE_TERMS_URL': terms_url,
        'HOLLAMUSE_SUPPORT_URL': support_url,
        'HOLLAMUSE_FIREBASE_PROJECT_ID': project,
        'HOLLAMUSE_ES100_HEALTH_METRICS': health_metrics,
        'HOLLAMUSE_AI_CONSENT_VERSION': consent_version,
        'HOLLAMUSE_API_BASE_URL': api_url,
        'OMI_SHARE_BASE_URL': share_url,
        **consent,
    }
    for key in ('HOLLAMUSE_HELP_URL', 'HOLLAMUSE_SHOP_URL', 'HOLLAMUSE_DEVELOPER_DOCS_URL'):
        if os.environ.get(key, '').strip():
            defines[key], _ = release_url(key)
    config = app_dir / 'ios' / 'Config' / 'Prod'
    config.mkdir(parents=True, exist_ok=True)
    (config / 'GoogleService-Info.plist').write_bytes(plist_bytes)
    (app_dir / 'ios' / 'Runner' / 'GoogleService-Info.plist').write_bytes(plist_bytes)
    (app_dir / 'ios' / 'Flutter' / 'HollamuseRelease.xcconfig').write_text(
        'HOLLAMUSE_RELEASE_IDENTITY = hollamuse\n'
        f'APP_BUNDLE_IDENTIFIER = {bundle}\n'
        f'HOLLAMUSE_DEVELOPMENT_TEAM_hollamuse = {team}\n'
        f'GOOGLE_REVERSE_CLIENT_ID = {reverse_client_id}\n'
        f'AUTH_CALLBACK_SCHEME = hollamuse\n'
        f'OMI_APP_GROUP = group.{bundle}\n'
        f'OMI_PRIMARY_APPLINK = applinks:{share_host}\n'
        f'OMI_SECONDARY_APPLINK = applinks:{share_host}\n'
    )
    (app_dir / '.hollamuse-cn-defines.json').write_text(json.dumps(defines, ensure_ascii=False) + '\n')
    (app_dir / '.env').write_text(f'API_BASE_URL={api_url}\n')
    (app_dir / '.dev.env').write_text('API_BASE_URL=\n')  # Envied generates both flavors.
    print('Hollamuse iOS release configuration prepared.')


if __name__ == '__main__':
    try:
        prepare(Path(__file__).resolve().parent.parent)
    except (ValueError, OSError) as error:
        sys.exit(f'Hollamuse iOS configuration: {error}')
