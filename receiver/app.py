"""The receiver (specs 009 and 012, DEC-22, DEC-44, DEC-46): starts a run of the job unless one is going.

POST /sweep, called every 6 hours by Cloud Scheduler (DEC-47). POST /webhook, called by GitHub on a push (spec 012):
a delivery with a valid X-Hub-Signature-256 for a push to BRANCH goes through the same check. The receiver keeps no state and never touches
the repository: it reads the job's newest executions from the Cloud Run Admin API v2 and, when
none is still going, starts one. Every request writes exactly one JSON log line.

Configuration comes from env, read per request: JOB (the job's full resource name), AUDIENCE
(the receiver's own URL, the audience the sweep's token is minted for), and SWEEP_SA (the
sweep's service account, the only caller accepted), and for the webhook BRANCH (the configured
branch) and WEBHOOK_SECRET (injected from Secret Manager; a trailing newline is stripped).
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
import sys

from flask import Flask, jsonify, request
from google.auth.exceptions import GoogleAuthError, TransportError
from werkzeug.exceptions import HTTPException

API = "https://run.googleapis.com/v2"
PAGE = 10  # newest executions to look at (DEC-44)


class ApiError(Exception):
    """The Cloud Run API could not be reached or refused a call."""


class RunApi:
    """The two calls the receiver makes, as plain REST with the instance's credentials."""

    def __init__(self, job: str):
        import google.auth
        from google.auth.transport.requests import AuthorizedSession

        creds, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/cloud-platform"])
        self.session = AuthorizedSession(creds)
        self.job = job

    def _call(self, method: str, url: str, **kw) -> dict:
        try:
            r = self.session.request(method, url, timeout=20, **kw)
        except Exception as e:  # network errors, token refresh errors
            raise ApiError(f"{method} {url}: {e}") from e
        if r.status_code >= 300:
            raise ApiError(f"{method} {url}: {r.status_code} {r.text[:300]}")
        try:
            return r.json()
        except ValueError as e:
            raise ApiError(f"{method} {url}: reply is not JSON: {e}; {r.text[:100]}") from e

    def executions(self) -> list[dict]:
        """The job's newest executions, newest first (the API's documented order)."""
        return self._call("GET", f"{API}/{self.job}/executions", params={"pageSize": PAGE}).get("executions", [])

    def run(self) -> str:
        """Start one execution; its name, from the long-running operation's metadata."""
        op = self._call("POST", f"{API}/{self.job}:run", json={})
        return op.get("metadata", {}).get("name") or op.get("name", "")


def busy(executions: list[dict]) -> dict | None:
    """The first execution that is still going: pending or running, so not completed yet."""
    return next((e for e in executions if not e.get("completionTime")), None)


SEVERITY = {"started": "INFO", "skipped": "INFO", "ignored": "INFO", "rejected": "WARNING", "error": "ERROR"}


def log(decision: str, message: str, **fields) -> None:
    """One structured line for Cloud Logging (severity and message are lifted out)."""
    entry = {"severity": SEVERITY[decision], "message": message, "decision": decision, **fields}
    print(json.dumps(entry), file=sys.stdout, flush=True)


def google_verify(token: str, req, audience: str) -> dict:
    """Google's check: signature, expiry, issuer, and audience (google-auth 2.62)."""
    from google.oauth2 import id_token

    return id_token.verify_oauth2_token(token, req, audience=audience)


def google_request():
    from google.auth.transport.requests import Request

    return Request()


def check_caller(header: str | None, verify, audience: str, sweep_sa: str) -> tuple[int, str, str | None]:
    """(0, "", email) for the sweep's account; otherwise the reply status and the reason (R4).

    401: no token, or one that fails Google's check. 403: a valid token from another account.
    502: Google's certificates could not be fetched, so nothing can be decided. The token itself
    never leaves this function.
    """
    if not header or not header.startswith("Bearer "):
        return 401, "no bearer token", None
    token = header[len("Bearer "):]
    # google-auth can quote the token in its errors ("Wrong number of segments in token: ...").
    scrub = lambda e: str(e).replace(token, "<token>")[:200]  # noqa: E731
    try:
        c = verify(token, google_request(), audience)
    except TransportError as e:
        return 502, f"could not fetch Google's certificates: {scrub(e)}", None
    except (ValueError, GoogleAuthError) as e:
        return 401, f"invalid token: {scrub(e)}", None
    email = c.get("email")
    if email != sweep_sa or c.get("email_verified") is not True:
        return 403, "token is not from the sweep's account", email
    return 0, "", email


def sweep(api, **fields) -> tuple[int, dict]:
    """Start one execution unless one is going (R1, R2). fields go on the log line (the webhook's)."""
    try:
        if callable(api):
            api = api()  # built only when needed, so ignored deliveries fetch no credentials (012)
        going = busy(api.executions())
        if going:
            log("skipped", f"skipped: {going['name']} is still going", execution=going["name"], **fields)
            return 200, {"decision": "skipped", "execution": going["name"]}
        name = api.run()
    except ApiError as e:
        log("error", f"could not reach the job: {e}", reason=str(e), **fields)
        return 502, {"decision": "error"}
    log("started", f"started {name}", execution=name, **fields)
    return 200, {"decision": "started", "execution": name}


SIGNATURE = re.compile(r"sha256=[0-9a-f]{64}")
HEADER_MAX = 100  # caller-supplied header values on log lines (012 A1/G3)


def clip(value: str | None) -> str | None:
    """A header value as logged: at most HEADER_MAX characters, since any caller can send one."""
    return value if value is None else value[:HEADER_MAX]


def signature_ok(secret: bytes, body: bytes, header: str | None) -> bool:
    """GitHub's check: X-Hub-Signature-256 is sha256=<hex HMAC-SHA256 of the raw body> (012 R4)."""
    if not header or not SIGNATURE.fullmatch(header):
        return False
    expected = "sha256=" + hmac.new(secret, body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, header)


def signature_problem(header: str | None) -> str:
    if not header:
        return "no signature"
    return "signature mismatch" if SIGNATURE.fullmatch(header) else "malformed signature"


def route(event: str | None, payload, branch: str) -> tuple[bool, str]:
    """(True, ref) for a push to the configured branch; otherwise (False, why it is ignored) (012 R3)."""
    if event != "push":
        return False, f"event {event or 'none'}"
    if not isinstance(payload, dict):
        return False, "body is not a JSON object"
    ref = payload.get("ref")
    if ref != f"refs/heads/{branch}":
        return False, f"push to {ref}"
    if payload.get("deleted"):
        return False, f"{ref} deleted"
    return True, ref


def create_app(api=None, verify=None) -> Flask:
    """api and verify replace the Cloud Run API and Google's token check in tests."""
    app = Flask(__name__)

    @app.post("/sweep")
    def sweep_route():
        status, reason, email = check_caller(
            request.headers.get("Authorization"),
            verify or google_verify,
            os.environ["AUDIENCE"],
            os.environ["SWEEP_SA"],
        )
        if status == 502:
            log("error", reason, reason=reason)
            return jsonify({"decision": "error"}), 502
        if status:
            log("rejected", f"rejected: {reason}", reason=reason, status=status, caller=email)
            return jsonify({"decision": "rejected"}), status
        status, body = sweep(api or RunApi(os.environ["JOB"]))
        return jsonify(body), status

    @app.post("/webhook")
    def webhook_route():
        event = clip(request.headers.get("X-GitHub-Event"))
        delivery = clip(request.headers.get("X-GitHub-Delivery"))
        header = request.headers.get("X-Hub-Signature-256")
        secret = os.environ.get("WEBHOOK_SECRET", "").rstrip("\r\n")
        if not secret:
            log("error", "failed: WEBHOOK_SECRET is not set", reason="no webhook secret", status=500, delivery=delivery)
            return jsonify({"decision": "error"}), 500
        body = request.get_data()
        if not signature_ok(secret.encode(), body, header):
            reason = signature_problem(header)
            log("rejected", f"rejected: {reason}", reason=reason, status=401, event=event, delivery=delivery)
            return jsonify({"decision": "rejected"}), 401
        try:
            payload = json.loads(body)
        except ValueError:
            payload = None
        ref = payload.get("ref") if isinstance(payload, dict) else None
        go, why = route(event, payload, os.environ["BRANCH"])
        if not go:
            log("ignored", f"ignored: {why}", reason=why, event=event, ref=ref, delivery=delivery)
            return jsonify({"decision": "ignored"}), 200
        status, out = sweep(api or (lambda: RunApi(os.environ["JOB"])), event=event, ref=ref, delivery=delivery)
        return jsonify(out), status

    # Flask's own traceback would be a second, unscrubbed line; the error line below names the error.
    app.log_exception = lambda exc_info: None

    # Every other route and method: one rejected line too (R7). An unexpected failure arrives here as
    # a 500 carrying the original exception: one error line with its type and text (A1/G1).
    @app.errorhandler(HTTPException)
    def other(e: HTTPException):
        if e.code is not None and e.code >= 500:
            cause = getattr(e, "original_exception", None) or e
            reason = f"{type(cause).__name__}: {cause}"
            header = request.headers.get("Authorization", "")
            token = header[len("Bearer "):] if header.startswith("Bearer ") else ""
            if token:
                reason = reason.replace(token, "<token>")
            log("error", f"failed: {reason[:300]}", reason=reason[:300], status=e.code)
            return jsonify({"decision": "error"}), e.code
        log("rejected", f"rejected: {request.method} {request.path} ({e.code})", reason=e.name, status=e.code)
        return jsonify({"decision": "rejected"}), e.code

    return app
