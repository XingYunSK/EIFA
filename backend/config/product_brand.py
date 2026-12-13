"""Public identity for the independently operated Hollamuse deployment."""

import os

HOLLAMUSE_WEBSITE = 'https://www.hollamuse.com/'


def hollamuse_brand_enabled() -> bool:
    return os.getenv('HOLLAMUSE_CN_RELEASE', '').strip().lower() in ('1', 'true')


def product_name() -> str:
    return 'Hollamuse' if hollamuse_brand_enabled() else 'Omi'


def oauth_template_context() -> dict[str, str]:
    return {
        'terms_url': os.getenv('HOLLAMUSE_TERMS_URL', ''),
        'privacy_url': os.getenv('HOLLAMUSE_PRIVACY_URL', ''),
    }
