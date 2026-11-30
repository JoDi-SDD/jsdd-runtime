"""The run entrypoint (spec 006): settings, clone, runner call, exit codes, stop signal."""

import json
import re
import subprocess
import tarfile
import tempfile
import time
import uuid

import pytest

from conftest import PLATFORM, SENTINEL_CLAUDE, SENTINEL_GH, SETTINGS, STUB_JSDD_DIR


def exported_paths(name: str) -> set[str]:
    """The file paths in a stopped container's filesystem (docker export)."""
    with tempfile.TemporaryFile() as f:
        subprocess.run(["docker", "export", name], stdout=f, check=True)
        f.seek(0)
        with tarfile.open(fileobj=f) as tar:
            return {m.name.rstrip("/") for m in tar.getmembers()}


# AC-10: a missing setting stops the run before any clone, naming the setting, never a value.
@pytest.mark.parametrize("missing", list(SETTINGS))
def test_settings_missing_one_exits_78_before_clone(run, missing):
    env = {k: v for k, v in SETTINGS.items() if k != missing}
    r = run(env=env, keep=True)
    assert r.code == 78, (r.out, r.err)
    assert f"missing setting: {missing}" in r.err
    for secret in (SENTINEL_CLAUDE, SENTINEL_GH):
        assert secret not in r.out + r.err
    assert "home/runner/work" not in exported_paths(r.name)


def test_settings_empty_value_counts_as_missing(run):
    r = run(env={**SETTINGS, "REPO_BRANCH": ""})
    assert r.code == 78
    assert "missing setting: REPO_BRANCH" in r.err


def test_settings_all_missing_names_each(run):
    r = run()
    assert r.code == 78
    for name in SETTINGS:
        assert f"missing setting: {name}" in r.err


# AC-7: a fresh clone of the configured branch, with the bot identity.
def test_clone_is_the_branch_head_with_bot_identity(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(), mounts=fx.mounts)
    assert (fx.dir / "claude-env").exists(), (r.code, r.out, r.err)
    facts = fx.facts()
    assert facts["work_head"] == fx.head
    assert facts["user.name"] == SETTINGS["BOT_NAME"]    # spec 013 R7: the configured bot
    assert facts["user.email"] == SETTINGS["BOT_EMAIL"]


def test_clone_takes_the_configured_branch_not_the_default(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    other = fx.read("head-run-base").strip()
    assert other != fx.head, "the fixture's run-base must differ from main"
    r = run(env=run_env(REPO_BRANCH="run-base"), mounts=fx.mounts)
    assert (fx.dir / "claude-env").exists(), (r.code, r.out, r.err)
    facts = fx.facts()
    assert facts["pwd"] == "/home/runner/work"
    assert facts["work_branch"] == "run-base"
    assert facts["work_head"] == other


def test_clone_of_a_missing_branch_fails_before_the_runner(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(REPO_BRANCH="no-such-branch"), mounts=fx.mounts)
    assert r.code != 0
    assert not (fx.dir / "claude-args").exists()


# Spec 010 AC-6 (DEC-45): a stop signal reaches only the Claude session; the runner records the
# run as failed, commits, and pushes the run branch, and the logs print, within the grace period.
# This pins the kit's process tree and prompt text: rerun it on every jsdd pin bump.
def test_stop_pushes_the_branch_as_failed(image, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    name = f"sdd-test-stop-{uuid.uuid4().hex[:8]}"
    args = ["docker", "run", "-d", "--platform", PLATFORM, "--name", name]
    for k, v in run_env(STUB_MODE="work-sleep").items():
        args += ["-e", f"{k}={v}"]
    for host, target in fx.mounts.items():
        args += ["-v", f"{host}:{target}"]
    subprocess.run(args + [image], check=True, capture_output=True)
    try:
        deadline = time.monotonic() + 120
        while not (fx.dir / "stub-sleeping").exists():
            assert time.monotonic() < deadline, "the stub session never committed its work"
            time.sleep(0.5)
        started = time.monotonic()
        subprocess.run(["docker", "stop", "-t", "10", name], check=True, capture_output=True)
        took = time.monotonic() - started
        code = int(subprocess.run(
            ["docker", "inspect", name, "--format", "{{.State.ExitCode}}"],
            check=True, capture_output=True, text=True,
        ).stdout)
        out = subprocess.run(["docker", "logs", name], capture_output=True, text=True).stdout
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True)

    assert took < 10, f"stop took {took:.1f} s"
    assert code == 1, f"exit {code}: 143 or 137 means the runner was stopped, not only the session\n{out}"
    assert [n for n, _ in sections(out)] == SECTION_NAMES, out
    assert runner_json(out)["data"]["outcome"] == "failed", out

    git = ["git", "-c", "safe.directory=*", "--git-dir", str(fx.dir / "origin.git")]
    branch = subprocess.run(git + ["rev-parse", "refs/heads/autopilot/001-notes"],
                            capture_output=True, text=True)
    assert branch.returncode == 0, "the run branch was not pushed"
    commit = fx.read("stub-commit").strip()
    assert subprocess.run(git + ["merge-base", "--is-ancestor", commit, branch.stdout.strip()]).returncode == 0
    result = json.loads(subprocess.run(
        git + ["show", "autopilot/001-notes:specs/001-notes/run-result.json"],
        capture_output=True, text=True, check=True,
    ).stdout)
    assert result["runs"][-1]["outcome"] == "failed"
    calls = (fx.dir / "gh-calls").read_text() if (fx.dir / "gh-calls").exists() else ""
    assert "pr create" not in calls


SECTION_NAMES = ["runner result", "session stream", "event log", "claims"]
HEADER = re.compile(r"^==== sdd-runtime: (.+) ====$", re.M)


def sections(out: str) -> list[tuple[str, str]]:
    """The named sections the entrypoint prints after the runner exits (spec 010), in order."""
    parts = HEADER.split(out)
    return [(parts[i], parts[i + 1].strip("\n")) for i in range(1, len(parts), 2)]


def section(out: str, name: str) -> str:
    found = [body for n, body in sections(out) if n == name]
    assert len(found) == 1, f"section {name!r}: {len(found)} found in:\n{out}"
    return found[0]


def runner_json(out: str) -> dict:
    """The runner's --json document, printed on one line in the `runner result` section."""
    doc = json.loads(section(out, "runner result").splitlines()[0])
    return doc if "exit" in doc else doc["data"]


# AC-8: the kit's runner, under the cloud profile, with the configured flags and no spec ID.
def test_runner_gets_the_configured_flags(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(), mounts=fx.mounts)
    assert r.code == 0, (r.out, r.err)
    args = fx.args()
    # The prompt names the spec the runner took from the kit's queue.
    assert args[:2] == ["-p", "/jsdd:auto 001"]
    tail = args[args.index("--verbose") + 1:]
    assert tail == [
        "--permission-mode", "bypassPermissions",
        "--model", SETTINGS["CLAUDE_MODEL"],
        "--max-budget-usd", SETTINGS["MAX_BUDGET_USD"],
        "--max-turns", SETTINGS["MAX_TURNS"],
    ]


def test_runner_is_called_with_no_spec_id(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    run(env=run_env(), mounts=fx.mounts)
    parent = fx.facts()["parent"]
    assert parent.endswith(
        "/bin/jsdd auto run --json -- --permission-mode bypassPermissions"
        f" --model {SETTINGS['CLAUDE_MODEL']} --max-budget-usd {SETTINGS['MAX_BUDGET_USD']}"
        f" --max-turns {SETTINGS['MAX_TURNS']}"
    ), parent


def test_runner_runs_under_the_cloud_profile(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    run(env=run_env(), mounts=fx.mounts)
    assert fx.facts()["SDD_PROFILE"] == "cloud"


# AC-9 (spec 006), mapped by DEC-28 (spec 008): the runner's "nothing to do" (3) is a successful run.
def test_exit_nothing_to_do_is_a_success(run, fixture_repo, run_env):
    fx = fixture_repo(queued=False)
    r = run(env=run_env(), mounts=fx.mounts)
    assert r.code == 0, (r.out, r.err)
    assert '"exit": 3' in r.out or '"exit":3' in r.out, r.out
    assert not (fx.dir / "claude-args").exists()


def test_exit_failed_session_is_the_runners_code(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(STUB_MODE="fail"), mounts=fx.mounts)
    assert (fx.dir / "claude-args").exists(), r.err
    assert r.code != 0
    assert r.code == runner_json(r.out)["exit"]


# Spec 008 AC-6 (DEC-28): the runner's 0, 3 and 4 end the container with 0; every other code passes through.
@pytest.mark.parametrize("runner,container", [(0, 0), (1, 1), (2, 2), (3, 0), (4, 0), (5, 5), (6, 6), (7, 7)])
def test_exit_map(run, fixture_repo, run_env, image_path, runner, container):
    fx = fixture_repo(queued=False)
    mounts = {**fx.mounts, str(STUB_JSDD_DIR): "/stub-jsdd:ro"}
    r = run(env=run_env(STUB_JSDD_EXIT=str(runner), PATH=f"/stub-jsdd:/stub:{image_path}"), mounts=mounts)
    assert runner_json(r.out).get("stub") is True, (r.out, r.err)   # the stub ran, not the real runner
    assert r.code == container, (r.out, r.err)


# Spec 008 (R3): a secret stored with a trailing newline (as `gcloud secrets versions add` from a
# file or `echo` makes it) still reaches the session and gh as the bare token.
def test_tokens_lose_a_trailing_newline(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(GH_TOKEN=SENTINEL_GH + "\r\n", CLAUDE_CODE_OAUTH_TOKEN=SENTINEL_CLAUDE + "\n"), mounts=fx.mounts)
    assert r.code == 0, (r.out, r.err)
    facts = fx.facts()
    assert facts["gh_token_len"] == str(len(SENTINEL_GH))
    assert facts["claude_token_len"] == str(len(SENTINEL_CLAUDE))


# Spec 010 AC-3: after the runner exits, the four sections in order, each with its content,
# and the exit status of DEC-28, on success and on failure.
@pytest.mark.parametrize("stub_exit,container", [(0, 0), (1, 1)])
def test_sections_printed_in_order(run, fixture_repo, run_env, stub_exit, container):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(STUB_MODE="noisy", STUB_EXIT=str(stub_exit)), mounts=fx.mounts)
    assert r.code == container, (r.out, r.err)
    assert [n for n, _ in sections(r.out)] == SECTION_NAMES, r.out
    assert runner_json(r.out)["exit"] == stub_exit
    stream = section(r.out, "session stream")
    assert "stub stream line 1" in stream and "stub stream line 2" in stream
    assert "stub session stderr" in stream
    events = section(r.out, "event log")
    assert "stub.noisy" in events and "session.start" in events
    assert "claims" in section(r.out, "claims") or "(no claims)" in section(r.out, "claims")


def test_runner_result_is_one_line_of_json(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(STUB_MODE="noisy"), mounts=fx.mounts)
    first = section(r.out, "runner result").splitlines()[0]
    assert json.loads(first)["schema"].startswith("jsdd.auto-run/")


# Spec 010 AC-4: a missing item is named, the others still print, the exit status is unchanged.
def test_missing_session_stream_on_nothing_to_do(run, fixture_repo, run_env):
    fx = fixture_repo(queued=False)
    r = run(env=run_env(), mounts=fx.mounts)
    assert r.code == 0, (r.out, r.err)
    assert [n for n, _ in sections(r.out)] == SECTION_NAMES, r.out
    assert section(r.out, "session stream").startswith("(missing: ")
    assert runner_json(r.out)["exit"] == 3


@pytest.mark.parametrize("stub_env,missing,runner,container", [
    ({"STUB_JSDD_SILENT": "1"}, "runner result", 5, 5),
    ({"STUB_JSDD_SILENT": "1"}, "event log", 5, 5),   # the silent stub runner writes no event log
    ({"STUB_JSDD_CLAIMS": "fail"}, "claims", 1, 1),
    ({"STUB_JSDD_CLAIMS": "hang"}, "claims", 4, 0),
])
def test_missing_items_are_named(run, fixture_repo, run_env, image_path, stub_env, missing, runner, container):
    fx = fixture_repo(queued=False)
    mounts = {**fx.mounts, str(STUB_JSDD_DIR): "/stub-jsdd:ro"}
    env = run_env(STUB_JSDD_EXIT=str(runner), PATH=f"/stub-jsdd:/stub:{image_path}", **stub_env)
    started = time.monotonic()
    r = run(env=env, mounts=mounts)
    assert r.code == container, (r.out, r.err)
    assert [n for n, _ in sections(r.out)] == SECTION_NAMES, r.out
    assert section(r.out, missing).startswith("(missing: "), r.out
    assert time.monotonic() - started < 25, "jsdd claims was not cut off"


# Spec 010 AC-5: neither token's value appears in anything the entrypoint prints.
def test_tokens_are_masked_in_every_section(run, fixture_repo, run_env):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(STUB_MODE="noisy"), mounts=fx.mounts)
    assert r.code == 0, (r.out, r.err)
    for secret in (SENTINEL_CLAUDE, SENTINEL_GH):
        assert secret not in r.out + r.err
    assert "stub stream line 1 *** ***" in section(r.out, "session stream")
    assert "stub session stderr *** ***" in section(r.out, "session stream")
    assert "stub event *** ***" in section(r.out, "event log")


# Spec 010 AC-1 (P2, DEC-14, DEC-23, DEC-26): the runtime never picks, filters, or claims specs.
# The runner is started once, with no spec ID and no loop; `jsdd claims` only lists claims.
def test_entrypoint_makes_no_queue_or_claim_calls():
    from conftest import ROOT
    code = "\n".join(
        line for line in (ROOT / "image" / "entrypoint.sh").read_text().splitlines()
        if not line.lstrip().startswith("#")
    )
    runs = re.findall(r"jsdd auto run([^\n]*)", code)
    assert len(runs) == 1, runs
    assert runs[0].startswith(" --json --"), runs[0]   # nothing between `run` and `--json`
    assert "--loop" not in code
    for call in ("jsdd auto queue", "jsdd next", "jsdd claim ", "jsdd release", "jsdd status"):
        assert call not in code, call


# Spec 011 AC-3, AC-4, AC-5, AC-8: what each outcome leaves on the remote. The stub session commits
# work on the run branch, then acts out the outcome; the kit's runner records it and pushes. The
# stub never opens a pull request (that is the session's step, proven on GCP by AC-1 and AC-2), so
# this proves the branch, the result, the identity, and that the runner and the entrypoint never
# merge, approve, or close a pull request. Pins jsdd 0.8.0's result_write (a done feature needs a suite pass): rerun on a pin bump.
BOT = f"{SETTINGS['BOT_NAME']} <{SETTINGS['BOT_EMAIL']}>"
OUTCOME_MODES = {"done": "work-done", "parked": "work-park", "budget": "work-budget", "failed": "work-fail"}


@pytest.mark.parametrize("outcome,exit_code", [("done", 0), ("parked", 0), ("budget", 5), ("failed", 1)])
def test_run_leaves_its_branch(run, fixture_repo, run_env, outcome, exit_code):
    fx = fixture_repo(queued=True)
    r = run(env=run_env(STUB_MODE=OUTCOME_MODES[outcome]), mounts=fx.mounts)
    assert r.code == exit_code, (r.code, r.out, r.err)

    git = ["git", "-c", "safe.directory=*", "--git-dir", str(fx.dir / "origin.git")]
    branch = subprocess.run(git + ["rev-parse", "refs/heads/autopilot/001-notes"], capture_output=True, text=True)
    assert branch.returncode == 0, f"the run branch was not pushed\n{r.out}"
    tip = branch.stdout.strip()
    commit = fx.read("stub-commit").strip()
    assert subprocess.run(git + ["merge-base", "--is-ancestor", commit, tip]).returncode == 0
    result = json.loads(subprocess.run(
        git + ["show", f"{tip}:specs/001-notes/run-result.json"], capture_output=True, text=True, check=True,
    ).stdout)
    assert result["runs"][-1]["outcome"] == outcome, result

    people = subprocess.run(
        git + ["log", "--format=%an <%ae>%n%cn <%ce>", f"refs/heads/main..{tip}"],
        capture_output=True, text=True, check=True,
    ).stdout.splitlines()
    people = [p for p in people if p]
    assert people and set(people) == {BOT}, people

    calls = (fx.dir / "gh-calls").read_text() if (fx.dir / "gh-calls").exists() else ""
    for call in ("pr merge", "pr review", "pr close"):
        assert call not in calls, calls
    if outcome == "failed":
        assert "pr create" not in calls, calls


# Spec 011 AC-4 (R5): the entrypoint never calls gh; pull requests are the kit's (P2).
def test_entrypoint_calls_no_gh():
    from conftest import ROOT
    lines = []
    for line in (ROOT / "image" / "entrypoint.sh").read_text().splitlines():
        if line.lstrip().startswith("#"):
            continue
        lines.append(re.sub(r"\s#\s.*$", "", line))   # a trailing comment
    assert not re.search(r"\bgh\b", "\n".join(lines)), "the entrypoint calls gh; pull requests are the kit's"
