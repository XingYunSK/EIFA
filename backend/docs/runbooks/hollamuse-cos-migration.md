# Hollamuse Tencent COS storage

The Hollamuse API can store its logical object buckets in one private Tencent
COS bucket. Object keys are prefixed with the logical bucket name, so the
existing recording paths and Firestore records keep their current shape.
Playback URLs remain signed links served by the Hollamuse API. COS credentials
stay on the backend.

## Configure COS

Copy the blank `HOLLAMUSE_COS_*` entries from `backend/.env.template` into the
existing private backend env file selected by `HOLLAMUSE_BACKEND_ENV`. Keep
all other deployment settings intact. For local Compose runs with a complete
`backend/.env`, use `export HOLLAMUSE_BACKEND_ENV="$PWD/backend/.env"` from the repository root.
Set the secret ID, secret key, region, and bucket name. The endpoint is optional
and defaults to `https://cos.<region>.myqcloud.com`. Keep the COS bucket private
and disable object versioning. The adapter uses its own generation metadata and
the account deletion path must remove each stored object permanently.

The COS credentials need permission to list, read, write, and delete objects in
the configured bucket. They do not need permission to create buckets or change
bucket policy.

Set the optional `HOLLAMUSE_COS_PREFIX` to your existing `STORAGE_PREFIX` value
before migration. For example, `eifa/prod/` puts recordings under
`eifa/prod/hollamuse-recordings/`. Leading and trailing slashes are ignored.
Leave it blank for the original layout. Use the same prefix for migration and
the API. Changing it later invalidates signed URLs and does not move COS objects.

## Copy existing objects

The migration reads `/var/lib/hollamuse/hollamuse-objects.sqlite3` and never
deletes or modifies the source. Stop the API first so no upload races with the
snapshot, then make a backup of the `recordings` Docker volume.

From the repository root, run a dry run and then the copy:

```sh
docker compose -f backend/deploy/hollamuse.compose.yaml stop api
docker compose -f backend/deploy/hollamuse.compose.yaml run --rm --no-deps api python scripts/migrate_hollamuse_disk_to_cos.py --dry-run
docker compose -f backend/deploy/hollamuse.compose.yaml run --rm --no-deps api python scripts/migrate_hollamuse_disk_to_cos.py
```

The migration copies every logical bucket in the local object database. It
preserves names, metadata, content type, cache control, object generation, and
metageneration. Each new copy is checked against the source with SHA-256. A
rerun verifies identical destination objects and skips them. A destination
object with different bytes or metadata stops the run for review.

After the command reports completion, start the API and check playback and
recording deletion before retiring the old volume:

```sh
docker compose -f backend/deploy/hollamuse.compose.yaml up -d api
```

Keep the source volume until the migrated recordings have been confirmed in
the app and account deletion has been checked against COS.
