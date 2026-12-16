"""Volcengine SendSms for mainland Hollamuse login. Redis owns OTP verification."""

import hashlib
import hmac
import json
import os
from datetime import datetime, timezone

import requests
from fastapi import HTTPException

_HOST = 'sms.volcengineapi.com'
_QUERY = 'Action=SendSms&Version=2020-01-01'


def _signed_headers(body: bytes, access_key: str, secret: str, now: datetime) -> dict[str, str]:
    stamp = now.strftime('%Y%m%dT%H%M%SZ')
    scope = f'{stamp[:8]}/cn-north-1/volcSMS/request'
    digest = hashlib.sha256(body).hexdigest()
    headers = {'content-type': 'application/json', 'host': _HOST, 'x-content-sha256': digest, 'x-date': stamp}
    names = ';'.join(sorted(headers))
    canonical = ''.join(f'{key}:{headers[key]}\n' for key in sorted(headers))
    request = f'POST\n/\n{_QUERY}\n{canonical}\n{names}\n{digest}'
    message = f'HMAC-SHA256\n{stamp}\n{scope}\n' + hashlib.sha256(request.encode()).hexdigest()
    key = secret.encode()
    for part in scope.split('/'):
        key = hmac.digest(key, part.encode(), 'sha256')
    signature = hmac.digest(key, message.encode(), 'sha256').hex()
    headers['authorization'] = (
        f'HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={names}, Signature={signature}'
    )
    return headers


def send_sms(phone: str, code: str) -> None:
    access_key = os.getenv('VOLCENGINE_ACCESS_KEY_ID', '').strip()
    secret = os.getenv('VOLCENGINE_SECRET_ACCESS_KEY', '').strip()
    params = {
        'SmsAccount': os.getenv('SMS_ACCOUNT', '').strip(),
        'Sign': os.getenv('SMS_SIGN_NAME', '').strip(),
        'TemplateID': os.getenv('SMS_TEMPLATE_ID', '').strip(),
        'TemplateParam': json.dumps({'code': code}),
        'PhoneNumbers': phone,
    }
    if not access_key or not secret or not all(params.values()):
        raise HTTPException(503, 'SMS delivery unavailable')
    body = json.dumps(params, ensure_ascii=False).encode()
    headers = _signed_headers(body, access_key, secret, datetime.now(timezone.utc))
    try:
        response = requests.post(
            f'https://{_HOST}/?{_QUERY}', data=body, headers=headers, timeout=6, allow_redirects=False
        )
        data = response.json() if response.status_code == 200 else None
    except (requests.RequestException, ValueError):
        data = None
    if isinstance(data, dict):
        metadata = data.get('ResponseMetadata')
        result = data.get('Result')
        if (
            isinstance(metadata, dict)
            and not metadata.get('Error')
            and isinstance(result, dict)
            and result.get('MessageID')
        ):
            return
    raise HTTPException(503, 'SMS delivery unavailable')
