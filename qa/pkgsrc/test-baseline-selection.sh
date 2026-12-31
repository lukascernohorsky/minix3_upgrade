#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Inert GitHub metadata model; no network, images or credentials.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$here"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' 0
expect_fail() {
    if "$@" > "$tmp/rejected" 2>&1; then echo "unexpected acceptance: $*" >&2; exit 1; fi
}
jq '.artifacts[].expires_at="2099-01-01T00:00:00Z"' fixtures/artifacts.json > "$tmp/fresh-arts"
jq '.jobs |= ([.[] | select(.name!="UEFI boot and primary installation")] +
 (.[5] as $base | ["UEFI HDD boot","UEFI ISO boot and primary installation",
 "UEFI primary installed (ide)","UEFI primary installed (ahci)","UEFI primary installed (guards)"] |
 to_entries | map($base + {id:(100+.key),name:.value})))' fixtures/jobs.json > "$tmp/split"
sh select-minix-baseline.sh fixtures/runs.json fixtures/jobs.json "$tmp/fresh-arts" | jq -e '.jobs==19' >/dev/null
sh select-minix-baseline.sh fixtures/runs.json "$tmp/split" "$tmp/fresh-arts" | jq -e '.jobs==23' >/dev/null
for fixture in fixtures/jobs.json "$tmp/split"; do
    for change in '.jobs|=.[0:-1]' '.jobs[0].conclusion="skipped"' '.jobs[1].name=.jobs[0].name' \
        '.jobs[0].name="Unknown lane"' '.jobs[0].run_id=1' '.jobs[0].head_sha="wrong"' \
        '.jobs[0].conclusion="failure"' '.total_count=100'; do
        jq "$change" "$fixture" > "$tmp/bad"
        expect_fail sh select-minix-baseline.sh fixtures/runs.json "$tmp/bad" "$tmp/fresh-arts"
    done
done
# Exact names, identities and outcomes observed in CI #146; only expiration
# dates are advanced for this deterministic historical fixture.
jq "{workflow_runs}" fixtures/ci146.json > "$tmp/ci146-runs"
jq "{jobs,total_count:(.jobs|length)}" fixtures/ci146.json > "$tmp/ci146-jobs"
jq "{artifacts} | .artifacts[].expires_at=\"2099-01-01T00:00:00Z\"" fixtures/ci146.json > "$tmp/ci146-artifacts"
sh select-minix-baseline.sh "$tmp/ci146-runs" "$tmp/ci146-jobs" "$tmp/ci146-artifacts" | jq -e '.jobs==25 and .run_number==146 and .installed_sata.id==18337434657' >/dev/null
for change in '.jobs|=.[0:-1] | .total_count=24' '.jobs |= map(if .name=="VirtIO RNG, SCSI and 9P (modern)" then .conclusion="skipped" else . end)' \
    '.jobs[0].name="Unknown lane"' '.jobs[1].name=.jobs[0].name' '.jobs[0].run_id=1' '.jobs[0].head_sha="wrong"' \
    '.jobs[0].conclusion="failure"' '.total_count=100'; do
    jq "$change" "$tmp/ci146-jobs" > "$tmp/bad"
    expect_fail sh select-minix-baseline.sh "$tmp/ci146-runs" "$tmp/bad" "$tmp/ci146-artifacts"
done
# Model newer successful reduced run and older fully qualified run.
jq '.workflow_runs += [(.workflow_runs[] | select(.run_number==123 and .name=="MINIX clean end-to-end build") | .id=52111467748 | .run_number=124)]' fixtures/runs.json > "$tmp/runs"
jq '.jobs[].run_id=52111467748 | .jobs[0].conclusion="skipped"' "$tmp/split" > "$tmp/newjobs"
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'MOCK'
#!/bin/sh
set -eu
[ "$#" -eq 2 ] && [ "$1" = api ]
case "$2" in
  */workflows/minix-e2e.yml/runs*) cat "$BASELINE_FIXTURE/runs";;
  */runs/52977315855/jobs*) cat "$BASELINE_FIXTURE/ci146-jobs";;
  */runs/52977315855/artifacts*) echo ci146-artifact >> "$BASELINE_FIXTURE/calls"; cat "$BASELINE_FIXTURE/ci146-artifacts";;
  */runs/52111467748/jobs*) cat "$BASELINE_FIXTURE/newjobs";;
  */runs/52111467747/jobs*) cat "$BASELINE_FIXTURE/oldjobs";;
  */runs/52111467748/artifacts*) echo newer-artifact >> "$BASELINE_FIXTURE/calls"; cat "$BASELINE_FIXTURE/newarts";;
  */runs/52111467747/artifacts*) echo older-artifact >> "$BASELINE_FIXTURE/calls"; cat "$BASELINE_FIXTURE/fresh-arts";;
  *) exit 88;;
esac
MOCK
chmod +x "$tmp/bin/gh"
cp fixtures/jobs.json "$tmp/oldjobs"
BASELINE_FIXTURE=$tmp
export BASELINE_FIXTURE
PATH="$tmp/bin:$PATH"; export PATH
: > "$tmp/calls"
sh resolve-live-baseline.sh | jq -e '.run_number==123 and .jobs==19' >/dev/null
test "$(cat "$tmp/calls")" = older-artifact
# The same newer run now qualifies in all 23 lanes; expired/missing
# artifacts must not cause a fallback to the still-good older image.
jq '.jobs[].run_id=52111467748' "$tmp/split" > "$tmp/newjobs"
jq '.artifacts[].workflow_run.id=52111467748' "$tmp/fresh-arts" > "$tmp/newarts"
: > "$tmp/calls"
sh resolve-live-baseline.sh | jq -e '.run_number==124 and .jobs==23' >/dev/null
test "$(cat "$tmp/calls")" = newer-artifact
jq '.artifacts[1].expired=true' "$tmp/newarts" > "$tmp/badarts"; mv "$tmp/badarts" "$tmp/newarts"
: > "$tmp/calls"
expect_fail sh resolve-live-baseline.sh
test "$(cat "$tmp/calls")" = newer-artifact
jq '.jobs[0].name="Unexpected renamed lane"' "$tmp/newjobs" > "$tmp/bad"; mv "$tmp/bad" "$tmp/newjobs"
: > "$tmp/calls"
expect_fail sh resolve-live-baseline.sh
test ! -s "$tmp/calls"
jq -s "{workflow_runs:(.[0].workflow_runs+.[1].workflow_runs)}" "$tmp/runs" "$tmp/ci146-runs" > "$tmp/combined-runs"
mv "$tmp/combined-runs" "$tmp/runs"
: > "$tmp/calls"
sh resolve-live-baseline.sh | jq -e '.run_number==146 and .jobs==25 and .installed_sata.id==18337434657' >/dev/null
test "$(cat "$tmp/calls")" = ci146-artifact
echo 'PASS: full 19/23/25 matrices, 24 malformed/reduced job controls, newest full and reduced live resolution, no artifact fallback or unknown lane'
