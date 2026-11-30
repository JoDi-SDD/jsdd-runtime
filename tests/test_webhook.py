"""The receiver's webhook path (spec 012): the signature check, the delivery filter, and its log lines.

The Cloud Run API is a fake, as in tests/test_receiver.py, so these tests need no network and no
credentials. Deliveries are signed here with the same HMAC GitHub uses.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "receiver"))

import app as receiver  # noqa: E402
from test_receiver import JOB, FakeApi, execution  # noqa: E402

SECRET = "webhook-secret-5b9e1f"  # a unique string no reply or log line may contain
BRANCH = "main"


@pytest.fixture(autouse=True)
def config(monkeypatch):
    monkeypatch.setenv("JOB", JOB)
    monkeypatch.setenv("BRANCH", BRANCH)
    monkeypatch.setenv("WEBHOOK_SECRET", SECRET + "\n")  # a trailing newline is stripped


def sign(body: bytes, secret: str = SECRET) -> str:
    return "sha256=" + hmac.new(secret.encode(), body, hashlib.sha256).hexdigest()


def push(ref: str = f"refs/heads/{BRANCH}", **over) -> bytes:
    return json.dumps({"ref": ref, "before": "a" * 40, "after": "b" * 40, "deleted": False, **over}).encode()


def deliver(api, body: bytes, signature: str | None = "valid", event: str = "push", delivery: str = "d-1"):
    headers = {"X-GitHub-Event": event, "X-GitHub-Delivery": delivery, "Content-Type": "application/json"}
    if signature == "valid":
        headers["X-Hub-Signature-256"] = sign(body)
    elif signature is not None:
        headers["X-Hub-Signature-256"] = signature
    client = receiver.create_app(api=api).test_client()
    return client.post("/webhook", data=body, headers=headers)


def lines(capsys, secret_free_of: bytes = b"") -> list[dict]:
    out = capsys.readouterr().out
    assert SECRET not in out
    if secret_free_of:
        assert sign(secret_free_of)[len("sha256="):] not in out
    return [json.loads(line) for line in out.splitlines() if line.strip()]


# AC-1: GitHub's own test vector (docs: validating webhook deliveries).
def test_signature_github_vector():
    sig = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
    assert receiver.signature_ok(b"It's a Secret to Everybody", b"Hello, World!", sig)
    assert not receiver.signature_ok(b"It's a Secret to Everybody", b"Hello, World?", sig)


# AC-1 (R4): only a valid signature for the exact body gets past; nothing reveals the secret or digest.
@pytest.mark.parametrize(
    "signature, accepted",
    [
        ("valid", True),
        (None, False),
        ("sha1=" + "0" * 40, False),
        ("sha256=" + "z" * 64, False),
        ("sha256=", False),
        ("other-secret", False),
        ("changed-body", False),
    ],
    ids=["valid", "none", "sha1", "non-hex", "empty", "other-secret", "changed-body"],
)
def test_signature(signature, accepted, capsys):
    body = push()
    if signature == "other-secret":
        signature = sign(body, "not-the-secret")
    elif signature == "changed-body":
        signature = sign(push(after="c" * 40))
    api = FakeApi([])
    r = deliver(api, body, signature)
    assert api.runs == (1 if accepted else 0)
    assert r.status_code == (200 if accepted else 401)
    text = r.get_data(as_text=True)
    assert SECRET not in text and sign(body)[len("sha256="):] not in text
    (line,) = lines(capsys, secret_free_of=body)
    assert line["decision"] == ("started" if accepted else "rejected")
    assert line["delivery"] == "d-1"


def test_signature_missing_secret_is_an_error(monkeypatch, capsys):
    monkeypatch.setenv("WEBHOOK_SECRET", "")
    api = FakeApi([])
    body = push()
    r = deliver(api, body, sign(body, ""))
    assert r.status_code == 500 and api.runs == 0
    (line,) = lines(capsys)
    assert line["decision"] == "error" and line["severity"] == "ERROR"


# AC-2 (R1, R2, R3, R8): only a push to the configured branch reaches the overlap check.
@pytest.mark.parametrize(
    "event, body, executions, decision, runs",
    [
        ("push", push(), [], "started", 1),
        ("push", push(), [execution("a", "pending")], "skipped", 0),
        ("push", push(), [execution("a", "running")], "skipped", 0),
        ("push", push("refs/heads/autopilot/012-x"), [], "ignored", 0),
        ("push", push("refs/tags/v1"), [], "ignored", 0),
        ("push", push(deleted=True, after="0" * 40), [], "ignored", 0),
        ("ping", json.dumps({"zen": "Keep it logically awesome.", "hook_id": 1}).encode(), [], "ignored", 0),
        ("issues", json.dumps({"action": "opened"}).encode(), [], "ignored", 0),
        ("push", b"not json", [], "ignored", 0),
    ],
    ids=["main-none", "main-pending", "main-running", "run-branch", "tag", "deleted", "ping", "issues", "not-json"],
)
def test_route(event, body, executions, decision, runs, capsys):
    api = FakeApi(executions)
    r = deliver(api, body, event=event, delivery=f"d-{event}")
    assert r.status_code == 200
    assert api.runs == runs
    assert r.get_json()["decision"] == decision
    (line,) = lines(capsys, secret_free_of=body)
    assert line["decision"] == decision and line["severity"] == "INFO"
    assert line["event"] == event and line["delivery"] == f"d-{event}"
    if event == "push" and body != b"not json":
        assert line["ref"] == json.loads(body)["ref"]
    if decision == "started":
        assert line["execution"] == f"{JOB}/executions/sdd-run-new"
    if decision == "skipped":
        assert line["execution"] == f"{JOB}/executions/sdd-run-a"


# R8: a job API failure on the webhook path is one error line, and starts nothing.
def test_route_api_error(capsys):
    api = FakeApi([], fail="list")
    r = deliver(api, push())
    assert r.status_code == 502 and api.runs == 0
    (line,) = lines(capsys)
    assert line["decision"] == "error" and line["delivery"] == "d-1" and line["ref"] == "refs/heads/main"


# Decision 7: an ignored delivery never builds the Run API (no credentials on that path).
def test_ignored_builds_no_api(monkeypatch, capsys):
    def boom(job):
        raise AssertionError("RunApi built for an ignored delivery")

    monkeypatch.setattr(receiver, "RunApi", boom)
    r = deliver(None, push("refs/heads/other"))
    assert r.status_code == 200 and r.get_json()["decision"] == "ignored"


# A1/G3 (R4, R8): an unsigned caller's headers are clipped to 100 characters on the lines it can reach.
@pytest.mark.parametrize("secret", [SECRET, ""], ids=["rejected", "missing-secret"])
def test_long_headers_are_clipped(secret, monkeypatch, capsys):
    monkeypatch.setenv("WEBHOOK_SECRET", secret)
    api = FakeApi([])
    deliver(api, push(), signature=None, event="e" * 5000, delivery="d" * 5000)
    (line,) = lines(capsys)
    assert line["decision"] == ("rejected" if secret else "error")
    assert line["delivery"] == "d" * 100
    if secret:
        assert line["event"] == "e" * 100
    assert api.runs == 0
