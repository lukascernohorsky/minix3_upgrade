#!/usr/bin/env bash
# The real ISO boot is a prerequisite of the primary installation. Keep
# this production scheduling entrypoint independently testable.
set -euo pipefail
test "$#" -eq 5 || { echo "usage: $0 ISO CODE VARS RESULTS SNAPSHOT" >&2; exit 2; }
iso=$1
code=$2
vars_template=$3
out=$4
snapshot=$5
test ! -e "$snapshot" && test ! -L "$snapshot" || {
    echo "Primary snapshot target already exists" >&2; exit 2;
}
here="$(dirname "$0")"
mkdir -p "$out/uefi-cd"
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-uefi-cd.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd_status=0
install_status=0
cp "$vars_template" "$work/CD_VARS.fd"
python3 "$here/test_minix_uefi.py" --cdrom "$iso" "$code" "$work/CD_VARS.fd" "$out/uefi-cd" > "$out/uefi-cd-test.log" 2>&1 || cd_status=$?
if [ "$cd_status" -eq 0 ]; then
    mkdir -p "$(dirname "$snapshot")"
    bash "$here/ci_test_minix_uefi_install.sh" "$iso" "$code" "$vars_template" "$out" prepare "$snapshot" > "$out/uefi-install-test.log" 2>&1 || install_status=$?
else
    echo "UEFI install not run because ISO boot failed." > "$out/uefi-install-test.log"
    install_status=1
fi
cat "$out/uefi-cd-test.log"
cat "$out/uefi-install-test.log"
printf 'UEFI ISO exit=%s; UEFI primary preparation exit=%s\n' "$cd_status" "$install_status"
test "$cd_status" -eq 0 && test "$install_status" -eq 0
