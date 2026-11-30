#!/usr/bin/env bash
# Check the receiver's webhook path on the deployed project (spec 012). One mode per AC:
#   secret            AC-6  the secret reaches the receiver only as a pinned secret; only it can read it
#   reject            AC-5  no signature, wrong signature: 401, a rejected line, no execution
#   hook              AC-9  the CRM has exactly one push webhook, to the receiver, last ping 200
#   started           AC-3  an empty commit pushed to the CRM's main starts one run within 60 s
#   skipped           AC-4  the same while a run started by hand is going: no new run
#   race              AC-8  two signed deliveries at once start at most one run that does work
#   cold other|main   AC-7  a cold receiver replies within 5 s (run three times, 20+ minutes apart)
#
# `started`, `skipped` and `cold main` start real runs; they assume the kit's queue on the CRM is
# empty, so each run exits within a minute. `started` and `skipped` push an empty commit to the CRM.
# The secret is read once and never printed or put in argv (signing reads it from the environment).
set -euo pipefail
cd "$(dirname "$0")/.."

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region repo.name repo.branch   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
CRM="$CFG_REPO_NAME"
BRANCH="$CFG_REPO_BRANCH"   # "main" in the mode names below means this configured branch
NAME=github-webhook-secret
RCV_SA="sdd-receiver@$PROJECT.iam.gserviceaccount.com"
mode="${1:?usage: $0 secret|reject|hook|started|skipped|race|cold other|main}"

fail() { echo "FAIL: $*" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
url="https://sdd-receiver-$number.$REGION.run.app"
hook_url="$url/webhook"

# --- the secret and signed deliveries ----------------------------------------------------------

load_secret() {
  WEBHOOK_KEY="$(gcloud secrets versions access 1 --secret="$NAME" --project="$PROJECT")"
  export WEBHOOK_KEY
}

# sign FILE → "sha256=<hex>", with the key from $WEBHOOK_KEY (never in argv).
sign() {
  python3 -c 'import hashlib, hmac, os, sys
print("sha256=" + hmac.new(os.environ["WEBHOOK_KEY"].encode(), open(sys.argv[1], "rb").read(), hashlib.sha256).hexdigest())' "$1"
}

# body REF → a file holding a minimal push payload for REF.
body() {
  local f="$work/body-$RANDOM.json"
  printf '{"ref":"%s","before":"%s","after":"%s","deleted":false}' "$1" "$(printf 'a%.0s' {1..40})" "$(printf 'b%.0s' {1..40})" >"$f"
  echo "$f"
}

# deliver FILE DELIVERY [SIGNATURE|none] → "<http code> <seconds>"
deliver() {
  local file="$1" delivery="$2" sig="${3:-}" args=()
  [ -z "$sig" ] && sig="$(sign "$file")"
  [ "$sig" != none ] && args=(-H "X-Hub-Signature-256: $sig")
  curl -s -o /dev/null -w '%{http_code} %{time_total}' -X POST "$hook_url" \
    -H "Content-Type: application/json" -H "X-GitHub-Event: push" -H "X-GitHub-Delivery: $delivery" \
    ${args[@]+"${args[@]}"} --data-binary "@$file"
}

new_delivery() { echo "check-$mode-$(date +%s)-$RANDOM"; }

# --- the job and the receiver's log -----------------------------------------------------------

executions() {
  gcloud run jobs executions list --job=sdd-run --region="$REGION" --project="$PROJECT" --format=json
}
names() { executions | jq -c '[.[].metadata.name] | sort'; }
going() { executions | jq -r '[.[] | select(.status.completionTime == null) | .metadata.name] | join(" ")'; }
short() { echo "${1##*/}"; }
execution() { gcloud run jobs executions describe "$(short "$1")" --region="$REGION" --project="$PROJECT" --format=json; }

quiet() {
  for _ in $(seq 1 60); do [ -z "$(going)" ] && return; sleep 5; done
  fail "an execution is still going: $(going)"
}

wait_done() {
  local e
  for _ in $(seq 1 60); do
    e="$(execution "$1")"
    [ -n "$(echo "$e" | jq -r '.status.completionTime // ""')" ] && { echo "$e"; return; }
    sleep 5
  done
  fail "$(short "$1") did not finish within 5 minutes"
}

# The sweep fires at :00 UTC every 6 hours (DEC-47); keep 3 minutes clear of every :00 anyway, the simplest safe rule, so it can't add a run or a line.
clear_of_sweep() {
  local m=$((10#$(date -u +%M)))
  if [ "$m" -ge 57 ] || [ "$m" -le 3 ]; then fail "too close to a possible sweep at :00 UTC; run again after :03"; fi
}

# The receiver's line for one delivery ID, waiting up to 2 minutes; empty if none appears.
line_for() {
  local delivery="$1" tries="${2:-24}" line=""
  for _ in $(seq 1 "$tries"); do
    line="$(gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"sdd-receiver\" AND jsonPayload.delivery=\"$delivery\"" \
      --project="$PROJECT" --freshness=1h --limit=1 --format=json |
      jq -c '.[0] // empty | {timestamp, decision: .jsonPayload.decision, execution: .jsonPayload.execution, reason: .jsonPayload.reason, ref: .jsonPayload.ref}')"
    [ -n "$line" ] && { echo "$line"; return; }
    sleep 5
  done
}

# --- the CRM side -----------------------------------------------------------------------------

hook_id() {
  gh api "repos/$CRM/hooks" --jq "[.[] | select(.config.url == \"$hook_url\") | .id][0] // empty"
}

# Push an empty commit to the CRM's main; prints the new commit's SHA.
push_empty() {
  local dir="$work/crm"
  git -c credential.helper='!gh auth git-credential' clone -q --depth 1 --branch "$BRANCH" "https://github.com/$CRM.git" "$dir"
  git -C "$dir" commit -q --allow-empty -m "Webhook check ($mode, spec 012 of jsdd-runtime)"
  git -C "$dir" -c credential.helper='!gh auth git-credential' push -q origin "$BRANCH"
  git -C "$dir" rev-parse HEAD
}

# The hook's delivery for the push of SHA: "<guid> <status code> <duration> <delivered_at>", waiting up to 60 s.
delivery_for() {
  local id="$1" sha="$2" d
  for _ in $(seq 1 12); do
    for d in $(gh api "repos/$CRM/hooks/$id/deliveries?per_page=10" --jq '.[] | select(.event == "push") | .id'); do
      gh api "repos/$CRM/hooks/$id/deliveries/$d" --jq \
        "select(.request.payload.after == \"$sha\") | \"\(.guid) \(.status_code) \(.duration) \(.delivered_at)\"" && true
    done | head -1 | grep . && return
    sleep 5
  done
  fail "no delivery recorded for $sha within 60 s"
}

crm_refs() {
  git -c credential.helper='!gh auth git-credential' ls-remote "https://github.com/$CRM.git" |
    awk '{print $2}' | { grep -E '^refs/(heads/autopilot/|sdd-claims/)' || true; } | sort | tr '\n' ' '
}
crm_prs() { gh pr list --repo "$CRM" --state all --limit 200 --json number --jq length; }

# RFC 3339 (any fraction of a second) → epoch seconds.
epoch() { python3 -c 'import datetime, re, sys; t = re.sub(r"\.\d+", "", sys.argv[1]).replace("Z", "+00:00"); print(int(datetime.datetime.fromisoformat(t).timestamp()))' "$1"; }

# --- the modes --------------------------------------------------------------------------------

case "$mode" in
secret)
  svc="$(gcloud run services describe sdd-receiver --region="$REGION" --project="$PROJECT" --format=json)"
  echo "$svc" | jq -e --arg n "$NAME" '
    [.spec.template.spec.containers[0].env[] | select(.name == "WEBHOOK_SECRET")]
    | length == 1 and .[0].value == null
      and .[0].valueFrom.secretKeyRef.name == $n and .[0].valueFrom.secretKeyRef.key == "1"
  ' >/dev/null || fail "WEBHOOK_SECRET is not a secret reference pinned to version 1"
  echo "receiver env: WEBHOOK_SECRET from $NAME version 1, no plain value: ok"

  policy="$(gcloud secrets get-iam-policy "$NAME" --project="$PROJECT" --format=json | jq -c '[.bindings[]? | {role, members: (.members | sort)}]')"
  [ "$policy" = "[{\"role\":\"roles/secretmanager.secretAccessor\",\"members\":[\"serviceAccount:$RCV_SA\"]}]" ] ||
    fail "the secret's IAM policy is $policy"
  echo "secret IAM: only sdd-receiver, secretAccessor: ok"
  # The project and every ancestor (spec 012 A1/G1). Fails closed: an error, or a result without both
  # the project and the organization entry, fails the check.
  ancestors="$(gcloud projects get-ancestors-iam-policy "$PROJECT" --format=json)" ||
    fail "could not read the IAM policies of $PROJECT and its ancestors"
  levels="$(echo "$ancestors" | jq -r '[.[].type] | sort | unique | join(",")')"
  [[ ",$levels," == *",project,"* && ",$levels," == *",organization,"* ]] ||
    fail "the ancestors' IAM policies are incomplete (got: ${levels:-nothing})"
  broad="$(echo "$ancestors" | jq -r '
    [.[] | .type as $t | .id as $id | .policy.bindings[]?
     | select(.role == "roles/owner" or (.role | startswith("roles/secretmanager."))
              or (.role | test("^(projects|organizations)/[^/]+/roles/")))
     | .role as $r | .members[] | select(startswith("serviceAccount:")) | "\($t) \($id): \($r) \(.)"] | join(", ")')"
  [ -z "$broad" ] || fail "service accounts with secret access or a custom role on an ancestor: $broad"
  echo "ancestors IAM ($(echo "$ancestors" | jq -r '[.[] | "\(.type) \(.id)"] | join(", ")')): no service account holds roles/owner, a secretmanager role, or a custom role: ok"

  load_secret
  pattern="$work/pattern"
  printf '%s\n' "$WEBHOOK_KEY" >"$pattern"
  if git grep -q -F -f "$pattern" HEAD; then fail "the secret's value is in the repository"; fi
  echo "repository (HEAD, which the receiver image is built from): no secret value"
  if scripts/tf.sh state pull | grep -q -F -f "$pattern"; then fail "the secret's value is in the Terraform state"; fi
  echo "terraform state: no secret value"
  if echo "$svc" | grep -q -F -f "$pattern"; then fail "the secret's value is in the receiver's configuration"; fi
  echo "receiver configuration: no secret value"
  ;;

reject)
  load_secret
  before="$(names)"
  f="$(body "refs/heads/$BRANCH")"
  d1="$(new_delivery)"; d2="$(new_delivery)-wrong"
  r1="$(deliver "$f" "$d1" none)"
  r2="$(WEBHOOK_KEY=not-the-secret sign "$f" | { read -r s; deliver "$f" "$d2" "$s"; })"
  echo "no signature: HTTP ${r1% *}"; echo "wrong signature: HTTP ${r2% *}"
  [ "${r1% *}" = 401 ] || fail "no signature got HTTP ${r1% *}"
  [ "${r2% *}" = 401 ] || fail "wrong signature got HTTP ${r2% *}"
  for d in "$d1" "$d2"; do
    l="$(line_for "$d")"; echo "receiver: $l"
    [ "$(echo "$l" | jq -r .decision)" = rejected ] || fail "no rejected line for $d"
  done
  sleep 10
  [ "$(names)" = "$before" ] || fail "an execution was started"
  echo "2 rejections logged, no execution started: ok"
  ;;

hook)
  hooks="$(gh api "repos/$CRM/hooks")"
  echo "$hooks" | jq -c '.[] | {id, active, events, url: .config.url, content_type: .config.content_type, last: .last_response}'
  echo "$hooks" | jq -e --arg u "$hook_url" '
    length == 1 and .[0].active == true and .[0].events == ["push"] and .[0].config.url == $u
    and .[0].config.content_type == "json" and (.[0].config.secret // "") != ""
  ' >/dev/null || fail "the CRM's webhooks are not exactly one active push hook to $hook_url with a secret"
  echo "one push webhook to $hook_url, secret set: ok"
  # The newest ping, not the last delivery of any kind (spec 012 A1/G2).
  id="$(echo "$hooks" | jq -r '.[0].id')"
  ping="$(gh api "repos/$CRM/hooks/$id/deliveries?per_page=100" --jq '[.[] | select(.event == "ping")][0] // empty | "\(.id) \(.delivered_at) \(.status_code)"')"
  [ -n "$ping" ] || fail "no ping among the hook's last 100 deliveries; run scripts/github-webhook.sh to ping it"
  read -r ping_id ping_at ping_code <<<"$ping"
  [ "$ping_code" = 200 ] || fail "the newest ping ($ping_id at $ping_at) got HTTP $ping_code"
  echo "newest ping: delivery $ping_id at $ping_at, HTTP 200: ok"
  ;;

started)
  clear_of_sweep; quiet
  id="$(hook_id)"; [ -n "$id" ] || fail "no webhook to $hook_url on $CRM"
  before="$(names)"
  pushed_at="$(date -u +%s)"
  sha="$(push_empty)"; echo "pushed $sha to $CRM $BRANCH"
  read -r guid code duration delivered <<<"$(delivery_for "$id" "$sha")"
  echo "delivery $guid: HTTP $code in ${duration}s at $delivered"
  [ "$code" = 200 ] || fail "GitHub recorded HTTP $code for the delivery"
  l="$(line_for "$guid")"; echo "receiver: $l"
  [ "$(echo "$l" | jq -r .decision)" = started ] || fail "the receiver did not start a run for the push"
  name="$(echo "$l" | jq -r .execution)"
  new="$(names | jq -c --argjson b "$before" '. - $b')"
  [ "$new" = "[\"$(short "$name")\"]" ] || fail "new executions are $new; the log names $(short "$name")"
  created="$(execution "$name" | jq -r .metadata.creationTimestamp)"
  lag=$(( $(epoch "$created") - pushed_at ))
  echo "$(short "$name") created $lag s after the push"
  [ "$lag" -le 60 ] || fail "the run started $lag s after the push (over 60 s)"
  e="$(wait_done "$name")"
  echo "$e" | jq -e --arg sa "$RCV_SA" '.metadata.annotations["run.googleapis.com/creator"] == $sa and (.status.succeededCount // 0) == 1' >/dev/null ||
    fail "$(short "$name") was not started by sdd-receiver or did not succeed"
  echo "$(short "$name"): started by sdd-receiver, succeeded: ok"
  ;;

skipped)
  clear_of_sweep; quiet
  id="$(hook_id)"; [ -n "$id" ] || fail "no webhook to $hook_url on $CRM"
  before="$(names)"
  hand="$(gcloud run jobs execute sdd-run --region="$REGION" --project="$PROJECT" --async --format=json | jq -r .metadata.name)"
  [ -n "$hand" ] || fail "could not start an execution by hand"
  echo "started by hand: $hand"
  sha="$(push_empty)"; echo "pushed $sha to $CRM $BRANCH"
  read -r guid code duration delivered <<<"$(delivery_for "$id" "$sha")"
  echo "delivery $guid: HTTP $code in ${duration}s at $delivered"
  [ "$code" = 200 ] || fail "GitHub recorded HTTP $code for the delivery"
  l="$(line_for "$guid")"; echo "receiver: $l"
  decision="$(echo "$l" | jq -r .decision)"
  if [ "$decision" != skipped ]; then
    done_at="$(execution "$hand" | jq -r '.status.completionTime // ""')"
    [ -n "$done_at" ] && fail "$hand had already completed at $done_at when the delivery arrived ($decision); rerun"
    fail "the receiver's decision was $decision, not skipped"
  fi
  [ "$(short "$(echo "$l" | jq -r .execution)")" = "$hand" ] || fail "the skipped line names another execution"
  e="$(wait_done "$hand")"
  at="$(echo "$l" | jq -r .timestamp)"; done_at="$(echo "$e" | jq -r .status.completionTime)"
  [ "$(epoch "$done_at")" -gt "$(epoch "$at")" ] || fail "$hand completed at $done_at, before the line at $at"
  echo "$hand was still going when the receiver skipped ($at < $done_at)"
  sleep 10
  new="$(names | jq -c --argjson b "$before" '. - $b')"
  [ "$new" = "[\"$hand\"]" ] || fail "new executions are $new; only $hand was expected"
  echo "no execution besides $hand: ok"
  ;;

race)
  clear_of_sweep; quiet; load_secret
  warm="$(deliver "$(body refs/heads/check-warm)" "$(new_delivery)-warm")"
  echo "warm-up (ignored): HTTP ${warm% *} in ${warm#* }s"
  before="$(names)"; refs_before="$(crm_refs)"; prs_before="$(crm_prs)"
  f="$(body "refs/heads/$BRANCH")"; da="$(new_delivery)-a"; db="$(new_delivery)-b"
  deliver "$f" "$da" >"$work/a" & deliver "$f" "$db" >"$work/b" & wait
  ra="$(cat "$work/a")"; rb="$(cat "$work/b")"
  echo "delivery a: HTTP ${ra% *} in ${ra#* }s"; echo "delivery b: HTTP ${rb% *} in ${rb#* }s"
  decisions=""
  for d in "$da" "$db"; do
    l="$(line_for "$d" 12)"; echo "receiver $d: ${l:-no line}"
    if [ -n "$l" ]; then decisions="$decisions $(echo "$l" | jq -r .decision)"; else decisions="$decisions none"; fi
  done
  sleep 15
  new="$(names | jq -c --argjson b "$before" '. - $b')"
  count="$(echo "$new" | jq length)"
  echo "new executions: $new"
  case "$count" in
  1)
    codes="${ra% *} ${rb% *}"
    [[ "$decisions" == *started* ]] || fail "one execution but no started line"
    if [[ "$decisions" == *skipped* ]] || [[ "$codes" == *429* ]]; then
      echo "at most one run: one started, the other skipped or queued out (codes $codes): ok"
    else
      fail "one execution, but the other delivery was neither skipped nor a 429 (codes $codes, decisions$decisions)"
    fi
    for n in $(echo "$new" | jq -r '.[]'); do wait_done "$n" >/dev/null; done
    ;;
  2)
    for n in $(echo "$new" | jq -r '.[]'); do wait_done "$n" >/dev/null; done
    [ "$(crm_refs)" = "$refs_before" ] || fail "overshoot: the CRM's autopilot or claim refs changed"
    [ "$(crm_prs)" = "$prs_before" ] || fail "overshoot: a pull request was opened"
    echo "overshoot: two executions, both ended, no branch, claim or pull request: ok (AC-8 second branch)"
    ;;
  *) fail "$count new executions" ;;
  esac
  ;;

cold)
  kind="${2:?usage: $0 cold other|main}"
  # Cold: no request for 20 minutes, and the instance has shut down since (gunicorn's last line).
  rcv='resource.type="cloud_run_revision" AND resource.labels.service_name="sdd-receiver"'
  last_line="$(gcloud logging read "$rcv" --project="$PROJECT" --freshness=1d --limit=1 --format='value(textPayload)')"
  last_req="$(gcloud logging read "$rcv AND jsonPayload.decision:*" --project="$PROJECT" --freshness=1d --limit=1 --format='value(timestamp)')"
  idle=$(( $(date -u +%s) - $(epoch "$last_req") ))
  [ "$idle" -ge 1200 ] || fail "the receiver's last request was ${idle}s ago; it needs 20 minutes without one"
  [[ "$last_line" == *"Shutting down: Master"* ]] || fail "the receiver's instance has not shut down since its last request"
  echo "no request for $idle s, instance shut down: cold"
  load_secret
  case "$kind" in
  other) ref=refs/heads/check-cold ;;
  main) clear_of_sweep; quiet; ref="refs/heads/$BRANCH" ;;
  *) fail "usage: $0 cold other|main" ;;
  esac
  d="$(new_delivery)-$kind"
  r="$(deliver "$(body "$ref")" "$d")"
  code="${r% *}"; secs="${r#* }"
  l="$(line_for "$d")"; echo "receiver: $l"
  echo "cold reply ($kind): HTTP $code in $secs s"
  [ "$code" = 200 ] || fail "HTTP $code"
  awk -v s="$secs" 'BEGIN { exit !(s <= 5) }' || fail "the reply took $secs s (over 5 s)"
  [ "$kind" = main ] && { [ "$(echo "$l" | jq -r .decision)" = started ] || fail "the cold push to main did not start a run"; }
  echo "cold reply under 5 s: ok"
  ;;

*) fail "unknown mode $mode" ;;
esac
