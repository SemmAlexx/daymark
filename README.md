# Daymark

An original Android app for a small service team to record site visits without a connection, keep completed reports unchanged, and hand a PDF to the next person.

**Android application, Flutter/Dart, native SQLite, an optional owned Python reference API.** A self-directed portfolio product developed with AI assistance and synthetic visits, not a client deployment. No store listing or iOS build is claimed.

[Installable Android APK](https://github.com/SemmAlexx/daymark/releases/tag/v1.0.0) · [Recorded Android evidence](https://semmalexx.github.io/daymark/) · [Actual native verification](docs/ANDROID_VERIFICATION.json)

![Actual Android emulator captures](docs/images/overview.jpg)

## What works

- Schedule visits, record six checklist outcomes and follow-up notes, and save durable local drafts.
- Complete a visit into an immutable report. Corrections require a reason and create separate revisions.
- Generate and cache real PDF and JSON exports. Android's file picker lets the operator choose the destination.
- Work offline by default. Explicit sync pairs only with the included local reference receiver; its token stays in memory.
- Recover uncertain uploads by checking persisted receipts before uploading again. The receiver includes a reproducible commit-before-HTTP-504 rehearsal.
- Inspect local events, hashes and matching receipts. These detect changed bytes; they are not digital signatures or compliance certification.

## Run on Android

Prerequisites: Flutter **3.44.5** / Dart **3.12.2**, JDK **21**, Android SDK **36**, a device/emulator running Android **8.0 / API 26 or newer**.

```sh
flutter pub get --enforce-lockfile
flutter run -d YOUR_ANDROID_DEVICE
```

The app creates three synthetic starter visits once. New visits, drafts, reports and PDF bytes stay on that device. Removing the app removes its workspace; Android backup is disabled. Export reports before uninstalling. The app does not encrypt device storage. Pairing tokens are not stored or exported.

Build an installable release-mode portfolio APK:

```sh
python3 scripts/build_android.py
adb install build/app/outputs/flutter-apk/app-release.apk
```

The helper generates a dedicated private portfolio signing key in ignored `.artifacts/signing/`. Preserve it privately for compatible updates. It is not a Play Store production key. Never commit it or its password. Universal APK targets ARM64 and x86_64.

## Optional local receiver

```sh
python3.13 -m venv .venv
.venv/bin/python -m pip install --require-hashes -r backend/requirements-dev.lock
.venv/bin/python -m uvicorn backend.app:create_app --factory --host 127.0.0.1 --port 8960
```

The receiver creates `.daymark/reference-token` with owner-only permissions. In **Device**, turn off **Work offline**, choose **Pair**, and enter `http://10.0.2.2:8960` on the Android emulator plus this local token. Use **Reports → Sync now**. Re-pair after app restart. The loopback-only receiver refuses browser-origin requests; the app accepts only explicit loopback addresses. This is a bounded local handover, not a deployed fleet backend or third-party CRM integration. No public API, remote physical-device configuration or production authentication is supplied.

Limits: 200 visits, 400 completed revisions, 300 recent journal events, at most 10 reports per explicit sync. Fixed six-item checklist. No photos, maps, push notifications, background sync, multi-user login, scheduling engine, billing or cross-device conflict merge. A PDF is a service handover record, not an inspection certificate.

## Verification

Verified: **30 Flutter unit/widget cases**, **16 Python receiver cases**, and **two actual Android API 36 emulator scenarios with 17 checkpoints**. The native scenarios use Android SQLite and a real local HTTP receiver; they verify commit-before-504 receipt recovery and an actual package force-stop/relaunch. The original report/PDF digests, separate revision receipts and saved draft survive. No workspace restore is used. See [captured proof and provenance](docs/ANDROID_VERIFICATION.json) and the [actual Android-generated PDF](showcase/actual-android-report.pdf).

The installable release-mode APK is signed with a dedicated private portfolio key. Tests used an Android emulator; a physical-device matrix, iOS and store publication are outside this release. The browser viewer contains the recorded post-restart synthetic workspace, is read-only and performs no API writes. Its PDF downloads are generated from those sealed payloads; the separate native PDF example retains its original cached bytes.

```sh
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
.venv/bin/python -m pytest backend -q
.venv/bin/ruff check backend scripts
.venv/bin/ruff format --check backend scripts
```

CI runs real Android scenarios with `scripts/run_native_ci.py`. It is restricted to CI; local UI verification uses the connected computer. Test credentials are temporary; test-only debug packages are not release assets.

## Licence and source boundaries

Original source/UI/synthetic fixtures: [MIT](LICENSE). Exact installed dependencies: [DEPENDENCY_INVENTORY.json](docs/DEPENDENCY_INVENTORY.json). Upstream texts: [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt). [Android runtime graph](docs/ANDROID_RUNTIME_INVENTORY.json) and [Android notices](docs/ANDROID_THIRD_PARTY_NOTICES.txt) accompany the binary. Bundled Roboto retains its Apache licence. Flutter-generated `NOTICES.Z` and in-app open-source licences accompany builds. Android system SQLite is device-provided.

Private keys, pairing tokens, databases, SDKs/caches, APKs and builds are excluded from source control. No customer data, private original project code or V5 artifacts are included.
