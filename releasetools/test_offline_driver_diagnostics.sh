#!/bin/sh
# Local CPU-only metadata and developer-report preflight. No devices or VM.
set -eu
cd "$(dirname "$0")/.."
usage() { echo "usage: $0 [--amd64-tree <checkout>]" >&2; }
amd64_tree=
case "$#" in
    0) : ;;
    2)
        [ "$1" = --amd64-tree ] || { usage; exit 2; }
        [ -d "$2" ] || { usage; exit 2; }
        amd64_tree=$(CDPATH= cd -- "$2" && pwd)
        ;;
    *) usage; exit 2 ;;
esac
# Ensure USB2 and all component invocations select identical target headers.
if [ -z "$amd64_tree" ] && [ -d "$PWD/sys/arch/amd64/include" ] &&
    [ -d "$PWD/minix/include/arch/x86_64/include" ]; then
    amd64_tree=$PWD
fi
if [ -n "$amd64_tree" ]; then
    for path in sys/arch/amd64/include minix/include/arch/x86_64/include sys/arch/x86/include; do
        [ -d "$amd64_tree/$path" ] || { echo "Missing amd64 target headers: $path" >&2; exit 2; }
    done
    [ -f "$amd64_tree/sys/sys/stdint.h" ] || { echo 'Missing amd64 stdint header' >&2; exit 2; }
    echo 'Explicit native amd64 header revision:'
    git -C "$amd64_tree" rev-parse HEAD
else
    echo 'Native amd64 header check not requested/available; ELF64 host fixtures are not native target objects.'
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
run()
{
    label=$1; shift
    printf '\n== %s ==\n' "$label"
    if "$@"; then
        printf 'PASS: %s\n' "$label"
    else
        status=$?
        printf 'FAIL: %s (exit %s)\n' "$label" "$status" >&2
        exit "$status"
    fi
}
# Compile reports not executed in their underlying fixture scripts.
# Battery report is already run in its component script with same UBSan flags.
report_check()
{
    report=$1; core=$2; source=$3; mode=$4; shift 4
    if [ "$mode" = 1 ]; then
        set -- -fsanitize=undefined -fno-sanitize-recover=all
    else
        set --
    fi
    "${CC:-cc}" -m64 -std=c99 -O2 -Wall -Wextra -Werror -pedantic -Wformat=2 "$@" \
        -I"$core" "releasetools/$report/report.c" "$core/$source" \
        -o "$work/$report" || return $?
    case "$report" in
        hda-metadata-report|usb2-audio-report|usb2-camera-report|usb2-power-report)
            sh releasetools/test_report_success_status.sh "releasetools/$report/check.sh" "$work/$report" ;;
        *) sh "releasetools/$report/check.sh" "$work/$report" ;;
    esac
}
for mode in 0 1; do
    if [ -n "$amd64_tree" ]; then set -- --amd64-tree "$amd64_tree"; else set --; fi
    run "USB2 host fixtures UBSAN=$mode" env USB2_UBSAN="$mode" sh releasetools/test_usb2hcd.sh
    run "USB2 audio report UBSAN=$mode" report_check usb2-audio-report minix/drivers/usb/usb2hcd configuration_descriptor.c "$mode"
    run "USB2 camera report UBSAN=$mode" report_check usb2-camera-report minix/drivers/usb/usb2hcd configuration_descriptor.c "$mode"
    run "USB2 power report UBSAN=$mode" report_check usb2-power-report minix/drivers/usb/usb2hcd configuration_descriptor.c "$mode"
    run "ACPI battery and report UBSAN=$mode" env ACPI_BATTERY_UBSAN="$mode" sh releasetools/test_acpi_battery_metadata.sh "$@"
    run "ACPI adapter/lid and report UBSAN=$mode" env ACPI_POWER_STATUS_UBSAN="$mode" sh releasetools/test_acpi_power_status_metadata.sh "$@"
    run "ACPI thermal metadata UBSAN=$mode" env ACPI_THERMAL_UBSAN="$mode" sh releasetools/test_acpi_thermal_metadata.sh "$@"
    run "Elantech metadata UBSAN=$mode" env ELANTECH_UBSAN="$mode" sh releasetools/test_elantech_legacy.sh "$@"
    run "HDA metadata UBSAN=$mode" env HDA_UBSAN="$mode" sh releasetools/test_hda_metadata.sh "$@"
    run "HDA report UBSAN=$mode" report_check hda-metadata-report minix/drivers/audio/hdaudio_metadata hda_metadata.c "$mode"
    run "GMA945 metadata UBSAN=$mode" env GMA945_UBSAN="$mode" sh releasetools/test_gma945_metadata.sh "$@"
    run "Ralink metadata UBSAN=$mode" env RAL_UBSAN="$mode" sh releasetools/test_ral_metadata.sh "$@"
done
run 'USB2 production i386/portable core object and report links' env USB2_AMD64_HEADER_ROOT="$amd64_tree" sh releasetools/test_usb2_i386_compile.sh
run 'USB2 real object-inspector failure propagation' sh releasetools/test_usb2_inspection_status.sh
run 'Raw artifact checksum verifier' sh releasetools/test_verify_minix_artifact.sh
run 'BIOS/UEFI USB profile layout verifier' sh releasetools/test_verify_minix_usb_artifact.sh
run 'Verified USB readback prefix comparison' sh releasetools/test_verify_minix_usb_readback.sh
run 'Eee PC operator record and BIOS artifact selection' sh releasetools/test_eee1000h_offline_qa.sh
echo 'All selected offline driver diagnostics passed (no hardware/runtime qualification).'
