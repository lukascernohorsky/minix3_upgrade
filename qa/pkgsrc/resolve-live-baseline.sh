#!/bin/sh
# Host only. Read-only GitHub metadata; requires gh CLI with Actions read access.
# Skip reviewed reduced matrices; do not fall back after selecting a full run.
set -eu
repo=lukascernohorsky/minix3_upgrade
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' 0
gh api "repos/$repo/actions/workflows/minix-e2e.yml/runs?status=success&per_page=100" > "$work/runs.json"
jq -ec -L "$here" 'include "baseline-jobs";
  [.workflow_runs[]|successful_i386]|sort_by(.run_number,.run_attempt)|reverse|.[]' \
  "$work/runs.json" > "$work/candidates"
while IFS= read -r candidate; do
    id=$(printf '%s\n' "$candidate" | jq -er '.id')
    case "$id" in ''|*[!0-9]*) exit 1;; esac
    printf '%s\n' "$candidate" > "$work/run.json"
    gh api "repos/$repo/actions/runs/$id/jobs?filter=latest&per_page=100" > "$work/jobs.json"
    state=$(jq -ern -L "$here" --slurpfile run "$work/run.json" --slurpfile payload "$work/jobs.json" \
      'include "baseline-jobs"; check_job_inventory($run[0];$payload[0]).state')
    case "$state" in
      reduced) continue;;
      full)
        jq '{workflow_runs:[.]}' "$work/run.json" > "$work/selected.json"
        gh api "repos/$repo/actions/runs/$id/artifacts?per_page=100" > "$work/artifacts.json"
        # This is the newest qualified full run: any artifact failure stops.
        sh "$here/select-minix-baseline.sh" "$work/selected.json" "$work/jobs.json" "$work/artifacts.json"
        exit 0;;
      *) exit 1;;
    esac
done < "$work/candidates"
echo 'No reviewed full i386 run in the retrieved successful runs' >&2
exit 1
