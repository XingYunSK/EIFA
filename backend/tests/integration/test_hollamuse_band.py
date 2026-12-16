"""Run against a Hollamuse PostgreSQL test backend. Roll back every fixture."""

import secrets


def test_hollamuse_band():
    from fastapi import HTTPException
    from routers.hollamuse_auth import BandRequest, manage_band
    from utils import hollamuse_auth as accounts

    if not accounts.enabled():
        import pytest

        pytest.skip('requires Hollamuse PostgreSQL')
    accounts.initialize()
    with accounts.connect() as db, db.transaction(force_rollback=True):
        alice, bob, dev = ['hm_' + secrets.token_hex(16) for _ in range(3)]
        for uid, provider in [(alice, 'sms'), (bob, 'sms'), (dev, 'development')]:
            db.execute('INSERT INTO hollamuse_accounts VALUES (%s,%s,%s)', (uid, provider, uid))
        device = secrets.token_hex(32)

        def run(uid, action, previous=None, status=200):
            try:
                result = manage_band(db, uid, BandRequest(action=action, device=device, previous_owner=previous))
            except HTTPException as exc:
                assert exc.status_code == status
                return None
            assert status == 200
            return result

        run(alice, 'check', status=404)
        run(alice, 'bind', previous=bob, status=403)
        run(alice, 'bind', previous='local-dev-user')
        run(bob, 'bind', previous='local-dev-user', status=409)
        run(alice, 'release')
        first = run(alice, 'bind', previous=dev)
        assert first['since'] > 0
        assert run(alice, 'bind') == run(alice, 'check') == first
        for action in ('bind', 'check', 'release'):
            run(bob, action, status=409)
        assert run(bob, 'appeal')['ticket'] == run(bob, 'appeal')['ticket']
        assert run(alice, 'check') == first
        run(alice, 'release')
        run(alice, 'check', status=404)
        run(bob, 'bind')
        run(alice, 'check', status=409)
        assert not db.execute(
            'SELECT 1 FROM hollamuse_band_appeals WHERE device=%s', (bytes.fromhex(device),)
        ).fetchone()

        from scripts.review_hollamuse_band import review

        ticket = run(alice, 'appeal')['ticket']
        assert review(db, ticket, 'inspect')['owner'] == bob
        review(db, ticket, 'deny')
        run(alice, 'check', status=409)
        ticket = run(alice, 'appeal')['ticket']
        review(db, ticket, 'approve')
        run(alice, 'check')
        run(bob, 'check', status=409)
