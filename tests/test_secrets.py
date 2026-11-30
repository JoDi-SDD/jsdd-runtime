"""No secrets in the image or the repository (spec 006, AC-6; FR-CFG-02)."""

import json
import re
import subprocess
import tarfile
import tempfile

from conftest import ROOT, SENTINEL_CLAUDE, SENTINEL_GH

TOKEN_VARS = ("CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY", "GH_TOKEN", "GITHUB_TOKEN")

# Real token shapes: a Claude setup token or API key, GitHub classic and fine-grained tokens, and
# Google access tokens, refresh tokens, API keys, and service account keys (spec 007).
TOKEN_SHAPES = (
    r"sk-ant-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}"
    r"|ya29\.[A-Za-z0-9_-]{20,}|1//0[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{35}|\"private_key\":"
)


def inspect(image: str, fmt: str) -> str:
    return subprocess.run(
        ["docker", "image", "inspect", image, "--format", fmt],
        capture_output=True, text=True, check=True,
    ).stdout


# (a) The image's configuration and build history set no token.
def test_image_env_sets_no_token(image):
    env = json.loads(inspect(image, "{{json .Config.Env}}"))
    names = {e.split("=", 1)[0] for e in env}
    assert not names & set(TOKEN_VARS), names & set(TOKEN_VARS)


def test_image_history_sets_no_token(image):
    history = subprocess.run(
        ["docker", "history", "--no-trunc", "--format", "{{.CreatedBy}}", image],
        capture_output=True, text=True, check=True,
    ).stdout
    for var in TOKEN_VARS:
        assert not re.search(rf"\b{var}=\S", history), f"the build sets {var}"


# (b) A full run with tokens writes neither token into the container's files.
def test_a_run_writes_no_token_to_disk(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(), mounts=fx.mounts, keep=True)
    assert (fx.dir / "claude-args").exists(), (r.code, r.err)

    # Only files the run added or changed can hold a token: the image never saw one.
    diff = subprocess.run(["docker", "diff", r.name], capture_output=True, text=True, check=True).stdout
    changed = {line[2:].removeprefix("/") for line in diff.splitlines() if line[:1] in "AC"}
    assert "home/runner/.gitconfig" in changed
    assert "home/runner/work/.git/config" in changed

    hits = []
    with tempfile.TemporaryFile() as f:
        subprocess.run(["docker", "export", r.name], stdout=f, check=True)
        f.seek(0)
        with tarfile.open(fileobj=f) as tar:
            for m in tar:
                if m.isfile() and m.name.removeprefix("./") in changed:
                    data = tar.extractfile(m).read()
                    for secret in (SENTINEL_CLAUDE, SENTINEL_GH):
                        if secret.encode() in data:
                            hits.append((m.name, secret))
    assert not hits, hits


# (c) No file in the repository holds a real token.
def test_repository_holds_no_token():
    p = subprocess.run(
        # --no-index: also works in a copy with no .git (scripts/check-clean.sh)
        ["git", "grep", "--no-index", "--exclude-standard", "-I", "-n", "-E", TOKEN_SHAPES],
        cwd=ROOT, capture_output=True, text=True,
    )
    assert p.returncode == 1, f"token-shaped strings found (exit {p.returncode}):\n{p.stdout}{p.stderr}"
