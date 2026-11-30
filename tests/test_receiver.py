"""The receiver (spec 009): the sweep's overlap check, its caller check, and its log lines.

The Cloud Run API and Google's token verifier are replaced by fakes, so these tests need no
network and no credentials.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "receiver"))

import app as receiver  # noqa: E402

JOB = "projects/test-project/locations/test-region1/jobs/sdd-run"
AUDIENCE = "https://sdd-receiver-123.test-region1.run.app"
SWEEP_SA = "sdd-scheduler@test-project.iam.gserviceaccount.com"
TOKEN = "header.payload.signature-7c1e"  # a unique string the log must never contain


def execution(n: str, state: str) -> dict:
    """An execution as the v2 API lists it, in one of the job's states."""
    e = {"name": f"{JOB}/executions/sdd-run-{n}", "createTime": "2026-11-11T10:00:00Z"}
    if state == "pending":
        return e
    e["startTime"] = "2026-11-11T10:00:05Z"
    if state == "running":
        e["runningCount"] = 1
        return e
    e["completionTime"] = "2026-11-11T10:00:50Z"
    e[{"succeeded": "succeededCount", "failed": "failedCount", "cancelled": "cancelledCount"}[state]] = 1
    return e


class FakeApi:
    def __init__(self, executions: list[dict], fail: str | None = None):
        self._executions = executions
        self.fail = fail
        self.runs = 0

    def executions(self) -> list[dict]:
        if self.fail == "list":
            raise receiver.ApiError("GET executions: 503 unavailable")
        return self._executions

    def run(self) -> str:
        if self.fail == "run":
            raise receiver.ApiError("POST :run: 503 unavailable")
        self.runs += 1
        return f"{JOB}/executions/sdd-run-new"


def accept(token, request, audience):
    assert token == TOKEN and audience == AUDIENCE
    return {"iss": "https://accounts.google.com", "aud": audience, "email": SWEEP_SA, "email_verified": True}


@pytest.fixture(autouse=True)
def config(monkeypatch):
    monkeypatch.setenv("JOB", JOB)
    monkeypatch.setenv("AUDIENCE", AUDIENCE)
    monkeypatch.setenv("SWEEP_SA", SWEEP_SA)


def call(api, verify=accept, headers=None, method="post", path="/sweep"):
    client = receiver.create_app(api=api, verify=verify).test_client()
    h = {"Authorization": f"Bearer {TOKEN}"} if headers is None else headers
    return getattr(client, method)(path, headers=h)


def log_lines(capsys) -> list[dict]:
    out = capsys.readouterr().out
    assert TOKEN not in out
    return [json.loads(line) for line in out.splitlines() if line.strip()]


# AC-1: the decision for each state of the job's latest execution.
@pytest.mark.parametrize(
    "executions, starts",
    [
        ([], True),
        ([execution("a", "pending")], False),
        ([execution("a", "running")], False),
        ([execution("a", "succeeded")], True),
        ([execution("a", "failed")], True),
        ([execution("a", "cancelled")], True),
        # an older execution still running under a newer completed one (DEC-44)
        ([execution("b", "succeeded"), execution("a", "running")], False),
    ],
    ids=["none", "pending", "running", "succeeded", "failed", "cancelled", "older-running"],
)
def test_decision(executions, starts):
    api = FakeApi(executions)
    r = call(api)
    assert r.status_code == 200
    assert api.runs == (1 if starts else 0)
    assert r.get_json()["decision"] == ("started" if starts else "skipped")


# R7: one log line per call, naming the execution.
def test_log_started(capsys):
    call(FakeApi([execution("a", "succeeded")]))
    (line,) = log_lines(capsys)
    assert line["decision"] == "started" and line["severity"] == "INFO"
    assert line["execution"] == f"{JOB}/executions/sdd-run-new"


def test_log_skipped(capsys):
    call(FakeApi([execution("a", "running")]))
    (line,) = log_lines(capsys)
    assert line["decision"] == "skipped" and line["severity"] == "INFO"
    assert line["execution"] == f"{JOB}/executions/sdd-run-a"


# AC-4 (R4): only a valid Google-signed token from the sweep's account starts anything.
def claims(**over):
    return {"iss": "https://accounts.google.com", "aud": AUDIENCE, "email": SWEEP_SA, "email_verified": True, **over}


def verify_returning(c):
    return lambda token, request, audience: c


def verify_raising(exc):
    def _verify(token, request, audience):
        raise exc
    return _verify


@pytest.mark.parametrize(
    "headers, verify, status",
    [
        ({}, accept, 401),                                            # no header
        ({"Authorization": f"Basic {TOKEN}"}, accept, 401),           # not Bearer
        (None, verify_raising(ValueError("Token expired")), 401),     # bad signature, aud, exp
        (None, verify_raising(ValueError(f"Wrong number of segments in token: b'{TOKEN}'")), 401),
        (None, verify_raising(receiver.GoogleAuthError("Wrong issuer")), 401),
        (None, verify_returning(claims(email="sdd-run-job@test-project.iam.gserviceaccount.com")), 403),
        (None, verify_returning({k: v for k, v in claims().items() if k != "email"}), 403),
        (None, verify_returning(claims(email_verified=False)), 403),
    ],
    ids=["no-header", "not-bearer", "invalid", "error-quotes-token", "wrong-issuer", "wrong-email", "no-email", "unverified-email"],
)
def test_token_rejected(capsys, headers, verify, status):
    api = FakeApi([])
    r = call(api, verify=verify, headers=headers)
    assert r.status_code == status
    assert api.runs == 0
    (line,) = log_lines(capsys)
    assert line["decision"] == "rejected" and line["severity"] == "WARNING"


def test_token_audience_is_the_receiver():
    seen = {}

    def verify(token, request, audience):
        seen["audience"] = audience
        return claims()

    assert call(FakeApi([]), verify=verify).status_code == 200
    assert seen["audience"] == AUDIENCE


def test_token_certs_unreachable_is_an_error(capsys):
    api = FakeApi([])
    r = call(api, verify=verify_raising(receiver.TransportError("certs: connection reset")))
    assert r.status_code == 502 and api.runs == 0
    (line,) = log_lines(capsys)
    assert line["decision"] == "error" and line["severity"] == "ERROR"


# R7: every request leaves one line, including other routes and API failures.
@pytest.mark.parametrize("method, path, status", [("get", "/sweep", 405), ("post", "/", 404), ("get", "/", 404)])
def test_log_other_routes_rejected(capsys, method, path, status):
    api = FakeApi([])
    r = call(api, method=method, path=path)
    assert r.status_code == status and api.runs == 0
    (line,) = log_lines(capsys)
    assert line["decision"] == "rejected"


@pytest.mark.parametrize("fail", ["list", "run"])
def test_log_api_error(capsys, fail):
    r = call(FakeApi([], fail=fail))
    assert r.status_code == 502
    (line,) = log_lines(capsys)
    assert line["decision"] == "error" and line["severity"] == "ERROR"



# Unexpected failures (A1/G1): one error line with the error's type and text, nothing on stderr.
class Broken(FakeApi):
    def executions(self) -> list[dict]:
        raise ValueError(f"surprise near {TOKEN}")


class NotJson:
    status_code = 200
    text = "<html>oops</html>"

    def json(self):
        raise ValueError("Expecting value: line 1 column 1 (char 0)")


class Session:
    def request(self, method, url, **kw):
        return NotJson()


def offline_run_api() -> receiver.RunApi:
    api = receiver.RunApi.__new__(receiver.RunApi)  # skips google.auth.default()
    api.session, api.job = Session(), JOB
    return api


@pytest.mark.parametrize(
    "case, status, text",
    [
        ("exception", 500, "ValueError: surprise near <token>"),
        ("not-json", 502, "not JSON"),
        ("no-env", 500, "KeyError: 'JOB'"),
    ],
)
def test_log_unexpected_error(capsys, monkeypatch, case, status, text):
    if case == "no-env":
        monkeypatch.delenv("JOB")
    api = {"exception": Broken([]), "not-json": offline_run_api(), "no-env": None}[case]
    r = call(api)
    assert r.status_code == status
    captured = capsys.readouterr()
    assert captured.err == ""
    assert TOKEN not in captured.out
    (line,) = [json.loads(s) for s in captured.out.splitlines() if s.strip()]
    assert line["decision"] == "error" and line["severity"] == "ERROR"
    assert text in line["reason"]

# The image (T3): it boots under gunicorn with its config in env and turns away an unsigned call.
def test_image_rejects_unsigned_call():
    import subprocess
    import time
    import urllib.error
    import urllib.request
    import uuid

    root = Path(__file__).resolve().parent.parent
    tag = "sdd-receiver:test"
    subprocess.run(["docker", "build", "--platform", "linux/amd64", "-q", "-t", tag, str(root / "receiver")],
                   check=True, capture_output=True)
    name = f"sdd-receiver-test-{uuid.uuid4().hex[:8]}"
    subprocess.run(
        ["docker", "run", "-d", "--rm", "--platform", "linux/amd64", "--name", name, "-p", "127.0.0.1::8080",
         "-e", "PORT=8080", "-e", f"JOB={JOB}", "-e", f"AUDIENCE={AUDIENCE}", "-e", f"SWEEP_SA={SWEEP_SA}", tag],
        check=True, capture_output=True,
    )
    try:
        port = subprocess.run(["docker", "port", name, "8080"], check=True, capture_output=True,
                              text=True).stdout.split(":")[-1].strip()
        status = None
        for _ in range(60):
            try:
                urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/sweep", method="POST"))
            except urllib.error.HTTPError as e:
                status = e.code
                break
            except (urllib.error.URLError, ConnectionError):
                time.sleep(0.5)
        assert status == 401
        logs = subprocess.run(["docker", "logs", name], capture_output=True, text=True).stdout
        line = json.loads(next(l for l in logs.splitlines() if l.startswith("{")))
        assert line["decision"] == "rejected" and line["status"] == 401
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)
