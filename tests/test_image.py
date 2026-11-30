"""What the image contains (spec 006, AC-1 to AC-4)."""

import json
import subprocess

import pytest

from conftest import dockerfile_arg

CLAUDE_VERSION = dockerfile_arg("CLAUDE_CODE_VERSION")
JSDD_VERSION = dockerfile_arg("JSDD_VERSION")
SEED_PLUGIN = f"/opt/claude-seed/cache/jodi-sdd/jsdd/{JSDD_VERSION}"


def image_env(image: str) -> dict[str, str]:
    out = subprocess.run(
        ["docker", "image", "inspect", image, "--format", "{{json .Config.Env}}"],
        capture_output=True, text=True, check=True,
    ).stdout
    return dict(e.split("=", 1) for e in json.loads(out))


# AC-1: the pinned versions, and no self-update.
def test_claude_code_version_is_the_pin(sh):
    r = sh("claude --version")
    assert r.code == 0, r.err
    assert r.out.split()[0] == CLAUDE_VERSION


def test_jsdd_version_is_the_pin(sh):
    r = sh(f"jq -r .version {SEED_PLUGIN}/.claude-plugin/plugin.json")
    assert r.code == 0, r.err
    assert r.out.strip() == JSDD_VERSION


def test_auto_updater_is_off(image):
    assert image_env(image).get("DISABLE_AUTOUPDATER") == "1"


# AC-2: jsdd resolves to the seed's real bin/, and the seed is read-only for the run user.
def test_jsdd_on_path_is_the_seed_bin(sh):
    r = sh('p=$(command -v jsdd); echo "$p"; readlink -f "$p"')
    assert r.code == 0, r.err
    found, real = r.out.split()
    assert found == f"{SEED_PLUGIN}/bin/jsdd"
    assert real == found, "jsdd on PATH must be the real file, not a symlink"


def test_seed_points_claude_at_the_plugin_copy(image):
    assert image_env(image).get("CLAUDE_CODE_PLUGIN_SEED_DIR") == "/opt/claude-seed"


@pytest.mark.parametrize("target", ["/opt/claude-seed/new-file", f"{SEED_PLUGIN}/bin/jsdd"])
def test_run_user_cannot_change_the_seed(sh, target):
    r = sh(f"touch {target}")
    assert r.code != 0, f"runner could write {target}"


# AC-3: the tools of DEC-32 run, with and without a configured toolchain (spec 014, AC-1).
TOOLS = ["git --version", "jq --version", "gh --version", "python3 --version", "ps --version",
         "uuidgen", "tini --version", "curl --version", "claude --version", "command -v jsdd"]


@pytest.mark.parametrize("cmd", TOOLS)
def test_tool_runs(sh, cmd):
    r = sh(cmd)
    assert r.code == 0, f"{cmd}: {r.err}"


# Spec 014, AC-1: the toolchain is what the configuration lists, and nothing besides.
def test_no_toolchain_configured_means_no_java(sh):
    r = sh("command -v java javac mvn; ls /usr/lib/jvm 2>/dev/null; ls /etc/apt/sources.list.d")
    assert "java" not in r.out and "jvm" not in r.out, r.out
    assert r.out.split() == ["debian.sources", "github-cli.list"], "an apt source besides Debian's and the runtime's own"


def test_toolchain_image_has_the_configured_java_25(sh_toolchain):
    r = sh_toolchain("java -version 2>&1")
    assert r.code == 0, r.out
    assert 'version "25' in r.out


def test_toolchain_image_keeps_the_runtime_tools(sh_toolchain):
    r = sh_toolchain(" && ".join(f"{cmd} >/dev/null" for cmd in TOOLS))
    assert r.code == 0, r.err


def test_toolchain_image_cleans_up_after_the_install(sh_toolchain):
    r = sh_toolchain("ls /tmp/toolchain /tmp/install-toolchain.sh 2>&1; ls /var/lib/apt/lists | wc -l; id -un")
    assert "No such file" in r.out
    assert r.out.split()[-2:] == ["0", "runner"]


# AC-4: not root.
def test_runs_as_non_root_user(sh):
    r = sh("id -u; id -un")
    uid, name = r.out.split()
    assert uid != "0"
    assert name == "runner"


def test_tini_is_pid_1(image):
    out = subprocess.run(
        ["docker", "image", "inspect", image, "--format", "{{json .Config.Entrypoint}}"],
        capture_output=True, text=True, check=True,
    ).stdout
    assert json.loads(out)[0] == "tini"
