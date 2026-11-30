# shellcheck shell=bash
# The runtime's configuration (spec 013, DEC-48): the one reader of config/runtime.yaml.
# Sourced by scripts/tf.sh and every script that needs a deployment setting.
#
#   cfg_need gcp.project gcp.region   sets CFG_GCP_PROJECT and CFG_GCP_REGION
#   cfg_repo_url                      https://github.com/<repo.name>.git
#   cfg_target toolchain database     checks the optional sections named (spec 014, DEC-49)
#   cfg_tf_need                       everything scripts/tf.sh needs: CFG_TF_KEYS, database, probe
#
# A missing or empty key exits 78 with "missing setting: <key>", naming every missing key
# and never printing a value, like the entrypoint (DEC-41). SDD_CONFIG points at another
# file (tests). Kept to bash 3.2: free-spec.sh runs on macOS's /bin/bash.

SDD_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

cfg_file() { printf '%s\n' "${SDD_CONFIG:-$SDD_ROOT/config/runtime.yaml}"; }

# Stops (exit 78) unless mikefarah's yq and a readable configuration file are there.
cfg_ready() {
  local file
  file="$(cfg_file)"
  if ! command -v yq >/dev/null 2>&1; then
    echo "yq not found: install mikefarah's yq 4 (brew install yq; https://github.com/mikefarah/yq)" >&2
    exit 78
  fi
  case "$(yq --version 2>&1)" in
    *mikefarah*) ;;
    *) echo "the yq on PATH is not mikefarah's yq 4 (brew install yq; https://github.com/mikefarah/yq)" >&2; exit 78 ;;
  esac
  if [ ! -f "$file" ]; then
    echo "no configuration file at $file (copy config/runtime.example.yaml there)" >&2
    exit 78
  fi
  if ! yq 'true' "$file" >/dev/null 2>&1; then
    echo "cannot read $file as YAML" >&2
    exit 78
  fi
}

cfg_need() {
  local file key var value missing=0
  file="$(cfg_file)"
  cfg_ready
  for key in "$@"; do
    value="$(yq ".$key // \"\"" "$file" 2>/dev/null)" || value=""
    if [ -z "$value" ] || [ "$value" = null ]; then
      echo "missing setting: $key ($file)" >&2   # the name only, never a value
      missing=1
      continue
    fi
    var="CFG_$(printf '%s' "$key" | tr '[:lower:].' '[:upper:]_')"
    printf -v "$var" '%s' "$value"
  done
  [ "$missing" -eq 0 ] || exit 78
}

# Every key scripts/tf.sh passes to Terraform. A script that calls tf.sh checks these too, up
# front, so a missing one stops it before any other call (spec 013 A1/G2).
CFG_TF_KEYS="gcp.project gcp.billing_account gcp.region gcp.state_bucket repo.name repo.branch
  run.model run.max_budget_usd run.max_turns bot.name bot.email cost.currency cost.budget_amount"

cfg_repo_url() { printf 'https://github.com/%s.git\n' "$CFG_REPO_NAME"; }

# --- The target's optional sections (spec 014, DEC-49) ---------------------------------------
# toolchain, database and probe. A section left out (or written with no value) means none; a
# section that is present must be complete, or cfg_target exits 78 naming every missing key.

# Every optional setting, without list indexes or the names under database.env. The template
# test and scripts/check-config-docs.sh read this list.
CFG_TARGET_KEYS="toolchain.apt_sources[].name toolchain.apt_sources[].gpg_url toolchain.apt_sources[].uri
  toolchain.apt_sources[].suite toolchain.apt_sources[].components toolchain.packages[]
  database.image database.port database.name database.user database.password database.env
  probe.build_command"

_cfg_tag() { yq "$1 | tag" "$(cfg_file)" 2>/dev/null; }
_cfg_get() { yq "$1 // \"\"" "$(cfg_file)" 2>/dev/null; }
_cfg_len() { if [ "$(_cfg_tag "$1")" = '!!seq' ]; then yq "$1 | length" "$(cfg_file)"; else echo 0; fi; }
_cfg_bad() { echo "$1 setting: $2 ($(cfg_file))" >&2; }   # the name only, never a value

cfg_target() {
  local section bad=0 n i f v
  cfg_ready
  for section in "$@"; do
    case "$(_cfg_tag ".$section")" in
      '!!null') continue ;;
      '!!map') ;;
      *) _cfg_bad invalid "$section"; bad=1; continue ;;
    esac
    case "$section" in
      toolchain)
        # A list written as something else (a map, a forgotten dash) is invalid, not empty (A1/G1).
        for f in packages apt_sources; do
          case "$(_cfg_tag ".toolchain.$f")" in
            '!!seq'|'!!null') ;;
            *) _cfg_bad invalid "toolchain.$f"; bad=1 ;;
          esac
        done
        n="$(_cfg_len .toolchain.packages)"
        # Left out or empty is missing; any other shape was reported as invalid above.
        case "$(_cfg_tag .toolchain.packages)" in
          '!!null') _cfg_bad missing toolchain.packages; bad=1 ;;
          '!!seq') [ "$n" -gt 0 ] || { _cfg_bad missing toolchain.packages; bad=1; } ;;
        esac
        i=0
        while [ "$i" -lt "$n" ]; do
          [ -n "$(_cfg_get ".toolchain.packages[$i]")" ] || { _cfg_bad missing "toolchain.packages[$i]"; bad=1; }
          i=$((i + 1))
        done
        n="$(_cfg_len .toolchain.apt_sources)"
        i=0
        while [ "$i" -lt "$n" ]; do
          for f in name gpg_url uri suite components; do
            v="$(_cfg_get ".toolchain.apt_sources[$i].$f")"
            if [ -z "$v" ]; then
              _cfg_bad missing "toolchain.apt_sources[$i].$f"; bad=1
            elif [ "$f" = name ]; then
              # The name becomes a keyring and a list file name.
              case "$v" in *[!a-z0-9-]*) _cfg_bad invalid "toolchain.apt_sources[$i].name"; bad=1 ;; esac
            fi
          done
          i=$((i + 1))
        done
        ;;
      database)
        for f in image port name user password; do
          [ -n "$(_cfg_get ".database.$f")" ] || { _cfg_bad missing "database.$f"; bad=1; }
        done
        # A whole number, written plain or quoted (A1/G1); Terraform turns it into a number.
        v="$(_cfg_get .database.port)"
        case "$v" in ''|*[!0-9]*) [ -z "$v" ] || { _cfg_bad invalid database.port; bad=1; } ;; esac
        case "$(_cfg_tag .database.env)" in
          '!!null'|'!!map') ;;
          *) _cfg_bad invalid database.env; bad=1 ;;
        esac
        ;;
      probe)
        [ -n "$(_cfg_get .probe.build_command)" ] || { _cfg_bad missing probe.build_command; bad=1; }
        ;;
      *) echo "cfg_target: unknown section $section" >&2; exit 2 ;;
    esac
  done
  [ "$bad" -eq 0 ] || exit 78
}

# Writes <dir>/packages (one per line) and <dir>/sources (one source per line: name, gpg_url,
# uri, suite, components, separated by tabs). Both are empty with no toolchain.
cfg_toolchain_render() {
  mkdir -p "$1"
  # sed drops the blank line yq prints for an empty list.
  yq '.toolchain.packages // [] | .[]' "$(cfg_file)" | sed '/^$/d' >"$1/packages"
  yq '.toolchain.apt_sources // [] | .[] | [.name, .gpg_url, .uri, .suite, .components] | @tsv' "$(cfg_file)" |
    sed '/^$/d' >"$1/sources"
}

# The database section as compact JSON, or null: Terraform's `database` variable.
cfg_database_json() { yq -o=json -I=0 '.database // null' "$(cfg_file)"; }

# The target's build command, or nothing.
cfg_build_command() { _cfg_get .probe.build_command; }

# Everything scripts/tf.sh needs. A script that calls tf.sh calls this first, so a missing or
# incomplete setting stops it before any other call (spec 013 A1/G2).
cfg_tf_need() {
  # shellcheck disable=SC2086
  cfg_need $CFG_TF_KEYS
  cfg_target database probe
}
