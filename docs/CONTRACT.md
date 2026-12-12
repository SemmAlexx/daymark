# Device and receiver contract

Daymark v1 is one Android device's bounded service visit workspace. Its six checklist IDs are `access`, `workspace`, `equipment`, `supplies`, `handover`, `followup`; outcomes are `okay`, `followup`, `na`. All must be answered before completion. Follow-up notes require 8–500 characters, summaries 10–1,000, site names 3–100. Dates must be real ISO calendar dates. A revision reason requires 8–300 characters.

## Local consistency

Native Android uses `sqflite`, the device SQLite engine, WAL, foreign keys and synchronous FULL. Saving checks the draft's version; an older editor cannot overwrite a newer save. Completion atomically changes the visit and inserts its immutable report. A unique visit/revision pair prevents duplicate completion. Revisions preserve visit identity, create new report IDs and retain previous sealed bodies.

SHA-256 covers compact, recursively key-sorted UTF-8 JSON with U+2028/U+2029 escaped. Dart and the Python receiver use the same canonical encoding. Reading completed reports verifies their saved digests. Export bytes have separate hashes. These are integrity checks, not authenticated signatures, encryption or proof against an attacker who can replace both records and hashes. App storage is not encrypted by Daymark; removing the app removes it. Export beforehand.

## Explicit handover

Work offline is on by default. Pairing accepts only explicit local URLs on ports 1024–65535 and a temporary bearer token; no redirects, URL credentials, queries or remote hosts. `10.0.2.2` reaches the host from an Android emulator. The receiver binds loopback and rejects foreign Hosts and all browser Origin requests. Its token file is owner-readable only. App credentials live in memory, are absent from exports, and must be entered again after restart. No background service or implicit reconnection runs.

- `GET /health` — public local liveness.
- `GET /v1/ping` — authenticated receiver identity and contract.
- `GET /v1/receipts/{reportId}` — authenticated persisted receipt, or 404.
- `PUT /v1/reports/{reportId}` — exact immutable report plus hash; one transaction stores report and receipt. Identical replay returns the same receipt; a different body under the same ID returns 409.
- `POST /v1/rehearsal` with `{"fault":"lost_ack"}` — arm one owned commit-before-504 rehearsal. This is a developer demonstration endpoint, not a production fault control.

Sync handles at most ten queued reports. It checks for a receipt first and uploads only after 404. The receipt must match report ID, content hash and the paired server identity. Timeouts, malformed replies, unreachable services and failed acknowledgements retain the report locally; another explicit sync can reconcile the existing receipt without another PUT. At most one sync runs at a time. The API limits bodies to 64 KiB and validates the report shape/metadata; responses are bounded to 64 KiB with five-second request timeouts.

Limits: 200 visits, 400 completed revisions per local workspace/receiver, 300 newest journal entries, 1 MB cached export. There is no pagination/archive UI, checklist customization, multi-device merge, distributed identity/authentication or automatic recovery scheduler. Replacing a receiver database changes its server identity and requires explicit re-pairing. This local reference API does not establish equivalence to any external service.

## Browser evidence

The browser build uses captured, synthetic Android records in read-only mode. Creating/saving/revising/syncing records is disabled. It makes no API writes and does not emulate native SQLite. PDF/JSON downloads are generated from the captured sealed payloads; a regenerated PDF's file hash need not equal the cached native PDF because PDF file metadata can differ. The separately included actual Android PDF retains its captured bytes and digest. Snapshot dates and receipts are the recorded device values, not live server activity.
