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
            for devices in true false; do
                for ref in refs/heads/test/uefi-usb-installer refs/heads/integration/x86-unified-candidate; do
                    : > "$tmp/plan"
                    GITHUB_REF=$ref FULL_CI=$full EXTENDED_CI=$full REQUEST_VIRTIO=$legacy \
                      VIRTIO_NETWORK_REQUEST=$network VIRTIO_DEVICE_REQUEST=$devices \
                      REQUEST_REINSTALL=false REQUEST_GPT=off REQUEST_BIOS_USB=false \
                      REQUEST_FAILED_IMAGES=false GITHUB_OUTPUT="$tmp/plan" bash "$tmp/plan.sh"
                    expected=false
                    if [ "$full" = true ] || [ "$legacy" = true ] || [ "$network" = true ] || [ "$devices" = true ]; then
                        expected=true
                    fi
                    grep -qx "virtio_runtime=$expected" "$tmp/plan"
                    grep -qx "virtio_network=$network" "$tmp/plan"
                    grep -qx "virtio_devices=$devices" "$tmp/plan"
                    python3 - "$tmp/plan" "$devices" <<'PYPLAN'
import json,sys
plan=dict(line.rstrip("\n").split("=",1) for line in open(sys.argv[1]))
scopes=("network","devices") if sys.argv[2]=="true" else ("network",)
assert json.loads(plan["virtio_matrix"]) == [
    {"transport": transport, "scope": scope}
    for scope in scopes for transport in ("legacy", "modern")]
PYPLAN
                    if [ "$full" = true ]; then
                        for lane in boot usb mbr gpt_r gpt_f extended publish bios_usb; do
                            grep -qx "$lane=true" "$tmp/plan"
                        done
                    fi
                done
            done
        done
    done
done
# Exercise the exact option selector without starting QEMU or a network.
awk '
  /^          options=\(--virtio\)$/ { active=1 }
  active && /^          python3 releasetools\/test_minix_uefi.py/ { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/options.sh"
test -s "$tmp/options.sh"
printf '%s\n' 'printf "%s " "${options[@]}"' >> "$tmp/options.sh"
bash -n "$tmp/options.sh"
for transport in legacy modern; do
    for network in true false; do
        for scope in network devices; do
            got=$(TRANSPORT=$transport NETWORK_FUNCTIONAL=$network QUALIFICATION=$scope bash "$tmp/options.sh")
            expected="--virtio "
            case "$scope" in
                network)
                    expected="$expected--virtio-net "
                    if [ "$network" = true ]; then expected="$expected--virtio-net-functional "; fi ;;
                devices) expected="$expected--virtio-rng --virtio-scsi --virtio-9p " ;;
            esac
            if [ "$transport" = modern ]; then expected="$expected--virtio-modern "; fi
            test "$got" = "$expected"
        done
    done
done
if TRANSPORT=invalid NETWORK_FUNCTIONAL=true QUALIFICATION=network bash "$tmp/options.sh" >"$tmp/log" 2>&1 ||
   TRANSPORT=legacy NETWORK_FUNCTIONAL=true QUALIFICATION=invalid bash "$tmp/options.sh" >"$tmp/log" 2>&1; then
    echo 'Invalid VirtIO scope or transport accepted' >&2
    exit 1
fi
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
grep -Fq 'include: ${{ fromJSON(needs.build.outputs.virtio_matrix) }}' "$flow"
grep -Fq 'options+=(--virtio-net)' "$flow"
grep -Fq 'true) options+=(--virtio-net-functional)' "$flow"
grep -Fq 'sha256sum --strict -c .ci-fixture-sha256' "$flow"
echo 'PASS: 32 exact lane plans, 8 independent option sets, 5 exact network gates'
# The device qualification gate is separate: all three real-QEMU result
# markers must be present. These fixtures validate only the gate.
awk '
  /<<.PYDEVICE.$/ { active=1; next }
  active && /^          PYDEVICE$/ { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/verify-devices.py"
test -s "$tmp/verify-devices.py"
printf '%s\n' '{"login":true,"virtio_rng":"two starts, device completion and zero-credit pool ingress, read and stop","virtio_scsi":"guest write/read/close and exact host scratch image persistence","virtio_9p":"two guest 9P mount/offset/EOF/nested/directory cycles, multi-block cmp, write/link denied"}' > "$tmp/devices.json"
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
# A keyboard-only request must still build the current source, not restore
# the historical CI #146 artifact, and include the UEFI job in acceptance.
: > "$tmp/plan"
GITHUB_REF=refs/heads/test/uefi-usb-installer FULL_CI=false EXTENDED_CI=false \
  REQUEST_VIRTIO=false VIRTIO_NETWORK_REQUEST=false VIRTIO_DEVICE_REQUEST=false \
  REQUEST_REINSTALL=false REQUEST_GPT=off REQUEST_BIOS_USB=false \
  REQUEST_FAILED_IMAGES=false KEYBOARD_FRESH_REQUEST=true FRESH_IMAGE_REQUEST=true \
  GITHUB_OUTPUT="$tmp/plan" bash "$tmp/plan.sh"
grep -qx 'boot=true' "$tmp/plan"
grep -Fq "contains(github.event.head_commit.message, '[minix-virtio-input-fresh]')" "$flow"
grep -Fq "env.FRESH_IMAGE_REQUEST != 'true' && env.FULL_CI != 'true'" "$flow"
awk '
  /<<.PYKEYBOARD.$/ { active=1; next }
  active && /^          PYKEYBOARD$/ { exit }
  active { sub(/^          /, ""); print }
' "$flow" > "$tmp/verify-keyboard.py"
test -s "$tmp/verify-keyboard.py"
printf '%s\n' '{"login":true,"virtio_keyboard_captures":[1,2],"virtio_keyboard_nodes":{"1":0,"2":0},"virtio_input":"two private VirtIO keyboard press/release captures and clean restart"}' > "$tmp/keyboard.json"
python3 "$tmp/verify-keyboard.py" "$tmp/keyboard.json"
for remove in login virtio_keyboard_captures virtio_keyboard_nodes virtio_input; do
    python3 - "$tmp/keyboard.json" "$remove" > "$tmp/bad.json" <<'PY'
import json,sys
with open(sys.argv[1]) as f:data=json.load(f)
del data[sys.argv[2]]
print(json.dumps(data))
PY
    if python3 "$tmp/verify-keyboard.py" "$tmp/bad.json" > "$tmp/log" 2>&1; then
        echo "Missing keyboard qualification accepted: $remove" >&2; exit 1
    fi
    grep -q 'Missing completed guest keyboard qualification' "$tmp/log"
done
echo 'PASS: fresh-image keyboard lane selection and 5 exact receipt gates'

# A fresh FS request must get an actual build, not reuse prior images or
# accidentally request keyboard/network/device qualification.
: > "$tmp/plan"
GITHUB_REF=refs/heads/test/uefi-usb-installer FULL_CI=false EXTENDED_CI=false \
  REQUEST_VIRTIO=false VIRTIO_NETWORK_REQUEST=false VIRTIO_DEVICE_REQUEST=false \
  REQUEST_REINSTALL=false REQUEST_GPT=off REQUEST_BIOS_USB=false \
  REQUEST_FAILED_IMAGES=false FS_FRESH_REQUEST=true FRESH_IMAGE_REQUEST=true \
  GITHUB_OUTPUT="$tmp/plan" bash "$tmp/plan.sh"
grep -qx 'boot=true' "$tmp/plan"
grep -qx 'virtio_runtime=false' "$tmp/plan"
grep -Fq "contains(github.event.head_commit.message, '[minix-virtio-fs-fresh]')" "$flow"
grep -Fq "if: env.FS_FRESH_REQUEST == 'true' && matrix.firmware == 'uefi'" "$flow"
grep -Fq 'bash releasetools/ci_test_minix_virtio_fs.sh' "$flow"
bash -n releasetools/ci_test_minix_virtio_fs.sh
python3 -B releasetools/test_qa_virtio_fs.py
echo 'PASS: fresh-image VirtIO-FS lane selection and receipt models'

# 9P multi-block acceptance is a fresh production image, both device transports.
: > "$tmp/plan"
GITHUB_REF=refs/heads/develop FULL_CI=false EXTENDED_CI=false \
  REQUEST_VIRTIO=true VIRTIO_NETWORK_REQUEST=false VIRTIO_DEVICE_REQUEST=true \
  REQUEST_REINSTALL=false REQUEST_GPT=off REQUEST_BIOS_USB=false \
  REQUEST_FAILED_IMAGES=false FRESH_IMAGE_REQUEST=true \
  GITHUB_OUTPUT="$tmp/plan" bash "$tmp/plan.sh"
grep -qx 'boot=true' "$tmp/plan"
grep -qx 'virtio_runtime=true' "$tmp/plan"
grep -qx 'virtio_devices=true' "$tmp/plan"
grep -Fq '"transport":"legacy","scope":"devices"' "$tmp/plan"
grep -Fq '"transport":"modern","scope":"devices"' "$tmp/plan"
grep -Fq "contains(github.event.head_commit.message, '[minix-virtio-9p-fresh]')" "$flow"
echo 'PASS: fresh-image 9P multi-block lane selection in both transports'

# Explicit clean qualification on the existing develop ref permits a
# single full push candidate without carrying forward a toolchain cache.
grep -F "CLEAN_BUILD:" "$flow" | grep -Fq "github.ref == 'refs/heads/develop' && contains(github.event.head_commit.message, '[minix-clean]')"
grep -Fq "env.CLEAN_BUILD != 'true' && steps.image-cache-check.outputs.reused != 'true'" "$flow"
