#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd); cd "$here"
sh test-baseline-selection.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' 0
jq '.artifacts[].expires_at="2099-01-01T00:00:00Z"' fixtures/artifacts.json > "$tmp/fresh-arts"
sh select-minix-baseline.sh fixtures/runs.json fixtures/jobs.json "$tmp/fresh-arts" > "$tmp/ok"
jq -S '.installed_sata.expires_at="2099-01-01T00:00:00Z" | .release_images.expires_at="2099-01-01T00:00:00Z"' minix-baseline.json > "$tmp/expected"; jq -S . "$tmp/ok" > "$tmp/sorted"; cmp "$tmp/expected" "$tmp/sorted"
expect_fail() { if "$@" >/dev/null 2>&1; then echo "unexpected success: $*" >&2; exit 1; fi; }
for change in '.jobs[0].conclusion="skipped"' '.jobs[0].run_id=1' '.jobs[0].name="unrelated"' '.jobs|=.[0:18]' '.jobs[1].name=.jobs[0].name'; do
  jq "$change" fixtures/jobs.json > "$tmp/bad"; expect_fail sh select-minix-baseline.sh fixtures/runs.json "$tmp/bad" "$tmp/fresh-arts"
 done
for change in '.artifacts[0].expired=true' '.artifacts[0].digest="sha256:abc"' '.artifacts[0].workflow_run.head_sha="wrong"' '.artifacts|=.[0:1]' '.artifacts += [.artifacts[0]]' '.artifacts[0].expires_at="2000-01-01T00:00:00Z"'; do
  jq "$change" "$tmp/fresh-arts" > "$tmp/bad"; expect_fail sh select-minix-baseline.sh fixtures/runs.json fixtures/jobs.json "$tmp/bad"
 done
# Live expiration is desirable; the recorded fixture is not perpetual evidence.
# checks of distfiles are optional if archives are not present in the checkout.
if [ -d distfiles ]; then
  for p in libai agent ide; do
    f=$(printf '%s\n' distfiles/$p-*.tar.gz); sh verify-distfile.sh "$p" "$f"
    cp "$f" "$tmp/${f##*/}"; printf x >> "$tmp/${f##*/}"
    expect_fail sh verify-distfile.sh "$p" "$tmp/${f##*/}"
  done
fi
expect_fail sh guest-qualify.sh /tmp all
MINIX_QA_DISPOSABLE=1 expect_fail sh guest-qualify.sh /tmp all
printf '%s\n' 'OVERLAY_METADATA_CHECKS_PASS (not native MINIX qualification)'
