# 0003. Store audio files under a random storage key

Status: Accepted
Date: 2026-12-02

## Context
Audio files (recordings and TTS) are stored in object storage under a key built
directly from the QR code ID (`StorageService.audio_filename/2` and
`bucket_path/2`, e.g. `audio/recording/<qr_code_id>.webm`). The QR code ID is
public: it is part of the QR code URL and of `GET /audio_file/:id`.

Anyone who knows a QR code ID can therefore derive the storage path of its audio
file. [0001](0001-restrict-direct-audio-file-access.md) restricts access at the
application layer, but the object key itself still leaks the relation between
the public ID and the stored object (for example through bucket listings, logs
or a misconfigured bucket policy).

Requirements:
- The storage key must be random and unrelated to the QR code ID.
- The link between a QR code and its audio file is kept only in the database.

## Decision
We will add a unique, nullable `audio_storage_key` column to `qr_codes`. The key
is a random UUID (`Ecto.UUID.generate/0`) created when audio is stored.
`StorageService` builds the object path from this key instead of the QR code ID.
Replacing the audio generates a new key and deletes the old object. Existing
objects are moved to a random key by an idempotent, resumable backfill
(copy to the new key, write the key to the row, delete the old object).

## Alternatives considered
- **Separate `audio_files` table (`id` as storage key, FK to `qr_codes`)**: the
  cleaner model and the better base for versioning or several files per code,
  but a much larger refactor (schema, context, controllers, tests, data
  migration) than this requirement needs. Can be introduced later if audio
  grows in scope.
- **Derived key (`HMAC(secret, qr_code_id)`)**: needs no schema change, but the
  key is computable from the public ID, so the link is not only in the
  database. Rotating the secret would also orphan every file.

## Consequences
- Good: storage keys cannot be derived from public IDs; the mapping lives only
  in the database.
- Good: small change, no new table; the public URL and the token check from
  0001 stay unchanged.
- Bad: the key and `audio_file_type` are two audio-related columns on
  `qr_codes`.
- Bad: the backfill touches every existing object, and a failure between copy
  and DB update can leave orphaned objects that need cleanup.
- Bad: if the DB row is lost, the audio file cannot be found again, as the key
  is no longer derivable from the QR code ID.
- Bad: tests asserting paths like `audio/recording/1.webm` must be updated.
