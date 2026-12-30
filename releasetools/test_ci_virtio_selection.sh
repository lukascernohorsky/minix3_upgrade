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
# The device qualification gate is separate: all three real-QEMU result
# markers must be present. These fixtures validate only the gate.
awk '
  /<<.PYDEVICE.$/ { active=1; next }
  active && /^          PYDEVICE$/ { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/verify-devices.py"
test -s "$tmp/verify-devices.py"
printf '%s\n' '{"login":true,"virtio_rng":"two starts, device completion and zero-credit pool ingress, read and stop","virtio_scsi":"guest write/read/close and exact host scratch image persistence","virtio_9p":"two guest mount/read/metadata/unmount cycles, write/link denied"}' > "$tmp/devices.json"
python3 "$tmp/verify-devices.py" "$tmp/devices.json"
for remove in login virtio_rng virtio_scsi virtio_9p; do
    python3 - "$tmp/devices.json" "$remove" > "$tmp/bad.json" <<'PY'
import json,sys
with open(sys.argv[1]) as f:
    data=json.load(f)
del data[sys.argv[2]]
print(json.dumps(data))
PY
    if python3 "$tmp/verify-devices.py" "$tmp/bad.json" > "$tmp/log" 2>&1; then
        echo "Missing device qualification accepted: $remove" >&2
        exit 1
    fi
    grep -q 'Missing completed VirtIO service guest qualification' "$tmp/log"
done
grep -Fq 'options+=(--virtio-rng --virtio-scsi --virtio-9p)' "$flow"
grep -Fq "contains(github.event.head_commit.message, '[minix-virtio-devices]')" "$flow"
for opt in --virtio-scsi --virtio-9p; do
    if python3 releasetools/test_minix_uefi.py "$opt" --cdrom a b c d >"$tmp/log" 2>&1; then
        echo "Incompatible device probe accepted: $opt" >&2; exit 1
    fi
    grep -q 'optional VirtIO service checks require an installed-system HDD snapshot' "$tmp/log"
done
echo 'PASS: device qualification gate and incompatible-media CLI checks'
