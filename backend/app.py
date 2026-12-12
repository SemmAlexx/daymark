"""Owned local reference receiver. No production or third-party account is implied."""

import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
from contextlib import contextmanager
from datetime import UTC, datetime
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse

CHECKS = {"access", "workspace", "equipment", "supplies", "handover", "followup"}
UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")


def canonical(value):
    return (
        json.dumps(
            value,
            sort_keys=True,
            separators=(",", ":"),
            ensure_ascii=False,
            allow_nan=False,
        )
        .replace("\u2028", "\\u2028")
        .replace("\u2029", "\\u2029")
    )


def sha(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def field(value, name, minimum, maximum):
    if (
        not isinstance(value, str)
        or not minimum <= len(value.strip()) <= maximum
        or any(ord(c) < 32 and c not in "\n\t" for c in value)
    ):
        raise ValueError(f"{name} has an invalid length or control character.")


def validate(report):
    if not isinstance(report, dict) or set(report) != {
        "contract",
        "reportId",
        "visitId",
        "revision",
        "site",
        "contact",
        "date",
        "completedAt",
        "summary",
        "checks",
    }:
        raise ValueError("Unexpected report fields.")
    if (
        report["contract"] != "daymark-visit-v1"
        or not UUID.fullmatch(str(report["reportId"]))
        or not UUID.fullmatch(str(report["visitId"]))
        or type(report["revision"]) is not int
        or not 1 <= report["revision"] <= 400
    ):
        raise ValueError("Invalid report identity or revision.")
    field(report["site"], "Site", 3, 100)
    field(report["contact"], "Contact", 0, 100)
    field(report["summary"], "Summary", 10, 1000)
    date = datetime.strptime(report["date"], "%Y-%m-%d").date()

    if date.isoformat() != report["date"]:
        raise ValueError("Use the YYYY-MM-DD date format.")
    stamp = datetime.fromisoformat(report["completedAt"])
    if stamp.tzinfo is None or stamp.utcoffset().total_seconds() != 0:
        raise ValueError("Completion time must include UTC.")
    checks = report["checks"]
    if (
        not isinstance(checks, list)
        or len(checks) != 6
        or {c.get("id") for c in checks if isinstance(c, dict)} != CHECKS
    ):
        raise ValueError("Six unique checklist entries are required.")
    for check in checks:
        if (
            not isinstance(check, dict)
            or set(check) != {"id", "outcome", "note"}
            or check["outcome"] not in {"okay", "followup", "na"}
        ):
            raise ValueError("Invalid check outcome.")
        field(check["note"], "Check note", 8 if check["outcome"] == "followup" else 0, 500)
    if len(canonical(report).encode()) > 32768:
        raise ValueError("Report exceeds 32 KiB.")


def create_app(home=None):
    root = Path(home or os.environ.get("DAYMARK_HOME", ".daymark"))
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    token_path = root / "reference-token"
    if not token_path.exists():
        with token_path.open("x") as f:
            f.write(secrets.token_urlsafe(32))
        token_path.chmod(0o600)
    token = token_path.read_text().strip()
    path = root / "receiver.sqlite"

    @contextmanager
    def connection():
        con = sqlite3.connect(path, timeout=5)
        con.row_factory = sqlite3.Row
        con.execute("PRAGMA journal_mode=WAL")
        con.execute("PRAGMA synchronous=FULL")
        path.chmod(0o600)
        try:
            with con:
                yield con
        finally:
            con.close()

    with connection() as con:
        con.executescript(
            "CREATE TABLE IF NOT EXISTS reports(id TEXT PRIMARY KEY,payload TEXT,hash TEXT,receipt TEXT);CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT);"
        )
        con.execute(
            "INSERT OR IGNORE INTO settings VALUES('instance',?)",
            (secrets.token_hex(16),),
        )
        server = con.execute("SELECT value FROM settings WHERE key='instance'").fetchone()[0]
    app = FastAPI(title="Daymark owned local reference API", docs_url=None, redoc_url=None)

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if request.url.hostname not in {
            "127.0.0.1",
            "localhost",
            "10.0.2.2",
            "testserver",
        } or request.headers.get("origin"):
            return JSONResponse({"detail": "Local native clients only."}, status_code=403)
        if request.url.path != "/health" and not hmac.compare_digest(
            request.headers.get("authorization", ""), "Bearer " + token
        ):
            return JSONResponse({"detail": "Pairing token required."}, status_code=401)
        if request.method in {"PUT", "POST"}:
            if request.headers.get("content-type", "").split(";")[0] != "application/json":
                return JSONResponse({"detail": "JSON required."}, status_code=415)
            chunks = []
            size = 0
            async for chunk in request.stream():
                size += len(chunk)
                if size > 65536:
                    return JSONResponse({"detail": "Body exceeds 64 KiB."}, status_code=413)
                chunks.append(chunk)
            request._body = b"".join(chunks)
        result = await call_next(request)
        result.headers["Cache-Control"] = "no-store"
        result.headers["X-Content-Type-Options"] = "nosniff"
        return result

    @app.get("/health")
    def health():
        return {"name": "Daymark", "ready": True, "scope": "owned_local_reference_api"}

    @app.get("/v1/ping")
    def ping():
        return {"contract": "daymark-reference-v1", "serverId": server}

    @app.get("/v1/receipts/{report_id}")
    def receipt(report_id: str):
        with connection() as con:
            row = con.execute("SELECT receipt FROM reports WHERE id=?", (report_id,)).fetchone()
            if not row:
                raise HTTPException(404, "No committed report receipt.")
            return json.loads(row[0])

    @app.put("/v1/reports/{report_id}")
    async def receive(report_id: str, request: Request):
        try:
            body = await request.json()
            if not isinstance(body, dict) or set(body) != {"payload", "sha256"}:
                raise ValueError("Expected payload and sha256.")
            validate(body["payload"])
            if body["payload"]["reportId"] != report_id or body["sha256"] != sha(body["payload"]):
                raise ValueError("Report identity or digest does not match.")
        except (ValueError, TypeError, KeyError, AssertionError, AttributeError) as exc:
            raise HTTPException(422, str(exc)) from exc
        with connection() as con:
            con.execute("BEGIN IMMEDIATE")
            row = con.execute("SELECT * FROM reports WHERE id=?", (report_id,)).fetchone()
            if row:
                if row["hash"] != body["sha256"]:
                    raise HTTPException(
                        409, "This report ID already binds another immutable payload."
                    )
                return json.loads(row["receipt"])
            if con.execute("SELECT count(*) FROM reports").fetchone()[0] >= 400:
                raise HTTPException(409, "Reference receiver is limited to 400 reports.")
            receipt = {
                "reportId": report_id,
                "sha256": body["sha256"],
                "receivedAt": datetime.now(UTC).isoformat(),
                "serverId": server,
            }
            con.execute(
                "INSERT INTO reports VALUES(?,?,?,?)",
                (
                    report_id,
                    canonical(body["payload"]),
                    body["sha256"],
                    canonical(receipt),
                ),
            )
            fault = con.execute("SELECT value FROM settings WHERE key='fault'").fetchone()
            if fault and fault[0] == "lost_ack":
                con.execute("DELETE FROM settings WHERE key='fault'")
            con.commit()
            if fault and fault[0] == "lost_ack":
                return JSONResponse(
                    {"detail": "Owned lost-ack rehearsal: report committed before HTTP 504."},
                    status_code=504,
                )
            return receipt

    @app.post("/v1/rehearsal")
    async def rehearsal(request: Request):
        body = await request.json()
        if body not in [{"fault": "none"}, {"fault": "lost_ack"}]:
            raise HTTPException(422, "Use none or lost_ack.")
        with connection() as con:
            con.execute("INSERT OR REPLACE INTO settings VALUES('fault',?)", (body["fault"],))
        return body

    return app
