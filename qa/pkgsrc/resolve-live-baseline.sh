#!/bin/sh
# Host only. Read-only GitHub metadata; requires gh CLI with Actions read access.
# Do not choose an older image if the latest full release artifact is unavailable.
set -eu
repo=lukascernohorsky/minix3_upgrade
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' 0
gh api "repos/$repo/actions/workflows/minix-e2e.yml/runs?status=success&per_page=100" > "$work/runs.json"
id=$(jq -er '[.workflow_runs[]|select(.name=="MINIX clean end-to-end build" and .status=="completed" and .conclusion=="success")]|sort_by(.run_number,.run_attempt)|last|.id' "$work/runs.json")
case "$id" in ''|*[!0-9]*) exit 1;; esac
gh api "repos/$repo/actions/runs/$id/jobs?per_page=100" > "$work/jobs.json"
gh api "repos/$repo/actions/runs/$id/artifacts?per_page=100" > "$work/artifacts.json"
sh "$here/select-minix-baseline.sh" "$work/runs.json" "$work/jobs.json" "$work/artifacts.json"
