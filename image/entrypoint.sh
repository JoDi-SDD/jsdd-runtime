#!/usr/bin/env bash
# The run entrypoint (spec 006). One run: check the settings, clone the configured
# repository, and hand over to the kit's headless runner. The kit decides everything
# else (P2): which spec, every build step, claims, the pull request.
#
# Settings (DEC-41), all required, from the environment:
#   REPO_URL REPO_BRANCH CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN CLAUDE_MODEL MAX_BUDGET_USD MAX_TURNS
#   BOT_NAME BOT_EMAIL (the git identity of the run's commits; spec 013)
# Exit: 78 when a setting is missing; 0 when the runner exits 0, 3 (nothing to do) or 4 (parked);
# otherwise the runner's own exit code (DEC-28).
set -euo pipefail

SETTINGS=(REPO_URL REPO_BRANCH CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN CLAUDE_MODEL MAX_BUDGET_USD MAX_TURNS BOT_NAME BOT_EMAIL)

missing=0
for name in "${SETTINGS[@]}"; do
  if [ -z "${!name:-}" ]; then
    echo "missing setting: $name" >&2   # the name only, never a value
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 78

# Secret Manager keeps a value byte for byte, and Cloud Run injects it as is: a token stored with a
# trailing newline would reach gh and Claude Code with it, and fail as "not signed in" (spec 008).
for name in CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN; do
  value="${!name}"
  while [ "${value%$'\n'}" != "$value" ] || [ "${value%$'\r'}" != "$value" ]; do
    value="${value%$'\n'}"; value="${value%$'\r'}"
  done
  export "$name=$value"
done

# Git identity for the run's commits: the configured bot is author and committer (DEC-17, spec 011;
# configured since spec 013).
git config --global user.name "$BOT_NAME"
git config --global user.email "$BOT_EMAIL"
# GitHub credentials: git asks this helper, which reads GH_TOKEN from the environment at that
# moment, so the token is never written to disk. gh reads GH_TOKEN itself.
git config --global credential.https://github.com.helper \
  '!f() { test "$1" = get || exit 0; echo username=x-access-token; echo "password=${GH_TOKEN}"; }; f'

work=/home/runner/work
if [ -e "$work" ]; then
  echo "workspace $work already exists; a run needs a fresh one" >&2
  exit 1
fi
git clone --quiet --branch "$REPO_BRANCH" "$REPO_URL" "$work"
cd "$work"

# The run's logs (spec 010, DEC-29): the runner's output goes to files, printed after it exits.
# The session ID and the event log are set here, so their paths are known even when the runner
# stops before it prints them (doctor, fetch, nothing to do).
out=/home/runner/run-out
mkdir -p "$out"
JSDD_SESSION_ID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
export JSDD_SESSION_ID JSDD_EVENTS="$out/events.ndjson"

# Hand over to the kit's runner under the cloud profile (DEC-27, DEC-33, DEC-20). It runs as a
# child, not exec'd, so its exit code can be mapped (DEC-28). tini signals this script, and
# the trap below stops only the Claude session (DEC-45).
SDD_PROFILE=cloud jsdd auto run --json -- \
  --permission-mode bypassPermissions \
  --model "$CLAUDE_MODEL" \
  --max-budget-usd "$MAX_BUDGET_USD" \
  --max-turns "$MAX_TURNS" \
  >"$out/run.json" 2>"$out/run.err" &
child=$!

# On a stop signal (Cloud Run's timeout or a cancel: SIGTERM, then SIGKILL about 10 s later), stop
# only the Claude session, so the runner records the run as failed, commits, and pushes the branch
# before the kill (DEC-45, spec 010). Under --json the kit runs the runner in a $(...) subshell, so
# the session is a grandchild: search all of the runner's descendants for its prompt.
# Every function returns explicitly: in a trap handler a bare `return` gives the status from before
# the trap (the interrupted wait's 143), which `set -e` would turn into an exit.
descendants() {
  local p
  for p in $(pgrep -P "$1"); do echo "$p"; descendants "$p"; done
  return 0
}
session_pid() {
  local p
  for p in $(descendants "$child"); do
    if tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep -q -- '-p /jsdd:auto'; then echo "$p"; return 0; fi
  done
  return 0
}
stop() {
  local sig="$1" pid
  pid="$(session_pid)"
  if [ -n "$pid" ]; then kill -s "$sig" "$pid" 2>/dev/null; return 0; fi
  # No session yet (doctor, fetch, queue): nothing to push, so stop the whole runner, deepest
  # process first, so that no part of it goes on to start a session; then catch one that did.
  for pid in $(descendants "$child" | tac) "$child"; do kill -s "$sig" "$pid" 2>/dev/null; done
  pid="$(session_pid)"
  [ -z "$pid" ] || kill -s "$sig" "$pid" 2>/dev/null
  return 0
}
trap 'stop TERM' TERM
trap 'stop INT' INT

rc=0; wait "$child" || rc=$?   # `|| rc=$?`: under set -e a non-zero wait would end the script here
# A trapped signal ends `wait` early (143): wait again until the runner itself has exited.
while kill -0 "$child" 2>/dev/null; do rc=0; wait "$child" || rc=$?; done

# DEC-28: done (0), nothing to do (3) and parked (4) are successful runs; anything else passes
# through, so a failed execution means something needs a human.
case "$rc" in
  0|3|4) status=0 ;;
  *) status="$rc" ;;
esac

# Print the run's logs (spec 010, DEC-29), in order, each under a header. Nothing here may change
# the exit status: a failing command prints a "(missing: …)" line instead.
set +e
# mask: replace both tokens' values with *** (R7). It reads the whole input, so a value never
# straddles a chunk, and matches bytes, so no character of a token is read as a pattern.
mask() {
  python3 -c '
import os, sys
data = sys.stdin.buffer.read()
for name in ("CLAUDE_CODE_OAUTH_TOKEN", "GH_TOKEN"):
    value = os.environ.get(name, "").encode()
    if value:
        data = data.replace(value, b"***")
sys.stdout.buffer.write(data)
'
}
header() { echo "==== sdd-runtime: $1 ===="; }
# print_file <path>: the file through the mask, ending in a newline; fails when it is empty or absent.
print_file() {
  [ -s "$1" ] || return 1
  mask <"$1"
  [ -z "$(tail -c 1 "$1")" ] || echo
}

header "runner result"
if [ -s "$out/run.json" ] && jq -c . "$out/run.json" >"$out/run.line" 2>/dev/null; then
  print_file "$out/run.line"
elif ! print_file "$out/run.json"; then
  echo "(missing: the runner printed no result)"
fi
print_file "$out/run.err"

session_dir="$work/.git/jsdd-runs/$JSDD_SESSION_ID"
header "session stream"
print_file "$session_dir/session.ndjson" || echo "(missing: no session stream; the runner started no session)"
print_file "$session_dir/session.err"

header "event log"
print_file "$JSDD_EVENTS" || echo "(missing: no event log was written)"

header "claims"
SDD_PROFILE=cloud timeout 5 jsdd claims >"$out/claims" 2>&1
claims_rc=$?
if [ "$claims_rc" -eq 0 ]; then
  print_file "$out/claims" || echo "(missing: jsdd claims printed nothing)"
elif [ "$claims_rc" -eq 124 ]; then
  echo "(missing: jsdd claims timed out after 5 s)"
else
  echo "(missing: jsdd claims exited $claims_rc)"
  print_file "$out/claims"
fi

exit "$status"
