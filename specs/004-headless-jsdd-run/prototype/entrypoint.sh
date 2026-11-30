#!/usr/bin/env bash
# Spike 004 entrypoint (throwaway). Modes:
#   versions  print tool versions and paths, no secrets needed
#   check     one-line -p session: which jsdd plugin copy loaded (needs CLAUDE_CODE_OAUTH_TOKEN)
#   doctor    clone $REPO and run the unattended doctor
#   run       clone $REPO and run the cloud-profile runner
set -uo pipefail
mode="${1:-run}"

versions() {
  echo "claude: $(command -v claude) $(claude --version)"
  echo "jsdd:   $(command -v jsdd) $(jsdd --version 2>&1 | head -1)"
  echo "git $(git --version | cut -d' ' -f3), jq $(jq --version), gh $(gh --version | head -1 | cut -d' ' -f3), python3 $(python3 --version | cut -d' ' -f2)"
  echo "java: $(java -version 2>&1 | head -1)"
  echo "user: $(id -un) ($(id -u))"
}

setup_repo() {
  : "${REPO:?REPO=owner/name required}" "${GH_TOKEN:?GH_TOKEN required}"
  gh auth setup-git
  git config --global user.name "sdd-runtime-bot"
  git config --global user.email "sdd-runtime-bot@users.noreply.github.com"
  git clone --quiet "https://github.com/${REPO}.git" /home/runner/work
  cd /home/runner/work
}

case "$mode" in
  versions) versions ;;
  check)
    versions
    mkdir -p /tmp/probe && cd /tmp/probe && git init -q
    # PROBE_ENABLE=0 skips enabledPlugins, to see whether a seed plugin loads without it
    if [ "${PROBE_ENABLE:-1}" = 1 ]; then
      mkdir -p .claude && echo '{"enabledPlugins":{"jsdd@jodi-sdd":true}}' > .claude/settings.json
    fi
    claude -p 'Run this exact shell command with the Bash tool and reply with only its output: command -v jsdd; jsdd --version' \
      --output-format stream-json --verbose --permission-mode bypassPermissions --max-turns 3 \
      > /tmp/check.ndjson </dev/null
    echo "exit: $?"
    echo "--- system/init plugins"
    jq -c 'select(.type=="system" and .subtype=="init") | {plugins, plugin_errors}' /tmp/check.ndjson
    echo "--- non-init system events"
    jq -c 'select(.type=="system" and .subtype!="init") | {subtype}' /tmp/check.ndjson | sort | uniq -c
    echo "--- result"
    jq -r 'select(.type=="result") | .result' /tmp/check.ndjson
    ;;
  doctor)
    setup_repo
    export JSDD_SESSION_ID="${JSDD_SESSION_ID:-$(uuidgen)}"
    SDD_PROFILE=cloud jsdd auto doctor --unattended --json; echo "exit: $?"
    ;;
  run)
    setup_repo
    SDD_PROFILE=cloud jsdd auto run ${SPEC_ID:-} --json -- --permission-mode bypassPermissions \
      --max-budget-usd "${MAX_BUDGET_USD:-3}" --max-turns "${MAX_TURNS:-200}" | tee /tmp/run.json
    rc=${PIPESTATUS[0]}
    echo "exit: $rc"
    exit "$rc"
    ;;
  *) exec "$@" ;;
esac
