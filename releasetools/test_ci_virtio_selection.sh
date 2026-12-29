#!/bin/sh
# Exercise exact CI lane planner and result gate without QEMU or network.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flow=.github/workflows/minix-e2e.yml
awk '
  /^        id: plan$/ { found=1 }
  found && /^        run: \|$/ { active=1; next }
  active && /^      - / { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/plan.sh"
test -s "$tmp/plan.sh"
bash -n "$tmp/plan.sh"
for full in true false; do
    for legacy in true false; do
        for network in true false; do
            for ref in refs/heads/test/uefi-usb-installer refs/heads/integration/x86-unified-candidate; do
                : > "$tmp/plan"
                GITHUB_REF=$ref FULL_CI=$full EXTENDED_CI=$full REQUEST_VIRTIO=$legacy \
                  VIRTIO_NETWORK_REQUEST=$network REQUEST_REINSTALL=false REQUEST_GPT=off \
                  REQUEST_BIOS_USB=false REQUEST_FAILED_IMAGES=false GITHUB_OUTPUT="$tmp/plan" \
                  bash "$tmp/plan.sh"
                expected=false
                if [ "$full" = true ] || [ "$legacy" = true ] || [ "$network" = true ]; then
                    expected=true
                fi
                grep -qx "virtio_runtime=$expected" "$tmp/plan"
                grep -qx "virtio_network=$network" "$tmp/plan"
                if [ "$full" = true ]; then
                    for lane in boot usb mbr gpt_r gpt_f extended publish bios_usb; do
                        grep -qx "$lane=true" "$tmp/plan"
                    done
                fi
            done
        done
    done
done
# Execute exact result-verifier body against ordinary local JSON fixtures.
awk '
  /<<.PYNET.$/ { active=1; next }
  active && /^          PYNET$/ { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/verify.py"
test -s "$tmp/verify.py"
printf '%s\n' '{"login":true,"virtio_network_functional":"DHCPv4, static IPv6, SLAAC and isolated gateway reachability"}' > "$tmp/status.json"
python3 "$tmp/verify.py" "$tmp/status.json"
for status in '{"login":false,"virtio_network_functional":"DHCPv4, static IPv6, SLAAC and isolated gateway reachability"}' \
              '{"login":true}' '{"login":true,"virtio_network_functional":"static IPv4 only"}' '{}'; do
    printf '%s\n' "$status" > "$tmp/status.json"
    if python3 "$tmp/verify.py" "$tmp/status.json" > "$tmp/log" 2>&1; then
        echo 'Missing network qualification accepted' >&2
        exit 1
    fi
    grep -q 'Missing completed guest network qualification' "$tmp/log"
done
grep -Fq 'transport: [legacy, modern]' "$flow"
grep -Fq 'options=(--virtio --virtio-net)' "$flow"
grep -Fq 'true) options+=(--virtio-net-functional)' "$flow"
grep -Fq 'sha256sum --strict -c .ci-fixture-sha256' "$flow"
echo 'PASS: 16 exact lane plans, 5 exact result-gate cases, both transport selectors retained'
