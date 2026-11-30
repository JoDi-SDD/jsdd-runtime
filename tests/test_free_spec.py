"""Spec 011 AC-6, AC-7: scripts/free-spec.sh frees one spec's run branches and claims on the remote.

It runs on a human's machine, so these tests run on the host, with macOS's /bin/bash (3.2), against a
local bare repository (FREE_SPEC_REMOTE) and a stub `gh` first on PATH.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "free-spec.sh"
BASH = "/bin/bash" if Path("/bin/bash").exists() else "bash"

SPEC_REFS = {
    "refs/heads/autopilot/011-x",
    "refs/heads/autonomous/011-y",
    "refs/sdd-claims/011",
    "refs/sdd-claims/011-T1",
    "refs/sdd-claims/run-011",   # defensive match: the kit keeps run claims local
}
KEEP_REFS = {
    "refs/heads/main",
    "refs/sdd-claims/id-011",    # the ID reservation `jsdd new` makes
    "refs/heads/autopilot/012-z",
    "refs/sdd-claims/012",
    "refs/sdd-claims/run-012",
    "refs/sdd-claims/0110",
}

STUB_GH = """#!/bin/sh
echo "$*" >>"$STUB_GH_LOG"
[ "${STUB_GH_EXIT:-0}" = 0 ] || { echo "stub gh: failure" >&2; exit "$STUB_GH_EXIT"; }
case "$1 $2" in
  "pr list") echo "${STUB_GH_OPEN:-0}" ;;
esac
exit 0
"""


def git(*args: str, cwd: Path | None = None) -> str:
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout


@pytest.fixture
def remote(tmp_path) -> Path:
    bare = tmp_path / "origin.git"
    git("init", "-q", "--bare", str(bare))
    src = tmp_path / "src"
    git("init", "-q", "-b", "main", str(src))
    git("-c", "user.name=t", "-c", "user.email=t@example.invalid",
        "commit", "-q", "--allow-empty", "-m", "fixture", cwd=src)
    git("push", "-q", str(bare), *[f"HEAD:{ref}" for ref in sorted(SPEC_REFS | KEEP_REFS)], cwd=src)
    return bare


def refs(bare: Path) -> set[str]:
    out = git("--git-dir", str(bare), "for-each-ref", "--format=%(refname)")
    return set(out.split())


def free(tmp_path: Path, bare: Path | str, *args: str, **stub: str) -> subprocess.CompletedProcess:
    bindir = tmp_path / "bin"
    bindir.mkdir(exist_ok=True)
    gh = bindir / "gh"
    gh.write_text(STUB_GH)
    gh.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{bindir}:{os.environ['PATH']}",
        "FREE_SPEC_REMOTE": str(bare),
        "SDD_CONFIG": str(ROOT / "tests" / "fixtures" / "other-runtime.yaml"),  # spec 013
        "STUB_GH_LOG": str(tmp_path / "gh-calls"),
        **stub,
    }
    return subprocess.run([BASH, str(SCRIPT), *args],
                          env=env, capture_output=True, text=True, timeout=60)


def test_dry_run_lists_and_keeps(tmp_path, remote):
    before = refs(remote)
    r = free(tmp_path, remote, "011")
    assert r.returncode == 0, r.stdout + r.stderr
    listed = {line.strip() for line in r.stdout.splitlines() if line.strip().startswith("refs/")}
    assert listed == SPEC_REFS, r.stdout
    assert "dry run: nothing deleted" in r.stdout
    assert refs(remote) == before


def test_yes_deletes_only_the_spec(tmp_path, remote):
    r = free(tmp_path, remote, "011", "--yes")
    assert r.returncode == 0, r.stdout + r.stderr
    assert refs(remote) == KEEP_REFS
    assert "freed 011" in r.stdout


def test_open_pr_refuses(tmp_path, remote):
    before = refs(remote)
    r = free(tmp_path, remote, "011", "--yes", STUB_GH_OPEN="1")
    assert r.returncode == 1, r.stdout + r.stderr
    assert "autopilot/011-x" in r.stdout + r.stderr
    assert "close its pull request first" in r.stdout + r.stderr
    assert refs(remote) == before


def test_gh_failure_refuses(tmp_path, remote):
    before = refs(remote)
    r = free(tmp_path, remote, "011", "--yes", STUB_GH_EXIT="1")
    assert r.returncode == 1, r.stdout + r.stderr
    assert refs(remote) == before


def test_remote_failure_refuses(tmp_path):
    r = free(tmp_path, tmp_path / "no-such-repo.git", "011", "--yes")
    assert r.returncode == 1, r.stdout + r.stderr


def test_nothing_to_free(tmp_path, remote):
    before = refs(remote)
    r = free(tmp_path, remote, "013", "--yes")
    assert r.returncode == 0, r.stdout + r.stderr
    assert "nothing to free" in r.stdout
    assert refs(remote) == before


@pytest.mark.parametrize("bad", ["11", "0111", "abc", ""])
def test_bad_id(tmp_path, remote, bad):
    r = free(tmp_path, remote, bad)
    assert r.returncode == 2, r.stdout + r.stderr
