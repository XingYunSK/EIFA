"""Copy every object from the Hollamuse SQLite store to Tencent COS.

The source is read-only and never deleted. Re-running is safe: identical
destination objects are verified and skipped, while conflicting objects stop
the migration for review.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sqlite3
import sys
from pathlib import Path
from typing import BinaryIO

from utils.other.hollamuse_cos_storage import HollamuseCosStorage

_CHUNK_SIZE = 1024 * 1024


def _sha256(source: BinaryIO) -> str:
    digest = hashlib.sha256()
    while data := source.read(_CHUNK_SIZE):
        digest.update(data)
    return digest.hexdigest()


def _source_database(path: Path) -> sqlite3.Connection:
    if not path.is_file():
        raise FileNotFoundError(f'Hollamuse disk storage database not found: {path}')
    connection = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    connection.row_factory = sqlite3.Row
    connection.execute('BEGIN')
    return connection


def migrate(database: Path, *, dry_run: bool = False, buckets: list[str] | None = None) -> tuple[int, int]:
    connection = _source_database(database)
    try:
        filters = ''
        parameters: tuple[object, ...] = ()
        if buckets:
            filters = f" WHERE bucket IN ({','.join('?' for _ in buckets)})"
            parameters = tuple(buckets)
        rows = connection.execute(
            'SELECT generation, bucket, name, length(data) AS size, metadata, content_type, cache_control, '
            'crc32c, metageneration FROM objects' + filters + ' ORDER BY bucket, name',
            parameters,
        ).fetchall()
        total_bytes = sum(int(row['size']) for row in rows)
        print(f'Found {len(rows)} objects ({total_bytes} bytes) in {database}')
        if dry_run:
            return len(rows), total_bytes

        client = HollamuseCosStorage.from_env()
        if client is None:
            raise RuntimeError('Set HOLLAMUSE_STORAGE_PROVIDER=cos and COS credentials before migration')

        copied = 0
        copied_bytes = 0
        for index, row in enumerate(rows, start=1):
            bucket_name = str(row['bucket'])
            name = str(row['name'])
            generation = int(row['generation'])
            bucket = client.bucket(bucket_name)
            destination = bucket.blob(name)
            source_metadata = json.loads(row['metadata']) if row['metadata'] else None
            if source_metadata is not None and not isinstance(source_metadata, dict):
                raise ValueError(f'Invalid metadata for {bucket_name}/{name}')

            existing = bucket.get_blob(name)
            if existing is not None:
                with connection.blobopen('objects', 'data', generation, readonly=True) as source:
                    source_hash = _sha256(source)
                with existing.open('rb') as source:
                    destination_hash = _sha256(source)
                if source_hash != destination_hash:
                    raise RuntimeError(f'COS already contains different data at {bucket_name}/{name}')
                if (
                    existing.generation != generation
                    or existing.metageneration != int(row['metageneration'])
                    or existing.metadata != source_metadata
                    or existing.content_type != row['content_type']
                    or existing.cache_control != row['cache_control']
                ):
                    raise RuntimeError(f'COS metadata conflicts with disk source at {bucket_name}/{name}')
                print(f'[{index}/{len(rows)}] verified {bucket_name}/{name}')
                continue

            destination.metadata = source_metadata
            destination.cache_control = row['cache_control']
            destination.content_type = row['content_type']
            with connection.blobopen('objects', 'data', generation, readonly=True) as source:
                destination.upload_from_file(
                    source,
                    content_type=row['content_type'],
                    if_generation_match=0,
                    _hollamuse_generation=generation,
                    _hollamuse_metageneration=int(row['metageneration']),
                )

            with connection.blobopen('objects', 'data', generation, readonly=True) as source:
                source_hash = _sha256(source)
            with destination.open('rb') as source:
                destination_hash = _sha256(source)
            if source_hash != destination_hash:
                raise RuntimeError(f'Checksum mismatch after copying {bucket_name}/{name}')
            copied += 1
            copied_bytes += int(row['size'])
            print(f'[{index}/{len(rows)}] copied {bucket_name}/{name} ({row["size"]} bytes)')

        return copied, copied_bytes
    finally:
        connection.close()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--database',
        type=Path,
        default=Path('/var/lib/hollamuse/hollamuse-objects.sqlite3'),
        help='read-only Hollamuse SQLite storage database',
    )
    parser.add_argument('--bucket', action='append', dest='buckets', help='limit to a logical bucket; repeatable')
    parser.add_argument('--dry-run', action='store_true', help='count source objects without contacting COS')
    args = parser.parse_args()
    try:
        count, size = migrate(args.database, dry_run=args.dry_run, buckets=args.buckets)
    except Exception as error:
        print(f'Migration stopped: {type(error).__name__}: {error}', file=sys.stderr)
        return 1
    print(f'Migration complete: {count} objects, {size} bytes')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
