import sqlite3

import pytest
from fastapi.testclient import TestClient

from backend.app import CHECKS, create_app, sha

REPORT = "aaaabbbb-1111-4111-8111-111122223333"
VISIT = "aaaabbbb-2222-4222-8222-111122223333"


def payload():
    return {
        "contract": "daymark-visit-v1",
        "reportId": REPORT,
        "visitId": VISIT,
        "revision": 1,
        "site": "Morrow House",
        "contact": "Jamie Lee",
        "date": "2026-12-12",
        "completedAt": "2026-12-12T08:30:00.123456Z",
        "summary": "Original synthetic site visit recorded with a complete handover.",
        "checks": [{"id": key, "outcome": "okay", "note": ""} for key in sorted(CHECKS)],
    }


@pytest.fixture
def reference(tmp_path):
    app = create_app(tmp_path)
    with TestClient(app) as client:
        yield (
            client,
            {"Authorization": "Bearer " + (tmp_path / "reference-token").read_text()},
            tmp_path,
        )


def send(client, headers, body):
    return client.put(
        "/v1/reports/" + REPORT,
        json={"payload": body, "sha256": sha(body)},
        headers=headers,
    )


def test_receipt_requires_actual_pairing_token(reference):
    c, h, _ = reference
    assert c.get("/health").status_code == 200
    assert c.get("/v1/ping").status_code == 401
    assert c.get("/v1/ping", headers=h).status_code == 200


def test_exact_duplicate_returns_one_durable_receipt(reference):
    c, h, root = reference
    first = send(c, h, payload())
    assert first.status_code == 200
    second = send(c, h, payload())
    assert second.json() == first.json()
    assert c.get("/v1/receipts/" + REPORT, headers=h).json() == first.json()
    with sqlite3.connect(root / "receiver.sqlite") as con:
        assert con.execute("SELECT count(*) FROM reports").fetchone()[0] == 1


def test_same_report_identity_cannot_overwrite_another_body(reference):
    c, h, _ = reference
    first = send(c, h, payload()).json()
    new = payload()
    new["summary"] = "A different body cannot overwrite an immutable original report."
    assert send(c, h, new).status_code == 409
    assert c.get("/v1/receipts/" + REPORT, headers=h).json() == first


def test_lost_ack_rehearsal_commits_before_504(reference):
    c, h, _ = reference
    assert c.post("/v1/rehearsal", json={"fault": "lost_ack"}, headers=h).status_code == 200
    assert send(c, h, payload()).status_code == 504
    receipt = c.get("/v1/receipts/" + REPORT, headers=h)
    assert receipt.status_code == 200
    assert receipt.json()["sha256"] == sha(payload())
    assert send(c, h, payload()).json() == receipt.json()


@pytest.mark.parametrize(
    "change",
    [
        {"summary": "short"},
        {"date": "2026-02-30"},
        {"date": "2026-1-1"},
        {"revision": True},
        {"revision": 0},
        {"reportId": "not-a-uuid"},
        {"extra": "not-in-contract"},
        {"completedAt": "2026-12-12T08:30:00"},
    ],
)
def test_invalid_report_has_no_committed_receipt(reference, change):
    c, h, _ = reference
    assert send(c, h, {**payload(), **change}).status_code == 422
    assert c.get("/v1/receipts/" + REPORT, headers=h).status_code == 404


def test_followup_requires_note_and_all_six_unique_checks(reference):
    c, h, _ = reference
    p = payload()
    p["checks"][0]["outcome"] = "followup"
    assert send(c, h, p).status_code == 422
    p["checks"][0]["note"] = "A replacement access badge is needed."
    assert send(c, h, p).status_code == 200


def test_digest_mismatch_is_rejected(reference):
    c, h, _ = reference
    assert (
        c.put(
            "/v1/reports/" + REPORT,
            json={"payload": payload(), "sha256": "not-the-body-digest"},
            headers=h,
        ).status_code
        == 422
    )


def test_foreign_origin_and_large_body_are_rejected(reference):
    c, h, _ = reference
    assert c.get("/v1/ping", headers={**h, "Origin": "https://foreign.example"}).status_code == 403
    assert (
        c.put(
            "/v1/reports/" + REPORT,
            content="x" * 70000,
            headers={**h, "Content-Type": "application/json"},
        ).status_code
        == 413
    )


def test_pairing_secret_is_not_a_report_or_receipt_field(reference):
    c, h, root = reference
    receipt = send(c, h, payload())
    assert (root / "reference-token").read_text() not in receipt.text
    assert set(receipt.json()) == {"reportId", "sha256", "receivedAt", "serverId"}
