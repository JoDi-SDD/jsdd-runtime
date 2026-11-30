#!/usr/bin/env bash
# Free a spec after a pull request closed without merging, or a killed run (DEC-24, spec 011).
# Deletes the spec's run branches and claims on the remote, so the next run can take it again.
#
# Usage: scripts/free-spec.sh <ID> [--yes]
#   The repository is repo.name in config/runtime.yaml (spec 013).
#   Without --yes it only lists what it would delete (a dry run).
#   It refuses, deleting nothing, while a run branch has an open pull request, or when it cannot
#   tell (gh or the remote fails).
#
# Refs it frees: refs/heads/autopilot/<ID>-*, refs/heads/autonomous/<ID>-* (run branches),
# refs/sdd-claims/<ID> (the spec claim), refs/sdd-claims/<ID>-T* (task claims), and, as a
# defensive match only, refs/sdd-claims/run-<ID> (the kit keeps run claims in the clone).
# It never touches refs/sdd-claims/id-<ID>, the ID reservation `jsdd new` makes, or any other ref.
#
# Runs on a human's machine: keep it to bash 3.2 (macOS). FREE_SPEC_REMOTE overrides the remote
# URL (tests point it at a local bare repository).
set -euo pipefail

usage() { echo "usage: $0 <ID> [--yes]" >&2; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
id="$1"; yes=0
if [ $# -eq 2 ]; then [ "$2" = --yes ] || usage; yes=1; fi
. "$(dirname "$0")/lib/config.sh"
cfg_need repo.name
repo="$CFG_REPO_NAME"
case "$id" in [0-9][0-9][0-9]) ;; *) echo "the ID must be three digits, like 011" >&2; exit 2 ;; esac
remote="${FREE_SPEC_REMOTE:-https://github.com/$repo.git}"

if ! listing="$(git ls-remote "$remote" 2>&1)"; then
  echo "cannot read the remote $remote; nothing deleted:" >&2
  echo "$listing" >&2
  exit 1
fi

found=""
branches=""
while read -r _ ref; do
  case "$ref" in
    refs/heads/autopilot/"$id"-*|refs/heads/autonomous/"$id"-*)
      found="$found $ref"; branches="$branches ${ref#refs/heads/}" ;;
    refs/sdd-claims/"$id"|refs/sdd-claims/"$id"-T*|refs/sdd-claims/run-"$id")
      found="$found $ref" ;;
  esac
done <<EOF
$listing
EOF

if [ -z "$found" ]; then
  echo "nothing to free for $id on $repo"
  exit 0
fi

refuse=0
for branch in $branches; do
  if ! open="$(gh pr list --repo "$repo" --head "$branch" --state open --json number --jq length 2>&1)"; then
    echo "cannot tell whether $branch has an open pull request:" >&2
    echo "$open" >&2
    refuse=1
  elif [ "$open" != 0 ]; then
    echo "$branch has an open pull request: close its pull request first" >&2
    refuse=1
  fi
done
if [ "$refuse" -ne 0 ]; then echo "nothing deleted" >&2; exit 1; fi

echo "$id on $repo:"
for ref in $found; do echo "  $ref"; done
if [ "$yes" -eq 0 ]; then
  echo "dry run: nothing deleted (run again with --yes to delete these)"
  exit 0
fi

deletes=""
for ref in $found; do deletes="$deletes :$ref"; done
# One atomic push: every ref goes, or none does.
# shellcheck disable=SC2086
git push --atomic --quiet "$remote" $deletes
echo "freed $id"
