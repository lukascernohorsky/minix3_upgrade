#!/bin/sh
# Validate an already retrieved GitHub REST run list, corresponding job list and
# artifact list. Host only; no secrets, download or decisions based on job logs.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: select-minix-baseline.sh runs.json jobs.json artifacts.json' >&2; exit 2; }
# Select newest *successful complete i386 release workflow*, not AMD64 diagnostics.
# Full job set is required, not just success on a reduced/skipped matrix.
jq -en --slurpfile runs "$1" --slurpfile jobs "$2" --slurpfile arts "$3" '
  def require($x; $m): if $x then . else error($m) end;
  def item($a; $n; $id; $sha):
    [$a[] | select(.name==$n and .workflow_run.id==$id and .workflow_run.head_sha==$sha and .expired==false and (.digest|test("^sha256:[0-9a-f]{64}$")) and (.expires_at|fromdateiso8601)>now)] |
    if length==1 then .[0] | {id,name,sha256:(.digest|sub("^sha256:";"")),expires_at} else error("missing or ambiguous qualified artifact: "+$n) end;
  ($runs[0].workflow_runs | map(select(.name=="MINIX clean end-to-end build" and .status=="completed" and .conclusion=="success")) | sort_by(.run_number,.run_attempt) | last) as $r |
  require($r != null; "no successful full MINIX run") |
  require(($r.head_sha|test("^[a-f0-9]{40}$")); "invalid commit identity") |
  ($jobs[0].jobs) as $j |
  require(($j|length)==19 and ([$j[].name]|unique|length)==19 and ([$j[]|select(.run_id==$r.id and .status=="completed" and .conclusion=="success")]|length)==19; "selected run did not complete all 19 jobs") |
  require(([$j[].name] | sort)==(["build","Experimental BIOS USB installation (Atom N270, 2 GiB)","GPT USB reinstall F (format home)","MBR USB reinstall R (preserve home)","Clean USB to SATA installation","UEFI boot and primary installation","BIOS boot and installation","USB display and keyboard","UEFI secondary installation and moved disk","VirtIO block and network (modern)","VirtIO block and network (legacy)","GPT USB reinstall R (preserve home)","MBR USB reinstall F (format home, secondary disk)","Installed SATA boot, POSIX and VM checks","Extended runtime and SMP","Installed SATA display and keyboard","Package verified USB image","Require each selected MINIX test lane","Package boot images"]|sort); "full i386 job inventory changed; review before qualification") |
  {repository:"lukascernohorsky/minix3_upgrade",architecture:"i386",workflow:$r.name,run_number:$r.run_number,run_id:$r.id,head_sha:$r.head_sha,jobs:19,installed_sata:item($arts[0].artifacts;"minix-ci-installed-sata";$r.id;$r.head_sha),release_images:item($arts[0].artifacts;"minix-images";$r.id;$r.head_sha)}'
