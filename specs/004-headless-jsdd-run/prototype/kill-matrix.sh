#!/usr/bin/env bash
# Spike 004 G4 (throwaway): run spec $SPEC once per kill mode, kill it mid-implement
# (after the first task claim), and record what the runner leaves behind.
# Usage: kill-matrix.sh <env-file> <out-dir> <mode>...   modes: term kill stop kill-container
set -uo pipefail
ENVF=$1; OUT=$2; shift 2
SPEC=${SPEC:-004}
REPO=${REPO:-JoDi-27/sample-crm}
URL=https://github.com/$REPO.git

leftovers() {
  git ls-remote "$URL" "refs/heads/autopilot/$SPEC-*" "refs/sdd-claims/$SPEC*" "refs/sdd-claims/run-$SPEC*"
}

cleanup() {
  # Delete the run branch and every claim ref for $SPEC on the remote (DEC-24 style).
  local refs
  refs=$(leftovers | awk '{printf ":%s ", $2}')
  [ -n "$refs" ] && docker run --rm --env-file "$ENVF" --entrypoint bash sdd-spike:arm64 -c \
    "gh auth setup-git >/dev/null 2>&1; git init -q /tmp/r && cd /tmp/r && git push -q $URL $refs" 2>&1
  echo "== cleanup: leftovers now"; leftovers
}
cleanup  # start clean

for mode in "$@"; do
  name=sdd-kill-$mode; d=$OUT/$mode; mkdir -p "$d"
  docker rm -f "$name" >/dev/null 2>&1
  echo "== $mode: leftovers before"; leftovers
  init=(); [ "$mode" = stop-noinit ] && init=(--entrypoint /usr/local/bin/entrypoint.sh)
  docker run -d --name "$name" --network sdd-spike --env-file "$ENVF" -e REPO="$REPO" -e SPEC_ID="$SPEC" \
    -e DB_URL=jdbc:postgresql://sdd-pg:5432/samplecrm -e DB_USERNAME=samplecrm -e DB_PASSWORD=samplecrm \
    ${init[@]+"${init[@]}"} sdd-spike:arm64 run >/dev/null
  # Wait for the first task claim (mid-implement), at most 10 minutes.
  for _ in $(seq 1 120); do
    [ "$(docker inspect -f '{{.State.Running}}' "$name")" = true ] || break
    docker exec "$name" bash -c 'grep -q "\"task\":\"T1\"" /home/runner/work/.git/jsdd-runs/*/events.ndjson 2>/dev/null' && break
    sleep 5
  done
  sleep 10
  echo "== $mode: killing at $(date -u +%T)"
  case $mode in
    term) docker exec "$name" pkill -TERM -f 'claude -p /jsdd:auto' ;;
    kill) docker exec "$name" pkill -KILL -f 'claude -p /jsdd:auto' ;;
    stop|stop-noinit) docker stop -t 10 "$name" >/dev/null ;;
    kill-container) docker kill "$name" >/dev/null ;;
  esac
  docker wait "$name" > "$d/container-exit"
  docker logs "$name" > "$d/stdout.json" 2> "$d/stderr.log"
  docker cp "$name:/home/runner/work/.git/jsdd-runs" "$d/runs" >/dev/null 2>&1
  echo "== $mode: container exit $(cat "$d/container-exit")"
  echo "== $mode: runner json"; sed '/^exit:/d' "$d/stdout.json" | jq -c '{exit, outcome: .data.outcome, pushed: .data.pushed, branch: .data.branch, pr: .data.pr}' 2>/dev/null || tail -3 "$d/stdout.json"
  echo "== $mode: last events"; tail -4 "$d"/runs/*/events.ndjson 2>/dev/null
  echo "== $mode: leftovers after"; leftovers | tee "$d/leftovers"
  cleanup
  docker rm "$name" >/dev/null
done
