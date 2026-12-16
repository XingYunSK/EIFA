import json
from datetime import datetime, timezone
from unittest.mock import Mock

import pytest
from fastapi import HTTPException

from utils import hollamuse_sms as sms


def test_volcengine_signature():
    # Offline reference from volcengine.auth.SignerV4 using the same synthetic inputs.
    headers = sms._signed_headers(b'{}', 'example', 'test-secret', datetime(2026, 1, 1, tzinfo=timezone.utc))
    assert headers['authorization'] == (
        'HMAC-SHA256 Credential=example/20260101/cn-north-1/volcSMS/request, '
        'SignedHeaders=content-type;host;x-content-sha256;x-date, '
        'Signature=3bda7e00e0dadc758027b5c6b97d9be7a978abfc4ed7198783bbf965b69a59f9'
    )


@pytest.fixture
def post(monkeypatch):
    monkeypatch.setenv('VOLCENGINE_ACCESS_KEY_ID', 'example')
    monkeypatch.setenv('VOLCENGINE_SECRET_ACCESS_KEY', 'test-secret')
    monkeypatch.setenv('SMS_ACCOUNT', 'group')
    monkeypatch.setenv('SMS_SIGN_NAME', '测试')
    monkeypatch.setenv('SMS_TEMPLATE_ID', 'template')
    post = Mock()
    monkeypatch.setattr(sms.requests, 'post', post)
    post.return_value.status_code = 200
    post.return_value.json.return_value = {'ResponseMetadata': {}, 'Result': {'MessageID': ['test']}}
    return post


def test_send(post):
    sms.send_sms('13800000000', '001234')
    post.assert_called_once()
    assert post.call_args.args == ('https://sms.volcengineapi.com/?Action=SendSms&Version=2020-01-01',)
    assert post.call_args.kwargs['allow_redirects'] is False
    assert json.loads(post.call_args.kwargs['data']) == {
        'SmsAccount': 'group',
        'Sign': '测试',
        'TemplateID': 'template',
        'TemplateParam': '{"code": "001234"}',
        'PhoneNumbers': '13800000000',
    }


def test_missing_configuration(post, monkeypatch):
    monkeypatch.delenv('SMS_ACCOUNT')
    with pytest.raises(HTTPException) as error:
        sms.send_sms('13800000000', '001234')
    assert error.value.status_code == 503
    post.assert_not_called()


@pytest.mark.parametrize('failure', ['timeout', 'http', 'invalid', 'rejected', 'missing_id'])
def test_delivery_failure(post, failure):
    if failure == 'timeout':
        post.side_effect = sms.requests.Timeout()
    elif failure == 'http':
        post.return_value.status_code = 500
    elif failure == 'invalid':
        post.return_value.json.side_effect = ValueError()
    elif failure == 'rejected':
        post.return_value.json.return_value['ResponseMetadata']['Error'] = {'Message': 'private'}
    else:
        post.return_value.json.return_value['Result'] = {}
    with pytest.raises(HTTPException) as error:
        sms.send_sms('13800000000', '001234')
    assert error.value.status_code == 503
    assert error.value.detail == 'SMS delivery unavailable'
    post.assert_called_once()
