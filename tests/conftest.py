"""Shared fixtures for the image tests (spec 006).

The image is built once per test session with scripts/build-image.sh; Docker's cache makes a
rebuild with no changes take seconds. Every test runs containers from it with `docker run`.

Since spec 014 the session image is built from tests/fixtures/bare-runtime.yaml, so it has no
target toolchain, and is tagged sdd-runtime:test: the tests leave sdd-runtime:dev, the local
run's image, alone. A second image, <IMAGE>-toolchain, is built from
tests/fixtures/toolchain-runtime.yaml for the tests that need a configured toolchain.
"""

from __future__ import annotations

import os
import re
import subprocess
import uuid
from dataclasses import dataclass
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "image" / "Dockerfile"
PLATFORM = os.environ.get("PLATFORM", "linux/amd64")
IMAGE = os.environ.get("IMAGE", "sdd-runtime:test")
FIXTURES = ROOT / "tests" / "fixtures"


# Fake token values: unique strings that tests search for in output and in the container's files.
SENTINEL_CLAUDE = "sentinel-claude-token-5f0c2a"
SENTINEL_GH = "sentinel-gh-token-9b31d7"

# The nine settings of DEC-41 (BOT_NAME and BOT_EMAIL added by spec 013), with test values. REPO_URL points to a fixture repo mounted
# at /fixtures; tests that need a real clone make one with the `fixture_repo` fixture.
SETTINGS = {
    "REPO_URL": "file:///fixtures/origin.git",
    "REPO_BRANCH": "main",
    "CLAUDE_CODE_OAUTH_TOKEN": SENTINEL_CLAUDE,
    "GH_TOKEN": SENTINEL_GH,
    "CLAUDE_MODEL": "test-model-1",
    "MAX_BUDGET_USD": "1.5",
    "MAX_TURNS": "42",
    "BOT_NAME": "test-bot",
    "BOT_EMAIL": "test-bot@example.invalid",
}


def dockerfile_arg(name: str) -> str:
    """The default value of an ARG in image/Dockerfile: the pinned versions live there."""
    m = re.search(rf"^ARG {name}=(\S+)$", DOCKERFILE.read_text(), re.M)
    assert m, f"no ARG {name}= in {DOCKERFILE}"
    return m.group(1)


@dataclass
class Result:
    code: int
    out: str
    err: str
    name: str | None = None  # container name, when the container was kept


def build(tag: str, config: Path) -> str:
    """Build the run image from a configuration. SDD_CONFIG is set here, never inherited: a
    suite run against another configuration must not try to build that file's toolchain."""
    subprocess.run(
        [str(ROOT / "scripts" / "build-image.sh")],
        check=True,
        env={**os.environ, "PLATFORM": PLATFORM, "IMAGE": tag, "SDD_CONFIG": str(config)},
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return tag


@pytest.fixture(scope="session")
def image() -> str:
    return build(IMAGE, FIXTURES / "bare-runtime.yaml")


@pytest.fixture(scope="session")
def toolchain_image() -> str:
    return build(f"{IMAGE}-toolchain", FIXTURES / "toolchain-runtime.yaml")


def runner(image: str):
    """A generator behind the `run` fixtures: yields run(*cmd, ...) for one image."""
    kept: list[str] = []

    def _run(*cmd, env=None, mounts=None, entrypoint=None, user=None, keep=False, timeout=300):
        name = f"sdd-test-{uuid.uuid4().hex[:12]}"
        args = ["docker", "run", "--platform", PLATFORM, "--name", name]
        if not keep:
            args.append("--rm")
        for k, v in (env or {}).items():
            args += ["-e", f"{k}={v}"]
        for host, target in (mounts or {}).items():
            args += ["-v", f"{host}:{target}"]
        if entrypoint is not None:
            args += ["--entrypoint", entrypoint]
        if user is not None:
            args += ["--user", user]
        args.append(image)
        args += list(cmd)
        if keep:
            kept.append(name)
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return Result(p.returncode, p.stdout, p.stderr, name if keep else None)

    yield _run
    for name in kept:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)


@pytest.fixture
def run(image):
    """run(*cmd, env=, mounts=, entrypoint=, user=, keep=, timeout=) -> Result.

    `cmd` goes after the image (the arguments to the entrypoint). `entrypoint` overrides
    the image's ENTRYPOINT. `keep=True` leaves out --rm, so a test can inspect the stopped
    container (docker export); kept containers are removed when the test ends.
    """
    yield from runner(image)


@pytest.fixture
def sh_toolchain(toolchain_image):
    """Like `sh`, in the image built with a configured toolchain."""
    for _run in runner(toolchain_image):
        yield lambda script, **kw: _run("-c", script, entrypoint="bash", **kw)


@pytest.fixture
def sh(run):
    """sh(script, **kw): run a bash script in a container, bypassing the entrypoint."""

    def _sh(script: str, **kw) -> Result:
        return run("-c", script, entrypoint="bash", **kw)

    return _sh


STUB_DIR = ROOT / "tests" / "stub"
STUB_JSDD_DIR = ROOT / "tests" / "stub-jsdd"   # a stub runner, only for the exit-mapping tests (spec 008)

# Makes a fixture repository the way the test bed is set up (DEC-21, DEC-27): jsdd init,
# specs/jsdd.yml listing autopilot with remote claims, and optionally one queued feature spec.
# It runs in a container from the image, so its jsdd is the pinned one.
FIXTURE_SCRIPT = r"""
set -euo pipefail
mkdir -p /tmp/src && cd /tmp/src
git init -q -b main
git config user.name fixture && git config user.email fixture@example.invalid
jsdd init >/dev/null
if [ "$QUEUED" = 1 ]; then jsdd new feature "Notes" >/dev/null; fi
# After `jsdd new`: with remote claims it would need an origin to claim on.
# test_command: jsdd 0.8.0 gates a done feature on a recorded pass of the whole suite.
printf 'version: 1\nmodes: [manual, autopilot]\nclaims: remote\ntest_command: "true"\n' >specs/jsdd.yml
git add -A
git commit -q -m "fixture"
git rev-parse HEAD >/fixtures/head
# A second branch, one commit ahead of main, that touches nothing under specs/: a run on it
# sees the same queue, and its head tells a clone of it from a clone of main (AC-7).
git checkout -q -b run-base
echo "run-base" >run-base.txt
git add run-base.txt
git commit -q -m "run-base"
git rev-parse HEAD >/fixtures/head-run-base
git checkout -q main
git clone -q --bare . /fixtures/origin.git
"""


@dataclass
class Fixture:
    dir: Path   # host directory, mounted at /fixtures in the container
    head: str   # commit at the tip of main

    @property
    def mounts(self) -> dict[str, str]:
        return {str(self.dir): "/fixtures", str(STUB_DIR): "/stub:ro"}

    def read(self, name: str) -> str:
        return (self.dir / name).read_text()

    def facts(self) -> dict[str, str]:
        """What the stub claude recorded about where it ran (claude-env)."""
        return dict(line.split("=", 1) for line in self.read("claude-env").splitlines())

    def args(self) -> list[str]:
        return self.read("claude-args").splitlines()


@pytest.fixture(scope="session")
def image_path(image) -> str:
    out = subprocess.run(
        ["docker", "image", "inspect", image, "--format", "{{range .Config.Env}}{{println .}}{{end}}"],
        capture_output=True, text=True, check=True,
    ).stdout
    return next(e.split("=", 1)[1] for e in out.splitlines() if e.startswith("PATH="))


@pytest.fixture
def fixture_repo(sh, tmp_path):
    """fixture_repo(queued=True) -> Fixture: a bare repo at /fixtures/origin.git."""

    def _make(queued: bool = True) -> Fixture:
        d = tmp_path / "fixtures"
        d.mkdir()
        r = sh(FIXTURE_SCRIPT, env={"QUEUED": "1" if queued else "0"}, mounts={str(d): "/fixtures"})
        assert r.code == 0, r.out + r.err
        return Fixture(d, (d / "head").read_text().strip())

    return _make


@pytest.fixture
def run_env(image_path):
    """run_env(**overrides): the settings plus the stubs (claude via JSDD_CLAUDE, gh first on PATH)."""

    def _env(**overrides) -> dict[str, str]:
        return {**SETTINGS, "JSDD_CLAUDE": "/stub/claude", "PATH": f"/stub:{image_path}", **overrides}

    return _env
