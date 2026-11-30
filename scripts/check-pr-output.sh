#!/usr/bin/env bash
# Check a run's pull request (spec 011, AC-1, AC-2, AC-5).
# Usage: scripts/check-pr-output.sh <PR> <done|parked> [<author>]
#   The repository, the base branch, and the bot come from config/runtime.yaml (repo.name,
#   repo.branch, bot.*; spec 013). author defaults to the repo's owner, who owns the run's git
#   token (DEC-17).
# Fails unless: the base is <base>; the PR is a draft exactly when the outcome is parked; it is
# open, not merged, and has no APPROVED review; its author is <author>; every commit's author
# and committer are the bot (Co-Authored-By trailers are fine); and run-result.json in the spec
# folder on the head branch has a last run with the expected outcome.
set -euo pipefail

usage() { echo "usage: $0 <PR> <done|parked> [<author>]" >&2; exit 2; }
[ $# -ge 2 ] && [ $# -le 3 ] || usage
. "$(dirname "$0")/lib/config.sh"
cfg_need repo.name repo.branch bot.name bot.email
repo="$CFG_REPO_NAME"; base="$CFG_REPO_BRANCH"
pr="$1"; expect="$2"; author="${3:-${repo%%/*}}"
case "$expect" in done|parked) ;; *) usage ;; esac
BOT_NAME="$CFG_BOT_NAME"
BOT_EMAIL="$CFG_BOT_EMAIL"

problems=0
bad() { echo "FAIL: $*" >&2; problems=$((problems + 1)); }

view="$(gh pr view "$pr" --repo "$repo" --json isDraft,baseRefName,author,state,headRefName,mergedAt,url)"
echo "pull request: $(jq -r .url <<<"$view")"
head="$(jq -r .headRefName <<<"$view")"
echo "branch: $head"

[ "$(jq -r .baseRefName <<<"$view")" = "$base" ] || bad "base is $(jq -r .baseRefName <<<"$view"), not $base"
draft="$(jq -r .isDraft <<<"$view")"
if [ "$expect" = parked ]; then
  [ "$draft" = true ] || bad "a parked run's pull request must be a draft"
else
  [ "$draft" = false ] || bad "a done run's pull request must be ready, not a draft"
fi
[ "$(jq -r .state <<<"$view")" = OPEN ] || bad "the pull request is $(jq -r .state <<<"$view"), not OPEN"
[ "$(jq -r '.mergedAt // ""' <<<"$view")" = "" ] || bad "the pull request is merged"
[ "$(jq -r .author.login <<<"$view")" = "$author" ] || bad "the author is $(jq -r .author.login <<<"$view"), not $author"

approved="$(gh api "repos/$repo/pulls/$pr/reviews" --jq '[.[] | select(.state == "APPROVED")] | length')"
[ "$approved" = 0 ] || bad "the pull request has $approved approving review(s)"

others="$(gh api --paginate "repos/$repo/pulls/$pr/commits" --jq \
  ".[] | select(.commit.author.name != \"$BOT_NAME\" or .commit.author.email != \"$BOT_EMAIL\" or .commit.committer.name != \"$BOT_NAME\" or .commit.committer.email != \"$BOT_EMAIL\") | .sha[0:7]")"
count="$(gh api --paginate "repos/$repo/pulls/$pr/commits" --jq 'length')"
echo "commits: $count"
[ -z "$others" ] || bad "commits not authored and committed by the bot: $(echo $others)"

id="$(sed -n 's#^[a-z]*/\([0-9][0-9][0-9]\)-.*#\1#p' <<<"$head")"
if [ -z "$id" ]; then
  bad "the branch $head is not a run branch (<mode>/<ID>-<slug>)"
else
  folder="$(gh api "repos/$repo/contents/specs?ref=$head" --jq ".[] | select(.type == \"dir\" and (.name | startswith(\"$id-\"))) | .path")"
  if [ "$(grep -c . <<<"$folder")" != 1 ]; then
    bad "expected one spec folder $id-* on $head, found: $(echo $folder)"
  else
    outcome="$(gh api "repos/$repo/contents/$folder/run-result.json?ref=$head" -H "Accept: application/vnd.github.raw" | jq -r '.runs[-1].outcome')"
    echo "spec folder: $folder  outcome: $outcome"
    [ "$outcome" = "$expect" ] || bad "the last run's outcome is $outcome, not $expect"
  fi
fi

[ "$problems" -eq 0 ] || exit 1
echo "PASS: pull request $pr is a $expect run's output"
