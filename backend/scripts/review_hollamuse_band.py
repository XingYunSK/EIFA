"""Operator-only ES100 review. Run as a module inside the API container.

Inspect the ticket and independently verify ownership before approving a
transfer. A ticket or Bluetooth address alone is not evidence of ownership.
"""

import argparse

from utils import hollamuse_auth as accounts


def review(db, ticket, decision):
    row = db.execute(
        '''SELECT b.device, b.uid, a.applicant, a.requested_at
        FROM hollamuse_bands b JOIN hollamuse_band_appeals a USING(device)
        WHERE a.ticket=%s FOR UPDATE OF b,a''',
        (ticket,),
    ).fetchone()
    if not row:
        raise ValueError('Ticket closed or unknown')
    device, owner, applicant, requested = row
    if decision == 'approve':
        db.execute('UPDATE hollamuse_bands SET uid=%s, since=clock_timestamp() WHERE device=%s', (applicant, device))
        db.execute('DELETE FROM hollamuse_band_appeals WHERE device=%s', (device,))
    elif decision == 'deny':
        db.execute('DELETE FROM hollamuse_band_appeals WHERE ticket=%s', (ticket,))
    return dict(
        ticket=ticket,
        device=device.hex()[:12],
        owner=owner,
        applicant=applicant,
        requested=requested,
        decision=decision,
    )


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ticket', type=int)
    parser.add_argument('--decision', choices=['inspect', 'approve', 'deny'], default='inspect')
    parser.add_argument('--ownership-verified', action='store_true')
    args = parser.parse_args()
    if args.decision == 'approve' and not args.ownership_verified:
        parser.error('Verify ownership independently before approval')
    with accounts.connect() as connection:
        print(review(connection, args.ticket, args.decision))
