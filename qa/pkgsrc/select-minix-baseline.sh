#!/bin/sh
# Validate the selected successful run, its exact full jobs and its artifacts.
# Host only; no secrets, download or decisions based on job logs.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: select-minix-baseline.sh runs.json jobs.json artifacts.json' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
jq -en -L "$here" --slurpfile runs "$1" --slurpfile jobs "$2" --slurpfile arts "$3" '
  include "baseline-jobs";
  def require($x; $m): if $x then . else error($m) end;
  def item($a; $n; $id; $sha):
    [$a[] | select(.name==$n and .workflow_run.id==$id and .workflow_run.head_sha==$sha and .expired==false and (.digest|test("^sha256:[0-9a-f]{64}$")) and (.expires_at|fromdateiso8601)>now)] |
    if length==1 then .[0] | {id,name,sha256:(.digest|sub("^sha256:";"")),expires_at} else error("missing or ambiguous qualified artifact: "+$n) end;
  ($runs[0].workflow_runs | map(successful_i386) | sort_by(.run_number,.run_attempt) | last) as $r |
  require($r != null; "no successful full MINIX run") |
  check_job_inventory($r;$jobs[0]) as $inventory |
  require($inventory.state=="full"; "selected run is a reduced matrix") |
  {repository:"lukascernohorsky/minix3_upgrade",architecture:"i386",workflow:$r.name,run_number:$r.run_number,run_id:$r.id,head_sha:$r.head_sha,jobs:$inventory.jobs,installed_sata:item($arts[0].artifacts;"minix-ci-installed-sata";$r.id;$r.head_sha),release_images:item($arts[0].artifacts;"minix-images";$r.id;$r.head_sha)}'
