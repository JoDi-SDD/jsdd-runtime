"""The runtime configuration file (spec 013): config/runtime.yaml, its template, the loader
scripts/lib/config.sh, and the tools that read it. No Docker; needs mikefarah's yq on PATH."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
CONFIG = ROOT / "config" / "runtime.yaml"
# config/runtime.yaml is local to a deployment and not committed (DEC-48, revised 2026-11-30).
# The tests that check the deployment's own file run only where it exists.
local_config = pytest.mark.skipif(not CONFIG.is_file(), reason="no config/runtime.yaml: it is local, not committed")
TEMPLATE = ROOT / "config" / "runtime.example.yaml"
OTHER = ROOT / "tests" / "fixtures" / "other-runtime.yaml"
BARE = ROOT / "tests" / "fixtures" / "bare-runtime.yaml"   # OTHER without the optional sections (spec 014)
LOADER = ROOT / "scripts" / "lib" / "config.sh"
BASH = "/bin/bash"  # macOS's bash 3.2 where it is the system bash: the loader must work there

# Every setting spec 013 R1 lists.
KEYS = [
    "gcp.project", "gcp.billing_account", "gcp.region", "gcp.state_bucket",
    "repo.name", "repo.branch",
    "run.model", "run.max_budget_usd", "run.max_turns",
    "bot.name", "bot.email",
    "cost.currency", "cost.budget_amount", "cost.spend_cap_amount",
]

# Credential shapes, as scripts/check-infra-secrets.sh looks for them, plus a 64-hex webhook secret.
SECRET_SHAPES = re.compile(
    r"sk-ant-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}"
    r"|ya29\.[A-Za-z0-9_-]{20,}|1//0[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{35}|private_key"
    r"|\b[0-9a-f]{64}\b"
)


def need_yq() -> None:
    """The tests need yq like the tools do; fail with the loader's message rather than skip."""
    assert shutil.which("yq"), "yq not found: install mikefarah's yq 4 (brew install yq)"


def leaves(path: Path) -> dict[str, str]:
    """Every leaf key of a YAML file, dotted, with its value as text."""
    need_yq()
    out = subprocess.run(
        ["yq", "-o", "json", '[.. | select(tag != "!!map") | {"k": (path | join(".")), "v": (. | tostring)}]', str(path)],
        check=True, capture_output=True, text=True,
    ).stdout
    return {e["k"]: e["v"] for e in json.loads(out)}


# The target's optional sections (spec 014, DEC-49).
SECTIONS = ("toolchain", "database", "probe")


def required(path: Path) -> set[str]:
    return {k for k in leaves(path) if k.split(".")[0] not in SECTIONS}


def optional(path: Path) -> set[str]:
    """The optional settings a file sets, as the loader's CFG_TARGET_KEYS names them: list
    indexes become [] and the names under database.env are left out."""
    need_yq()
    out = subprocess.run(
        ["yq", "-o", "json", '[.. | select(kind == "scalar") | path | join(".")]', str(path)],
        check=True, capture_output=True, text=True,
    ).stdout
    keys = set()
    for k in json.loads(out):
        if k.split(".")[0] in SECTIONS:
            k = re.sub(r"\.\d+", "[]", k)
            keys.add("database.env" if k.startswith("database.env.") else k)
    return keys


def target_keys() -> list[str]:
    r = subprocess.run([BASH, "-c", f'. "{LOADER}"; echo $CFG_TARGET_KEYS'], capture_output=True, text=True, check=True)
    return r.stdout.split()


def write_config(tmp_path: Path, drop: tuple[str, ...] = (), blank: tuple[str, ...] = ()) -> Path:
    """A copy of the other configuration with keys removed or emptied."""
    need_yq()
    path = tmp_path / "runtime.yaml"
    shutil.copy(OTHER, path)
    for key in drop:
        subprocess.run(["yq", "-i", f"del(.{key})", str(path)], check=True)
    for key in blank:
        subprocess.run(["yq", "-i", f'.{key} = ""', str(path)], check=True)
    return path


def load(config: Path | None, *keys: str, env: dict | None = None) -> subprocess.CompletedProcess:
    script = f'. "{LOADER}"; cfg_need {" ".join(keys)}; ' + "; ".join(
        f'echo "{k}=$CFG_{k.upper().replace(".", "_")}"' for k in keys
    )
    e = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"} if env is None else env
    if config is not None:
        e["SDD_CONFIG"] = str(config)
    return subprocess.run([BASH, "-c", script], env=e, capture_output=True, text=True, timeout=30)


# --- The loader (AC-3) ---------------------------------------------------------------------

def test_loader_reads_every_key():
    r = load(OTHER, *KEYS)
    assert r.returncode == 0, r.stderr
    got = dict(line.split("=", 1) for line in r.stdout.splitlines())
    assert got == {k: leaves(OTHER)[k] for k in KEYS}


@local_config
def test_loader_defaults_to_the_local_file():
    r = load(None, "gcp.project")
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == f"gcp.project={leaves(CONFIG)['gcp.project']}"


@pytest.mark.parametrize("key", KEYS)
def test_loader_missing_key_exits_78_naming_it(tmp_path, key):
    r = load(write_config(tmp_path, drop=(key,)), *KEYS)
    assert r.returncode == 78
    assert f"missing setting: {key}" in r.stderr
    assert r.stdout == ""
    for value in leaves(OTHER).values():
        assert value not in r.stderr.replace(str(tmp_path), ""), f"printed a value: {value}"


def test_loader_empty_key_counts_as_missing(tmp_path):
    r = load(write_config(tmp_path, blank=("repo.branch",)), "repo.branch")
    assert r.returncode == 78
    assert "missing setting: repo.branch" in r.stderr


def test_loader_names_every_missing_key(tmp_path):
    r = load(write_config(tmp_path, drop=("gcp.region", "bot.email")), *KEYS)
    assert r.returncode == 78
    assert "missing setting: gcp.region" in r.stderr and "missing setting: bot.email" in r.stderr


def test_loader_no_file(tmp_path):
    r = load(tmp_path / "absent.yaml", "gcp.project")
    assert r.returncode == 78
    assert "no configuration file" in r.stderr and "runtime.example.yaml" in r.stderr


def test_loader_no_yq(tmp_path):
    assert not Path("/usr/bin/yq").exists() and not Path("/bin/yq").exists()
    r = load(OTHER, "gcp.project", env={"PATH": "/usr/bin:/bin"})
    assert r.returncode == 78
    assert "yq not found" in r.stderr


def test_loader_wrong_yq(tmp_path):
    fake = tmp_path / "yq"
    fake.write_text("#!/bin/sh\necho 'yq 3.4.3'\n")  # the Python yq's --version
    fake.chmod(0o755)
    r = load(OTHER, "gcp.project", env={"PATH": f"{tmp_path}:/usr/bin:/bin"})
    assert r.returncode == 78
    assert "not mikefarah's yq" in r.stderr


# --- The target's optional sections in the loader (spec 014, AC-5) ---------------------------

def target(config: Path, *sections: str, then: str = "echo ok") -> subprocess.CompletedProcess:
    env = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "SDD_CONFIG": str(config)}
    return subprocess.run([BASH, "-c", f'. "{LOADER}"; cfg_target {" ".join(sections)}; {then}'],
                          env=env, capture_output=True, text=True, timeout=30)


def assert_no_value(r: subprocess.CompletedProcess, config: Path) -> None:
    for key, value in leaves(config).items():
        if key.split(".")[0] in SECTIONS and not value.startswith(("[", "{")):
            assert value not in r.stderr + r.stdout, f"printed the value of {key}"


# (the key to remove, the section to check, the name the loader must print)
TARGET_REQUIRED = [
    ("toolchain.packages", "toolchain", "toolchain.packages"),
    ("toolchain.apt_sources[0].name", "toolchain", "toolchain.apt_sources[0].name"),
    ("toolchain.apt_sources[0].gpg_url", "toolchain", "toolchain.apt_sources[0].gpg_url"),
    ("toolchain.apt_sources[0].uri", "toolchain", "toolchain.apt_sources[0].uri"),
    ("toolchain.apt_sources[0].suite", "toolchain", "toolchain.apt_sources[0].suite"),
    ("toolchain.apt_sources[0].components", "toolchain", "toolchain.apt_sources[0].components"),
    ("database.image", "database", "database.image"),
    ("database.port", "database", "database.port"),
    ("database.name", "database", "database.name"),
    ("database.user", "database", "database.user"),
    ("database.password", "database", "database.password"),
    ("probe.build_command", "probe", "probe.build_command"),
]


def test_target_loader_accepts_complete_sections():
    r = target(OTHER, *SECTIONS)
    assert (r.returncode, r.stdout.strip()) == (0, "ok"), r.stderr


def test_target_loader_accepts_no_sections():
    r = target(BARE, *SECTIONS)
    assert (r.returncode, r.stdout.strip()) == (0, "ok"), r.stderr


@pytest.mark.parametrize("drop,section,name", TARGET_REQUIRED, ids=[t[0] for t in TARGET_REQUIRED])
def test_target_loader_missing_key_exits_78_naming_it(tmp_path, drop, section, name):
    cfg = write_config(tmp_path, drop=(drop,))
    r = target(cfg, section)
    assert r.returncode == 78, r.stderr
    assert f"missing setting: {name} (" in r.stderr
    assert "ok" not in r.stdout
    assert_no_value(r, cfg)


def test_target_loader_empty_key_counts_as_missing(tmp_path):
    cfg = write_config(tmp_path, blank=("database.image", "toolchain.packages[1]"))
    r = target(cfg, *SECTIONS)
    assert r.returncode == 78
    assert "missing setting: database.image (" in r.stderr
    assert "missing setting: toolchain.packages[1] (" in r.stderr


def test_target_loader_names_every_missing_key(tmp_path):
    cfg = write_config(tmp_path, drop=("toolchain.apt_sources[0].uri", "database.port", "database.user", "probe.build_command"))
    r = target(cfg, *SECTIONS)
    assert r.returncode == 78
    for name in ("toolchain.apt_sources[0].uri", "database.port", "database.user", "probe.build_command"):
        assert f"missing setting: {name} (" in r.stderr
    assert_no_value(r, cfg)


def test_target_loader_checks_only_the_sections_asked_for(tmp_path):
    cfg = write_config(tmp_path, drop=("database.image",))
    assert target(cfg, "toolchain", "probe").returncode == 0


def test_target_loader_invalid_source_name(tmp_path):
    cfg = write_config(tmp_path)
    subprocess.run(["yq", "-i", '.toolchain.apt_sources[0].name = "Bad Name/../x"', str(cfg)], check=True)
    r = target(cfg, "toolchain")
    assert r.returncode == 78
    assert "invalid setting: toolchain.apt_sources[0].name (" in r.stderr
    assert "Bad Name" not in r.stderr


def test_target_loader_section_with_no_value_counts_as_left_out(tmp_path):
    cfg = write_config(tmp_path)
    subprocess.run(["yq", "-i", ".database = null | .toolchain = null | .probe = null", str(cfg)], check=True)
    r = target(cfg, *SECTIONS, then='echo "db=$(cfg_database_json) cmd=[$(cfg_build_command)]"')
    assert (r.returncode, r.stdout.strip()) == (0, "db=null cmd=[]"), r.stderr


# Amendment A1 (verify round 1, G1): a wrongly shaped list or port stops the tool by name.
TARGET_INVALID = [
    ("toolchain.apt_sources", '{"name": "mapsrc", "gpg_url": "https://example.invalid/map.gpg", "uri": "https://example.invalid/mapdeb",'
                              ' "suite": "mapsuite", "components": "mapcomp"}', "toolchain"),
    ("toolchain.packages", '"other-pkg"', "toolchain"),
    ("database.port", '"abc"', "database"),
    ("database.port", "54.3", "database"),
]


@pytest.mark.parametrize("key,value,section", TARGET_INVALID,
                         ids=["apt_sources-map", "packages-string", "port-word", "port-decimal"])
def test_target_loader_wrong_shape_exits_78_naming_it(tmp_path, key, value, section):
    cfg = write_config(tmp_path)
    subprocess.run(["yq", "-i", f".{key} = {value}", str(cfg)], check=True)
    r = target(cfg, section)
    assert r.returncode == 78, r.stderr
    assert f"invalid setting: {key} (" in r.stderr
    assert f"missing setting: {key}" not in r.stderr, "a wrong shape is reported as invalid only"
    assert "ok" not in r.stdout
    assert_no_value(r, cfg)
    for shown in ("abc", "54.3", "other-pkg"):
        assert shown not in r.stderr


def test_target_loader_port_written_as_a_string_of_digits(tmp_path):
    cfg = write_config(tmp_path)
    subprocess.run(["yq", "-i", '.database.port = "5432"', str(cfg)], check=True)
    r = target(cfg, "database")
    assert (r.returncode, r.stdout.strip()) == (0, "ok"), r.stderr


def test_target_loader_sources_need_no_extra_source(tmp_path):
    cfg = write_config(tmp_path, drop=("toolchain.apt_sources",))
    assert target(cfg, "toolchain").returncode == 0


def test_target_loader_renders_the_toolchain(tmp_path):
    out = tmp_path / "toolchain"
    r = target(OTHER, "toolchain", then=f'cfg_toolchain_render "{out}"')
    assert r.returncode == 0, r.stderr
    assert (out / "packages").read_text() == "other-pkg\nother-tool\n"
    assert (out / "sources").read_text() == "other-src\thttps://example.invalid/other.gpg\thttps://example.invalid/deb\tothersuite\tothercomp\n"


def test_target_loader_renders_empty_files_with_no_toolchain(tmp_path):
    out = tmp_path / "toolchain"
    r = target(BARE, "toolchain", then=f'cfg_toolchain_render "{out}"')
    assert r.returncode == 0, r.stderr
    assert (out / "packages").read_text() == "" and (out / "sources").read_text() == ""


def test_target_loader_database_json_and_build_command():
    r = target(OTHER, *SECTIONS, then='cfg_database_json; cfg_build_command')
    db, cmd = r.stdout.strip().split("\n")
    assert json.loads(db) == {"image": "otherdb:9", "port": 6543, "name": "otherdb", "user": "otheruser", "password": "otherpass",
                              "env": {"OTHER_DB_URL": "otherdb://localhost:6543/otherdb", "OTHER_DB_USER": "otheruser"}}
    assert cmd == "make other-check"
    r = target(BARE, *SECTIONS, then='cfg_database_json; echo "[$(cfg_build_command)]"')
    assert r.stdout.split() == ["null", "[]"]


def test_target_loader_tf_need_checks_keys_and_sections(tmp_path):
    def tf_need(cfg):
        env = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "SDD_CONFIG": str(cfg)}
        return subprocess.run([BASH, "-c", f'. "{LOADER}"; cfg_tf_need; echo ok'], env=env, capture_output=True, text=True)
    assert tf_need(OTHER).stdout.strip() == "ok"
    assert tf_need(BARE).stdout.strip() == "ok"
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir()
    r = tf_need(write_config(tmp_path / "a", drop=("repo.name",)))
    assert r.returncode == 78 and "missing setting: repo.name" in r.stderr
    r = tf_need(write_config(tmp_path / "b", drop=("database.port",)))
    assert r.returncode == 78 and "missing setting: database.port" in r.stderr


# --- The image's build context (spec 014, AC-1 and AC-5) -------------------------------------

RENDER = ROOT / "scripts" / "render-image-context.sh"


def render(config: Path, dest: Path) -> subprocess.CompletedProcess:
    env = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "SDD_CONFIG": str(config)}
    return subprocess.run(["bash", str(RENDER), str(dest)], env=env, capture_output=True, text=True, timeout=30)


def test_target_render_writes_the_configured_toolchain(tmp_path):
    r = render(OTHER, tmp_path / "ctx")
    assert r.returncode == 0, r.stderr
    ctx = tmp_path / "ctx"
    assert (ctx / "toolchain" / "packages").read_text() == "other-pkg\nother-tool\n"
    assert (ctx / "toolchain" / "sources").read_text().split("\t")[:2] == ["other-src", "https://example.invalid/other.gpg"]
    for name in ("Dockerfile", "entrypoint.sh", "install-toolchain.sh", "cloudbuild.yaml"):
        assert (ctx / name).read_text() == (ROOT / "image" / name).read_text()


def test_target_render_writes_empty_files_with_no_toolchain(tmp_path):
    r = render(BARE, tmp_path / "ctx")
    assert r.returncode == 0, r.stderr
    assert (tmp_path / "ctx" / "toolchain" / "packages").read_text() == ""
    assert (tmp_path / "ctx" / "toolchain" / "sources").read_text() == ""


def test_target_render_repository_context_has_no_toolchain():
    """Built as it is in the repository, the image carries no target toolchain (R2)."""
    assert (ROOT / "image" / "toolchain" / "packages").read_text() == ""
    assert (ROOT / "image" / "toolchain" / "sources").read_text() == ""


def test_target_render_incomplete_toolchain_writes_nothing(tmp_path):
    cfg = write_config(tmp_path, drop=("toolchain.apt_sources[0].gpg_url",))
    r = render(cfg, tmp_path / "ctx")
    assert r.returncode == 78
    assert "missing setting: toolchain.apt_sources[0].gpg_url (" in r.stderr
    assert not (tmp_path / "ctx").exists()
    assert_no_value(r, cfg)


def test_target_render_build_image_builds_the_rendered_context(tmp_path):
    code, log, out = run_tool(tmp_path, "build-image.sh")
    assert code == 0, out
    call = log.strip().splitlines()[0].split()
    assert call[:2] == ["docker", "build"]
    context = Path(call[-1])
    assert context != tmp_path / "repo" / "image" and context.name != "image", "built image/ as it is, without the toolchain"
    assert not context.exists(), "the temporary context was left behind"


def test_target_render_build_image_stops_on_an_incomplete_toolchain(tmp_path):
    cfg = write_config(tmp_path, drop=("toolchain.packages",))
    code, log, out = run_tool(tmp_path, "build-image.sh", config=cfg)
    assert code == 78, out
    assert "missing setting: toolchain.packages (" in out
    assert not log.strip(), f"a tool ran before the check:\n{log}"


def submit_call(log: str) -> list[str]:
    return next(line for line in log.splitlines() if line.startswith("gcloud builds submit")).split()


def test_target_build_cloud_build_submits_the_rendered_context(tmp_path):
    code, log, out = run_tool(tmp_path, "cloud-build.sh")
    assert code == 0, out
    call = submit_call(log)
    context = Path(call[3])
    assert context.name != "image" and (tmp_path / "repo") not in context.parents, "submitted image/ as it is"
    assert f"--config={context}/cloudbuild.yaml" in call
    assert not context.exists(), "the temporary context was left behind"


def test_target_build_cloud_build_stops_on_an_incomplete_toolchain(tmp_path):
    cfg = write_config(tmp_path, drop=("toolchain.apt_sources[0].suite",))
    code, log, out = run_tool(tmp_path, "cloud-build.sh", config=cfg)
    assert code == 78, out
    assert "missing setting: toolchain.apt_sources[0].suite (" in out
    assert not log.strip(), f"a tool ran before the check:\n{log}"


def test_target_build_receiver_image_is_built_from_its_own_folder(tmp_path):
    """The receiver has no toolchain: an incomplete section does not stop its build."""
    cfg = write_config(tmp_path, drop=("toolchain.packages",))
    code, log, out = run_tool(tmp_path, "cloud-build.sh", "receiver", config=cfg)
    assert code == 0, out
    call = submit_call(log)
    assert call[3] == "receiver" and "--config=receiver/cloudbuild.yaml" in call


# --- The template (AC-6) -------------------------------------------------------------------

def test_template_has_the_same_keys():
    """The required settings (spec 013) are the same in every file; the optional sections of
    spec 014 are compared apart, below."""
    assert required(TEMPLATE) == set(KEYS) == required(OTHER) == required(BARE)


@local_config
def test_template_local_file_has_the_same_keys():
    assert required(CONFIG) == set(KEYS)


@pytest.mark.parametrize("path", [pytest.param(CONFIG, marks=local_config), OTHER], ids=["config", "other"])
def test_template_optional_settings_are_known(path):
    assert optional(path) <= set(target_keys())


def test_template_other_has_every_optional_setting():
    assert optional(OTHER) == set(target_keys())


def test_template_bare_fixture_is_other_without_the_sections():
    assert not optional(BARE)
    assert leaves(BARE) == {k: v for k, v in leaves(OTHER).items() if k.split(".")[0] not in SECTIONS}


def template_example(tmp_path: Path) -> Path:
    """The template with its commented-out optional sections turned on: an example line is
    "#" followed at once by YAML or by its indentation; an explanation is "# text"."""
    out = tmp_path / "example.yaml"
    out.write_text("\n".join(line[1:] if re.match(r"#(\S| {2,})", line) else line
                             for line in TEMPLATE.read_text().splitlines()) + "\n")
    return out


def test_template_shows_every_optional_setting_and_turns_none_on(tmp_path):
    assert not optional(TEMPLATE), "the template turns an optional section on"
    example = template_example(tmp_path)
    assert optional(example) == set(target_keys())
    assert target(example, *SECTIONS).returncode == 0
    assert "not commented out" in TEMPLATE.read_text()


def test_template_explains_every_key():
    lines = TEMPLATE.read_text().splitlines()
    for i, line in enumerate(lines):
        m = re.match(r"^\s+(\w+):\s*\S", line)
        if m:
            assert "#" in line or lines[i - 1].lstrip().startswith("#"), f"no comment on {m.group(1)}"


# --- No secrets (AC-7) ---------------------------------------------------------------------

@pytest.mark.parametrize("path", [pytest.param(CONFIG, marks=local_config), TEMPLATE], ids=["config", "template"])
def test_secret_shapes_absent(path):
    assert not SECRET_SHAPES.search(path.read_text())
    assert not secret_named(leaves(path)), "keys named like a secret"


def secret_named(keys) -> list[str]:
    """Keys named like a secret. Spec 014 R9 allows exactly two places: the test database's
    password, a throwaway value, and database.env, which holds what the run gets from it."""
    return [k for k in keys if re.search(r"token|secret|password|key", k, re.I)
            and k != "database.password" and not k.startswith("database.env.")]


def test_secret_allowance_is_only_the_database():
    assert not secret_named(["database.password", "database.env.DB_PASSWORD", "database.user", "toolchain.apt_sources.0.gpg_url"])
    refused = ["run.password", "database.token", "toolchain.apt_sources.0.key", "probe.API_KEY", "database.passwords"]
    assert secret_named(refused) == refused


# --- The local file's target (spec 014, R8) --------------------------------------------------

@local_config
def test_target_local_file_is_complete_and_holds_the_crm():
    r = target(CONFIG, *SECTIONS, then='cfg_database_json; cfg_build_command')
    assert r.returncode == 0, r.stderr
    db, cmd = r.stdout.strip().split("\n")
    assert json.loads(db) == {
        "image": "postgres:18-alpine", "port": 5432, "name": "samplecrm", "user": "samplecrm", "password": "samplecrm",
        "env": {"DB_URL": "jdbc:postgresql://localhost:5432/samplecrm", "DB_USERNAME": "samplecrm", "DB_PASSWORD": "samplecrm"},
    }
    assert cmd == "./mvnw -B verify"
    v = leaves(CONFIG)
    assert v["toolchain.packages.0"] == "temurin-25-jdk"
    assert "adoptium" in v["toolchain.apt_sources.0.uri"]


# --- README (spec 013 AC-6, spec 014) --------------------------------------------------------

def test_config_docs_script_passes():
    r = subprocess.run(["bash", str(ROOT / "scripts" / "check-config-docs.sh")], capture_output=True, text=True, cwd=ROOT)
    assert r.returncode == 0, r.stderr


# --- Tools against another configuration (AC-2, AC-3) --------------------------------------

STUB = ROOT / "tests" / "stub-cli" / "stub"
STUBBED = ("gcloud", "gh", "terraform", "curl", "git", "docker", "openssl", "sleep")


def run_tool(tmp_path: Path, script: str, *args: str, config: Path = OTHER, timeout: int = 20,
             fail: str = "", replies: dict[str, str] | None = None) -> tuple[int | None, str, str]:
    """Run a script with stub CLIs first on PATH. Returns (exit code or None on timeout, stub log, stderr)."""
    need_yq()
    # A copy of scripts/ and infra/'s tag files: some scripts write into infra/ (cloud-build.sh).
    repo = tmp_path / "repo"
    if not repo.exists():
        shutil.copytree(ROOT / "scripts", repo / "scripts")
        shutil.copytree(ROOT / "image", repo / "image")   # the build scripts render from it (spec 014)
        (repo / "infra").mkdir()
        for f in (ROOT / "infra").glob("*.auto.tfvars"):
            shutil.copy(f, repo / "infra" / f.name)
    bindir = tmp_path / "bin"
    bindir.mkdir(exist_ok=True)
    for tool in STUBBED:
        link = bindir / tool
        if not link.exists():
            link.symlink_to(STUB)
    log = tmp_path / "calls.log"
    log.write_text("")
    real = ":".join(p for p in ("/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"))
    env = {"PATH": f"{bindir}:{real}", "HOME": str(tmp_path), "SDD_CONFIG": str(config), "STUB_CLI_LOG": str(log), "STUB_FAIL": fail}
    if replies:
        lines = []
        for i, (glob, body) in enumerate(replies.items()):
            f = tmp_path / f"reply-{i}"
            f.write_text(body)
            lines.append(f"{glob}\t{f}")
        env["STUB_REPLIES"] = "\n".join(lines)
    try:
        r = subprocess.run(["bash", str(repo / "scripts" / script), *args], env=env, cwd=repo,
                           capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        code, err = r.returncode, r.stdout + r.stderr
    except subprocess.TimeoutExpired as e:
        code, err = None, (e.stderr or b"").decode() if isinstance(e.stderr, bytes) else (e.stderr or "")
    return code, log.read_text(), err


def todays_values() -> dict[str, str]:
    """The local deployment's values that no tool may use under the other configuration; none
    where there is no local file. Short or generic ones (the branch, small numbers) are left
    out: they would match by chance."""
    if not CONFIG.is_file():
        return {}
    v = leaves(CONFIG)
    return {k: v[k] for k in ("gcp.project", "gcp.billing_account", "gcp.region", "gcp.state_bucket",
                              "repo.name", "run.model", "bot.name", "bot.email")}


def assert_only_other_values(log: str, expected: list[str]) -> None:
    assert log.strip(), "no stub was called"
    for value in expected:
        assert value in log, f"{value!r} not used:\n{log}"
    for key, value in todays_values().items():
        # The project ID also names the registry and log headers (fixed names); look for it as a project.
        if key == "gcp.project":
            assert not re.search(rf"(=|projects/|@|\s){re.escape(value)}(\s|$|\.iam|-build-src|/)", log), f"today's {key} used:\n{log}"
        else:
            assert value not in log, f"today's {key} ({value}) used:\n{log}"


TF_VARS = {
    "project_id": "gcp.project", "billing_account": "gcp.billing_account", "region": "gcp.region",
    "repo": "repo.name", "repo_branch": "repo.branch", "claude_model": "run.model",
    "max_budget_usd": "run.max_budget_usd", "max_turns": "run.max_turns", "bot_name": "bot.name",
    "bot_email": "bot.email", "budget_currency": "cost.currency", "budget_amount": "cost.budget_amount",
}


def test_tf_passes_every_setting(tmp_path):
    code, log, err = run_tool(tmp_path, "tf.sh", "plan")
    assert code == 0, err
    other = leaves(OTHER)
    for var, key in TF_VARS.items():
        assert f"  env TF_VAR_{var}={other[key]}\n" in log, (var, log)
    assert "  env TF_INPUT=0\n" in log
    assert re.search(r"^terraform plan$", log, re.M), log
    assert_only_other_values(log, [other["gcp.project"]])


def test_tf_passes_the_target_database_and_build_command(tmp_path):
    """Spec 014: the database as one JSON object and the build command as a string."""
    code, log, err = run_tool(tmp_path, "tf.sh", "plan")
    assert code == 0, err
    db = re.search(r"^  env TF_VAR_database=(.*)$", log, re.M).group(1)
    assert json.loads(db) == {"image": "otherdb:9", "port": 6543, "name": "otherdb", "user": "otheruser", "password": "otherpass",
                              "env": {"OTHER_DB_URL": "otherdb://localhost:6543/otherdb", "OTHER_DB_USER": "otheruser"}}
    assert "  env TF_VAR_build_command=make other-check\n" in log


def test_tf_passes_no_target_when_none_is_configured(tmp_path):
    code, log, err = run_tool(tmp_path, "tf.sh", "plan", config=BARE)
    assert code == 0, err
    assert "  env TF_VAR_database=null\n" in log
    assert "  env TF_VAR_build_command=\n" in log


@pytest.mark.parametrize("key", ["database.image", "database.port", "database.name", "database.user", "database.password",
                                 "probe.build_command"])
def test_tf_target_incomplete_exits_78_before_terraform(tmp_path, key):
    cfg = write_config(tmp_path, drop=(key,))
    code, log, err = run_tool(tmp_path, "tf.sh", "plan", config=cfg)
    assert code == 78, err
    assert f"missing setting: {key} (" in err
    assert log == "", "a tool ran before the settings were checked"
    for k, v in leaves(cfg).items():
        if k.startswith(("database.", "probe.")):
            assert v not in err, f"printed the value of {k}"


def test_tf_uses_a_token_already_in_the_environment():
    """scripts/check-infra-render.sh sets one, so its offline test needs no gcloud login."""
    text = (ROOT / "scripts" / "tf.sh").read_text()
    assert '${GOOGLE_OAUTH_ACCESS_TOKEN:-$(gcloud auth print-access-token)}' in text


def test_tf_init_gets_the_state_bucket(tmp_path):
    code, log, err = run_tool(tmp_path, "tf.sh", "init", "-reconfigure")
    assert code == 0, err
    bucket = leaves(OTHER)["gcp.state_bucket"]
    assert re.search(rf"^terraform init -backend-config=bucket={bucket} -reconfigure$", log, re.M), log


@pytest.mark.parametrize("key", sorted(TF_VARS.values()) + ["gcp.state_bucket"])
def test_tf_missing_key_exits_78_before_terraform(tmp_path, key):
    code, log, err = run_tool(tmp_path, "tf.sh", "plan", config=write_config(tmp_path, drop=(key,)))
    assert code == 78
    assert f"missing setting: {key}" in err
    assert log == "", "a tool ran before the settings were checked"


# The Terraform files use each deployment variable where spec 013's design says (AC-2), and keep
# no default for it. The full render against GCP is AC-4 and AC-5, live.
TF_USES = {
    "database": [("job.tf", r"db\s*=\s*var\.database == null \? \[\] : \[var\.database\]"),
                 ("job.tf", r"try\(var\.database\.env, \{\}\)")],
    "repo": [("job.tf", r'repo_url\s*=\s*"https://github\.com/\$\{var\.repo\}\.git"')],
    "repo_branch": [("job.tf", r"REPO_BRANCH\s*=\s*var\.repo_branch"),
                    ("receiver.tf", r'name\s*=\s*"BRANCH"\s*\n\s*value\s*=\s*var\.repo_branch'),
                    ("probes.tf", r"--branch \$\{var\.repo_branch\} \$\{local\.repo_url\}")],
    "claude_model": [("job.tf", r"CLAUDE_MODEL\s*=\s*var\.claude_model")],
    "max_budget_usd": [("job.tf", r"MAX_BUDGET_USD\s*=\s*var\.max_budget_usd")],
    "max_turns": [("job.tf", r"MAX_TURNS\s*=\s*var\.max_turns")],
    "bot_name": [("job.tf", r"BOT_NAME\s*=\s*var\.bot_name")],
    "bot_email": [("job.tf", r"BOT_EMAIL\s*=\s*var\.bot_email")],
    "budget_currency": [("budget.tf", r"currency_code\s*=\s*var\.budget_currency")],
    "budget_amount": [("budget.tf", r"units\s*=\s*var\.budget_amount")],
    "billing_account": [("budget.tf", r"billing_account\s*=\s*var\.billing_account")],
    "project_id": [("providers.tf", r"project\s*=\s*var\.project_id")],
    "region": [("providers.tf", r"region\s*=\s*var\.region")],
}


@pytest.mark.parametrize("var", sorted(TF_USES))
def test_tf_variable_has_no_default_and_is_used(var):
    variables = (ROOT / "infra" / "variables.tf").read_text()
    block = re.search(rf'variable "{var}" \{{(.*?)\n\}}', variables, re.S)
    assert block, f"variable {var} is not declared"
    assert "default" not in block.group(1), f"variable {var} has a default"
    for file, pattern in TF_USES[var]:
        assert re.search(pattern, (ROOT / "infra" / file).read_text()), f"{file} does not use var.{var} as designed"


def test_tf_budget_name_is_an_output():
    assert re.search(r'output "budget_display_name"', (ROOT / "infra" / "budget.tf").read_text())


# Each setup, build, and deploy script, the keys it needs (plan, Scripts table), its arguments,
# the other configuration's values its stubbed calls must show, and optionally which stubbed
# calls fail (STUB_FAIL).
SETUP_SCRIPTS = {
    # The bucket must look absent, or the script never creates it.
    "bootstrap-state.sh": ((), ["gcp.project", "gcp.region", "gcp.state_bucket"],
                           ["--project=other-proj", "--location=us-central1", "gs://other-proj-state"],
                           "gcloud storage buckets describe*"),
    "cloud-build.sh": ((), ["gcp.project", "gcp.region"],
                       ["--project=other-proj", "--region=us-central1", "us-central1-docker.pkg.dev/other-proj/"]),
    "spend-cap.sh": ((), ["gcp.project", "gcp.billing_account", "cost.currency", "cost.spend_cap_amount"],
                     ["other-proj", "billingAccounts/111111-222222-333333", '"currencyCode":"USD"', '"units":"25"']),
    "webhook-secret.sh": ((), ["gcp.project"], ["--project=other-proj"]),
    "github-webhook.sh": ((), ["gcp.project", "gcp.region", "repo.name"],
                          ["projects describe other-proj", "repos/other-owner/other-repo/hooks"]),
    "run-probes.sh": (("sigterm",), ["gcp.project", "gcp.region"], ["--project=other-proj", "--region=us-central1"]),
    "free-spec.sh": (("011",), ["repo.name"], ["https://github.com/other-owner/other-repo.git"]),
}


# --- The build probe (spec 014, AC-4) --------------------------------------------------------

PROBE_REPLIES = {
    "gcloud run jobs executions list*": json.dumps([{"metadata": {"name": "sdd-probe-build-x1", "creationTimestamp": "2026-01-01T00:00:00Z"}}]),
    "gcloud run jobs executions describe*": json.dumps({"metadata": {"name": "sdd-probe-build-x1"},
                                                        "status": {"startTime": "2026-01-01T00:00:00Z", "completionTime": "2026-01-01T00:01:00Z", "succeededCount": 1}}),
    "gcloud logging read*": "probe-build-exit 0\nprobe-build-wall-seconds 42\nprobe-memory-peak-used-kib 1000\nprobe-tick 1\n",
}


def test_probe_build_runs_the_build_job_and_prints_what_it_measured(tmp_path):
    code, log, out = run_tool(tmp_path, "run-probes.sh", "build", replies=PROBE_REPLIES)
    assert re.search(r"^gcloud run jobs execute sdd-probe-build --region=us-central1 --project=other-proj --wait$", log, re.M), log
    for line in ("probe-build-exit 0", "probe-build-wall-seconds 42", "probe-memory-peak-used-kib 1000"):
        assert line in out, out
    assert "probe-tick" not in out


def test_probe_mvnw_is_no_longer_a_probe(tmp_path):
    code, log, out = run_tool(tmp_path, "run-probes.sh", "mvnw")
    assert code == 2 and "unknown probe: mvnw" in out, out
    assert log == "", f"a tool ran for an unknown probe:\n{log}"
    assert "mvnw" not in (ROOT / "infra" / "probes.tf").read_text() + (ROOT / "infra" / "variables.tf").read_text()


def test_probe_build_command_reaches_the_probe_only_through_terraform():
    """The command is a setting (TF_VAR_build_command), passed to the container as BUILD_COMMAND."""
    probes = (ROOT / "infra" / "probes.tf").read_text()
    assert re.search(r'name\s*=\s*"BUILD_COMMAND"\s*\n\s*value\s*=\s*var\.build_command', probes)
    assert re.search(r'count\s*=\s*var\.probes && var\.build_command != "" \? 1 : 0', probes)
    # A1/G4: the probe's script runs that command and records its exit code.
    script = re.search(r"build_script = <<-EOT\n(.*?)\n\s*EOT", probes, re.S).group(1)
    assert re.search(r'^\s*bash -c "\$\$\{BUILD_COMMAND\}"; rc=\$\?$', script, re.M), script
    assert 'echo "probe-build-exit $rc"' in script


def compact(log: str) -> str:
    """The log with JSON bodies' whitespace removed, so a test can look for "key":"value"."""
    return re.sub(r'":\s+', '":', log)


@pytest.mark.parametrize("script", sorted(SETUP_SCRIPTS))
def test_setup_scripts_use_the_config(tmp_path, script):
    args, _, expected, *fail = SETUP_SCRIPTS[script]
    _, log, err = run_tool(tmp_path, script, *args, fail="".join(fail))
    assert_only_other_values(compact(log), expected)


@pytest.mark.parametrize("script,key", [(s, k) for s, (_, keys, *_) in sorted(SETUP_SCRIPTS.items()) for k in keys])
def test_setup_scripts_missing_key_exits_78(tmp_path, script, key):
    args = SETUP_SCRIPTS[script][0]
    code, log, err = run_tool(tmp_path, script, *args, config=write_config(tmp_path, drop=(key,)))
    assert code == 78, err
    assert f"missing setting: {key}" in err
    assert log == "", f"a tool ran before the settings were checked:\n{log}"


# --- Check scripts that call Terraform (T5) ------------------------------------------------

def tfvar(name: str) -> str:
    return re.search(rf'^{name} *= *"(.*)"', next((ROOT / "infra").glob(f"{'receiver-' if 'receiver' in name else ''}image.auto.tfvars")).read_text(), re.M).group(1)


def deployed_job(config: Path = OTHER, db: dict | None = None, **env_overrides: str | None) -> str:
    """The job as `gcloud run jobs describe` prints it, deployed from a configuration. `db`
    changes fields of the sidecar ("image", "port", or a POSTGRES_* setting); `db={"absent": 1}`
    leaves the sidecar out, and `db={"present": 1}` adds one the configuration does not have.
    An env override of None removes that setting from the run container."""
    o = leaves(config)
    env = {"REPO_URL": f"https://github.com/{o['repo.name']}.git", "REPO_BRANCH": o["repo.branch"],
           "CLAUDE_MODEL": o["run.model"], "MAX_BUDGET_USD": o["run.max_budget_usd"], "MAX_TURNS": o["run.max_turns"],
           "BOT_NAME": o["bot.name"], "BOT_EMAIL": o["bot.email"]}
    env.update({k.split(".", 2)[2]: v for k, v in o.items() if k.startswith("database.env.")})
    env.update(env_overrides)
    containers = [{"name": "run", "image": f"x/run:{tfvar('image_tag')}",
                   "resources": {"limits": {"cpu": "2", "memory": "8Gi"}},
                   "env": [{"name": k, "value": v} for k, v in env.items() if v is not None]
                          + [{"name": "GH_TOKEN", "valueFrom": {"secretKeyRef": {"name": "github-token", "key": "1"}}}]}]
    db = dict(db or {})
    if ("database.image" in o or db.pop("present", None)) and not db.pop("absent", None):
        sidecar = {"image": o.get("database.image", "somedb:1"), "port": int(o.get("database.port", 1)),
                   "POSTGRES_DB": o.get("database.name", "x"), "POSTGRES_USER": o.get("database.user", "x"),
                   "POSTGRES_PASSWORD": o.get("database.password", "x"), **db}
        containers.append({"name": "db", "image": sidecar["image"], "startupProbe": {"tcpSocket": {"port": sidecar["port"]}},
                           "env": [{"name": k, "value": sidecar[k]} for k in ("POSTGRES_DB", "POSTGRES_USER", "POSTGRES_PASSWORD")]})
    return json.dumps({"metadata": {"labels": {"cloud.googleapis.com/location": o["gcp.region"]}},
                       "spec": {"template": {"spec": {"template": {"spec": {
                           "serviceAccountName": f"sdd-run-job@{o['gcp.project']}.iam.gserviceaccount.com",
                           "maxRetries": 0, "timeoutSeconds": "28800", "containers": containers}}}}}})


def check_job(tmp_path: Path, job: str, config: Path = OTHER) -> tuple[int | None, str, str]:
    return run_tool(tmp_path, "check-job.sh", config=config, replies={"gcloud run jobs describe*": job})


def deployed_receiver(branch: str) -> str:
    o = leaves(OTHER)
    url = f"https://sdd-receiver-123456789.{o['gcp.region']}.run.app"
    return json.dumps({
        "metadata": {"labels": {"cloud.googleapis.com/location": o["gcp.region"]},
                     "annotations": {"run.googleapis.com/invoker-iam-disabled": "true", "run.googleapis.com/urls": json.dumps([url])}},
        "spec": {"template": {"metadata": {"annotations": {"autoscaling.knative.dev/maxScale": "1"}},
                              "spec": {"containerConcurrency": 1,
                                       "serviceAccountName": f"sdd-receiver@{o['gcp.project']}.iam.gserviceaccount.com",
                                       "containers": [{"image": f"x/receiver:{tfvar('receiver_image_tag')}", "env": [
                                           {"name": n, "value": branch if n == "BRANCH" else "x"}
                                           for n in ("AUDIENCE", "BRANCH", "JOB", "SWEEP_SA", "WEBHOOK_SECRET")]}]}}}})


def test_check_scripts_tf_job_compares_with_the_config(tmp_path):
    code, log, out = run_tool(tmp_path, "check-job.sh", replies={"gcloud run jobs describe*": deployed_job()})
    assert "job: us-central1, run:" in out, out          # the shape check passed on the other values
    assert "the configured db sidecar with probe: ok" in out, out
    assert_only_other_values(log, ["--project=other-proj", "--region=us-central1"])


@local_config
@pytest.mark.parametrize("name,key", [("REPO_URL", "repo.name"), ("REPO_BRANCH", "repo.branch"), ("CLAUDE_MODEL", "run.model"),
                                      ("MAX_BUDGET_USD", "run.max_budget_usd"), ("MAX_TURNS", "run.max_turns"),
                                      ("BOT_NAME", "bot.name"), ("BOT_EMAIL", "bot.email")])
def test_check_scripts_tf_job_fails_on_another_value(tmp_path, name, key):
    value = leaves(CONFIG)[key]   # the local deployment's value, not the configured (other) one
    if name == "REPO_URL":
        value = f"https://github.com/{value}.git"
    code, _, out = run_tool(tmp_path, "check-job.sh", replies={"gcloud run jobs describe*": deployed_job(**{name: value})})
    assert code == 1 and "FAIL: job shape" in out, out


# Spec 014: the sidecar and the settings it gives the run are compared with the configuration.
@pytest.mark.parametrize("change", [
    {"db": {"image": "postgres:18-alpine"}}, {"db": {"port": 5432}}, {"db": {"POSTGRES_DB": "samplecrm"}},
    {"db": {"POSTGRES_USER": "someone"}}, {"db": {"POSTGRES_PASSWORD": "another"}}, {"db": {"absent": 1}},
    {"OTHER_DB_URL": None}, {"OTHER_DB_USER": "someone"}, {"DB_URL": "jdbc:postgresql://localhost:5432/samplecrm"},
], ids=["image", "port", "name", "user", "password", "no-sidecar", "setting-missing", "setting-changed", "setting-extra"])
def test_check_scripts_tf_job_fails_on_another_database(tmp_path, change):
    change = dict(change)
    code, _, out = check_job(tmp_path, deployed_job(db=change.pop("db", None), **change))
    assert code == 1 and "FAIL: job shape" in out, out


def test_check_scripts_tf_job_with_no_database_configured(tmp_path):
    code, _, out = check_job(tmp_path / "a", deployed_job(BARE), config=BARE)
    assert "no database sidecar: ok" in out, out
    code, _, out = check_job(tmp_path / "b", deployed_job(BARE, db={"present": 1}), config=BARE)
    assert code == 1 and "FAIL: job shape" in out, out
    code, _, out = check_job(tmp_path / "c", deployed_job(BARE, DB_URL="x"), config=BARE)
    assert code == 1 and "FAIL: job shape" in out, out


def test_check_scripts_tf_receiver_checks_the_branch(tmp_path):
    good = run_tool(tmp_path / "a", "check-receiver.sh", "service",
                    replies={"gcloud run services describe*": deployed_receiver("trunk")})
    assert "branch trunk" in good[2], good[2]
    bad = run_tool(tmp_path / "b", "check-receiver.sh", "service",
                   replies={"gcloud run services describe*": deployed_receiver("main")})
    assert bad[0] == 1 and "FAIL: receiver shape" in bad[2], bad[2]


def test_check_scripts_tf_budget_compares_with_the_config(tmp_path):
    budget = [{"displayName": "sdd-runtime monthly $30", "amount": {"specifiedAmount": {"units": "30", "currencyCode": "USD"}},
               "budgetFilter": {"projects": ["projects/123456789"]},
               "thresholdRules": [{"thresholdPercent": p, "spendBasis": "CURRENT_SPEND"} for p in (0.5, 0.9, 1)]}]
    replies = {"terraform output*": "sdd-runtime monthly $30", "gcloud billing budgets list*": json.dumps(budget)}
    code, log, out = run_tool(tmp_path, "check-budget.sh", replies=replies)
    assert code == 0 and "budget: USD 30" in out, out
    assert "--billing-account=111111-222222-333333" in log and "  env TF_VAR_project_id=other-proj" in log
    other_amount = json.loads(json.dumps(budget))
    other_amount[0]["amount"]["specifiedAmount"]["units"] = "20"
    code, _, out = run_tool(tmp_path / "amount", "check-budget.sh", replies={**replies, "gcloud billing budgets list*": json.dumps(other_amount)})
    assert code != 0, out   # another amount fails (AC-10)
    budget[0]["amount"]["specifiedAmount"]["currencyCode"] = "EUR"
    code, _, out = run_tool(tmp_path / "eur", "check-budget.sh", replies={**replies, "gcloud billing budgets list*": json.dumps(budget)})
    assert code != 0, out   # another currency fails


def test_check_scripts_tf_secrets_pulls_state_through_tf(tmp_path):
    code, log, out = run_tool(tmp_path, "check-infra-secrets.sh", replies={"terraform state pull*": '{"version": 4}'})
    assert code == 0, out
    assert re.search(r"^terraform state pull$", log, re.M) and "  env TF_VAR_project_id=other-proj" in log


# Each script's own keys plus every key tf.sh needs, since each calls tf.sh (A1/G2).
CHECK_TF_SCRIPTS = {
    script: sorted(set(own) | set(TF_VARS.values()) | {"gcp.state_bucket"})
    for script, own in {
        "check-job.sh": ["repo.name", "run.model", "bot.name"],
        "check-receiver.sh": ["repo.branch"],
        "check-budget.sh": ["cost.currency", "cost.budget_amount"],
        "check-infra-secrets.sh": [],
    }.items()
}


# Spec 014: an incomplete optional section stops them too, one case per script.
CHECK_TF_TARGET = {"check-job.sh": "database.image", "check-receiver.sh": "database.password",
                   "check-budget.sh": "probe.build_command", "check-infra-secrets.sh": "database.port"}

for _script, _key in CHECK_TF_TARGET.items():
    CHECK_TF_SCRIPTS[_script].append(_key)


@pytest.mark.parametrize("script,key", [(s, k) for s, keys in sorted(CHECK_TF_SCRIPTS.items()) for k in keys])
def test_check_scripts_tf_missing_key_exits_78(tmp_path, script, key):
    code, log, out = run_tool(tmp_path, script, config=write_config(tmp_path, drop=(key,)))
    assert code == 78, out
    assert f"missing setting: {key}" in out
    assert log == "", f"a tool ran before the settings were checked:\n{log}"


# --- The other check scripts (T6) ----------------------------------------------------------

CHECK_OTHER_SCRIPTS = {
    "check-empty-run.sh": ((), ["gcp.project", "gcp.region", "repo.name"],
                           ["https://github.com/other-owner/other-repo.git"]),
    "check-real-run.sh": (("sdd-run-abc12",), ["gcp.project", "gcp.region"], ["--project=other-proj", "--region=us-central1"]),
    "check-reject.sh": ((), ["gcp.project", "gcp.region"], ["--project=other-proj"]),
    "check-sweep.sh": (("started",), ["gcp.project", "gcp.region"], ["--project=other-proj", "--region=us-central1"]),
    "check-webhook.sh": (("hook",), ["gcp.project", "gcp.region", "repo.name", "repo.branch"],
                         ["projects describe other-proj", "repos/other-owner/other-repo/hooks"]),
    "check-pr-output.sh": (("8", "done"), ["repo.name", "repo.branch", "bot.name", "bot.email"],
                           ["--repo other-owner/other-repo", '"other-bot"', '"other-bot@example.invalid"']),
}

PR_VIEW = json.dumps({"isDraft": False, "baseRefName": "main", "author": {"login": "other-owner"}, "state": "OPEN",
                      "headRefName": "autopilot/011-x", "mergedAt": None, "url": "https://example.invalid/pr/8"})


@pytest.mark.parametrize("script", sorted(CHECK_OTHER_SCRIPTS))
def test_check_scripts_other_use_the_config(tmp_path, script):
    args, _, expected = CHECK_OTHER_SCRIPTS[script]
    replies = {"gh pr view*": PR_VIEW} if script == "check-pr-output.sh" else None
    code, log, out = run_tool(tmp_path, script, *args, replies=replies, timeout=10)
    assert_only_other_values(log, expected)
    if script == "check-pr-output.sh":
        assert "base is main, not trunk" in out, out      # the base branch is repo.branch


def test_check_scripts_other_webhook_pushes_to_the_configured_branch(tmp_path):
    _, log, _ = run_tool(tmp_path, "check-webhook.sh", "started", timeout=10)
    assert re.search(r"^git .*clone -q --depth 1 --branch trunk https://github\.com/other-owner/other-repo\.git", log, re.M), log
    assert re.search(r"^git .*push -q origin trunk$", log, re.M), log


@pytest.mark.parametrize("script,key", [(s, k) for s, (_, keys, _) in sorted(CHECK_OTHER_SCRIPTS.items()) for k in keys])
def test_check_scripts_other_missing_key_exits_78(tmp_path, script, key):
    code, log, out = run_tool(tmp_path, script, *CHECK_OTHER_SCRIPTS[script][0], config=write_config(tmp_path, drop=(key,)))
    assert code == 78, out
    assert f"missing setting: {key}" in out
    assert log == "", log


# --- Nothing database-related while idle (spec 014, AC-7) ------------------------------------

def idle_replies(**changes: str) -> dict[str, str]:
    replies = {
        "gcloud run jobs executions list*": json.dumps([{"metadata": {"name": "sdd-run-a"}, "status": {"completionTime": "2026-01-01T00:00:00Z"}}]),
        "gcloud run services list*": json.dumps([{"metadata": {"name": "sdd-receiver"}}]),
        "gcloud services list*": "run.googleapis.com\nsecretmanager.googleapis.com\n",
    }
    replies.update(changes)
    return replies


def no_idle_database(tmp_path: Path, **changes: str) -> tuple[int | None, str, str]:
    return run_tool(tmp_path, "check-no-idle-database.sh", replies=idle_replies(**changes))


def test_no_idle_database_passes_on_an_idle_project(tmp_path):
    code, log, out = no_idle_database(tmp_path)
    assert code == 0 and "no database exists outside a job execution: ok" in out, out
    assert_only_other_values(log, ["--job=sdd-run --region=us-central1 --project=other-proj", "run services list --project=other-proj"])
    assert "sql instances" not in log, "listed a product whose API is not enabled"


def test_no_idle_database_fails_on_another_service(tmp_path):
    services = json.dumps([{"metadata": {"name": "sdd-receiver"}}, {"metadata": {"name": "some-db"}}])
    code, _, out = no_idle_database(tmp_path, **{"gcloud run services list*": services})
    assert code == 1 and "FAIL: Cloud Run services" in out, out


@pytest.mark.parametrize("api,listing", [("sqladmin", "gcloud sql instances list*"), ("alloydb", "gcloud alloydb clusters list*"),
                                         ("compute", "gcloud compute instances list*")])
def test_no_idle_database_fails_on_an_instance(tmp_path, api, listing):
    enabled = f"run.googleapis.com\n{api}.googleapis.com\n"
    code, _, out = no_idle_database(tmp_path / "a", **{"gcloud services list*": enabled, listing: json.dumps([{"name": "db-1"}])})
    assert code == 1 and f"FAIL: {api}: 1 instance(s)" in out, out
    code, _, out = no_idle_database(tmp_path / "b", **{"gcloud services list*": enabled, listing: "[]"})
    assert code == 0 and f"{api}: API enabled, no instances" in out, out


def test_no_idle_database_asks_to_wait_for_a_running_execution(tmp_path):
    executions = json.dumps([{"metadata": {"name": "sdd-run-b"}, "status": {}}])
    code, log, out = no_idle_database(tmp_path, **{"gcloud run jobs executions list*": executions})
    assert code == 2 and "Run this check again when it ends" in out, out
    assert "services list" not in log, "went on checking while a run was going"


@pytest.mark.parametrize("key", ["gcp.project", "gcp.region"])
def test_no_idle_database_missing_key_exits_78(tmp_path, key):
    code, log, out = run_tool(tmp_path, "check-no-idle-database.sh", config=write_config(tmp_path, drop=(key,)))
    assert code == 78 and f"missing setting: {key}" in out, out
    assert log == "", log


# --- No deployment values in code (AC-1, AC-9) ---------------------------------------------

SCANNED = ("infra", "scripts", "tests", "image/entrypoint.sh")


def scanned_files() -> dict[str, str]:
    paths = subprocess.run(["git", "ls-files", *SCANNED], cwd=ROOT, check=True, capture_output=True, text=True).stdout.split()
    return {p: (ROOT / p).read_text(errors="replace") for p in paths if (ROOT / p).is_file()}


def deployment_patterns() -> dict[str, str]:
    """What today's deployment values look like when written into code. The local file is
    the source, so the scan follows it. The project ID also starts fixed names (the registry,
    log headers, display names, the local image tag), so it is searched for as a project; small
    numbers and the branch are searched for as assignments or fallbacks."""
    v = leaves(CONFIG)
    e = {k: re.escape(x) for k, x in v.items()}
    pats = {k: e[k] for k in ("repo.name", "gcp.billing_account", "gcp.region", "gcp.state_bucket",
                               "bot.name", "bot.email", "run.model")}
    p = e["gcp.project"]
    pats["gcp.project"] = rf'projects/{p}\b|@{p}\.|\b{p}\.iam|:-{p}\}}|default\s*=\s*"{p}"|--project[= ]{p}\b'
    pats["run.max_budget_usd"] = rf'MAX_BUDGET_USD\s*=\s*"?{e["run.max_budget_usd"]}"?\s*$'
    pats["run.max_turns"] = rf'MAX_TURNS\s*=\s*"?{e["run.max_turns"]}"?\s*$'
    pats["cost.budget_amount"] = rf'units\s*=\s*"{e["cost.budget_amount"]}"'
    pats["cost.spend_cap_amount"] = rf'UNITS="?{e["cost.spend_cap_amount"]}"?\s*$'
    pats["cost.currency"] = rf'currency_?[cC]ode\W+"?{e["cost.currency"]}"'
    b = e["repo.branch"]
    pats["repo.branch"] = rf'repo_branch\s*=\s*"{b}"|--branch {b}\b|:-{b}\}}|push -q origin {b}\b|refs/heads/{b}\)'
    return pats


@local_config
def test_no_deployment_values_in_code():
    found = []
    pats = deployment_patterns()
    for path, text in scanned_files().items():
        if path in ("tests/test_config.py",):   # reads today's values from the local file
            continue
        for n, line in enumerate(text.splitlines(), 1):
            for key, pat in pats.items():
                if re.search(pat, line, re.M):
                    found.append(f"{path}:{n}: {key}: {line.strip()}")
    assert not found, "deployment values in code:\n" + "\n".join(found)


@local_config
def test_no_deployment_values_scan_finds_a_planted_one(tmp_path):
    """The scan is not vacuous: each pattern catches the value written the old way."""
    v = leaves(CONFIG)
    planted = {
        "repo.name": f'REPO_URL = "https://github.com/{v["repo.name"]}.git"',
        "gcp.project": f'PROJECT="${{PROJECT:-{v["gcp.project"]}}}"',
        "gcp.region": f'REGION="${{REGION:-{v["gcp.region"]}}}"',
        "gcp.billing_account": f'default = "{v["gcp.billing_account"]}"',
        "gcp.state_bucket": f'bucket = "{v["gcp.state_bucket"]}"',
        "bot.name": f'git config --global user.name "{v["bot.name"]}"',
        "bot.email": f'git config --global user.email "{v["bot.email"]}"',
        "run.model": f'CLAUDE_MODEL   = "{v["run.model"]}"',
        "run.max_budget_usd": f'    MAX_BUDGET_USD = "{v["run.max_budget_usd"]}"',
        "run.max_turns": f'    MAX_TURNS      = "{v["run.max_turns"]}"',
        "cost.budget_amount": f'      units         = "{v["cost.budget_amount"]}"',
        "cost.spend_cap_amount": f'UNITS={v["cost.spend_cap_amount"]}',
        "cost.currency": f'      currency_code = "{v["cost.currency"]}"',
        "repo.branch": f'git clone --quiet --branch {v["repo.branch"]} https://x',
    }
    pats = deployment_patterns()
    assert set(planted) == set(pats) == set(KEYS)
    for key, line in planted.items():
        assert re.search(pats[key], line), f"{key} pattern misses {line!r}"


# --- No target values in the image, Terraform, or scripts (spec 014, R1 and R2) ---------------

TARGET_SCANNED = ("image", "infra", "scripts")


def target_patterns() -> dict[str, str]:
    """The local file's toolchain, database, and build command, as they would look written
    into code. Left out because they are generic and appear for other reasons: the database
    image and port (the sidecar lifecycle probe has its own PostgreSQL), and a source's suite
    and components (`bookworm` is also the base image, `main` a branch)."""
    v = leaves(CONFIG)
    pats = {}
    for key, value in v.items():
        top = key.split(".")[0]
        if top not in SECTIONS or any(k.startswith(key + ".") for k in v):   # a list or map, not a value
            continue
        if key in ("database.image", "database.port") or key.endswith((".suite", ".components")):
            continue
        if key.startswith("database.env."):
            pats[key + " (name)"] = rf"\b{re.escape(key.split('.', 2)[2])}\b"
        pats[key] = rf"(?<![\w-]){re.escape(value)}(?![\w-])"
    return pats


@local_config
def test_no_target_values_in_code():
    files = subprocess.run(["git", "ls-files", *TARGET_SCANNED], cwd=ROOT, check=True, capture_output=True, text=True).stdout.split()
    pats = target_patterns()
    assert pats, "the local file sets no target: nothing to look for"
    found = [f"{path}:{n}: {key}: {line.strip()}"
             for path in files if (ROOT / path).is_file()
             for n, line in enumerate((ROOT / path).read_text(errors="replace").splitlines(), 1)
             for key, pat in pats.items() if re.search(pat, line)]
    assert not found, "target values in code:\n" + "\n".join(found)


@local_config
def test_no_target_values_scan_finds_a_planted_one():
    """The scan is not vacuous: each pattern catches its value written the old way."""
    v = leaves(CONFIG)
    pats = target_patterns()
    planted = {
        "toolchain.packages.0": f' && apt-get install -y --no-install-recommends gh {v["toolchain.packages.0"]} \\',
        "toolchain.apt_sources.0.name": f'      > /etc/apt/sources.list.d/{v["toolchain.apt_sources.0.name"]}.list',
        "toolchain.apt_sources.0.gpg_url": f' && curl -fsSL {v["toolchain.apt_sources.0.gpg_url"]} \\',
        "toolchain.apt_sources.0.uri": f'echo "deb [signed-by=x] {v["toolchain.apt_sources.0.uri"]} bookworm main"',
        "database.name": f'  db_name     = "{v["database.name"]}"',
        "database.user": f'  db_user     = "{v["database.user"]}"',
        "database.password": f'  db_password = "{v["database.password"]}"',
        "probe.build_command": f'    {v["probe.build_command"]}; rc=$?',
    }
    for key in v:
        if key.startswith("database.env."):
            name = key.split(".", 2)[2]
            planted[key + " (name)"] = f"    {name:<11} = local.x"
            planted[key] = f'         and $e.{name} == "{v[key]}")'
    assert set(planted) == set(pats)
    for key, line in planted.items():
        assert re.search(pats[key], line), f"{key} pattern misses {line!r}"


# --- The sweep schedule (spec 013 A1/G1: DEC-47 brought into this branch) -----------------

def test_sweep_schedule_is_every_6_hours():
    """The deployed sweep runs every 6 hours (DEC-47); Terraform and the receiver check agree."""
    assert re.search(r'schedule\s*=\s*"0 \*/6 \* \* \*"', (ROOT / "infra" / "job.tf").read_text())
    assert '.schedule == "0 */6 * * *"' in (ROOT / "scripts" / "check-receiver.sh").read_text()
