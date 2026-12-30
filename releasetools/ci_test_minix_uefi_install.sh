#!/usr/bin/env bash
# Run one independent installation group (or both for local use).
# CI can export one successful primary installation and test independent
# pristine copies on distinct runners; local all/primary remain intact.
set -euo pipefail

iso=$1
code=$2
vars_template=$3
out=$4
mode=${5:-all}
case "$mode" in
    all|primary|secondary)
        test "$#" -le 5 || { echo "Unexpected snapshot argument" >&2; exit 2; }
        ;;
    prepare|ide|ahci|guards)
        test "$#" -eq 6 || { echo "Missing or unexpected primary snapshot argument" >&2; exit 2; }
        snapshot=$6
        if [ "$mode" = prepare ]; then
            test ! -e "$snapshot" && test ! -L "$snapshot" || {
                echo "Primary snapshot target already exists" >&2; exit 2;
            }
        else
            test -f "$snapshot" && test ! -L "$snapshot" &&
                test "$(stat -c %s "$snapshot")" -eq 4294967296 || {
                echo "Invalid primary installation snapshot" >&2; exit 2;
            }
        fi
        ;;
    *) echo "Invalid UEFI install group" >&2; exit 2 ;;
esac
harness="$(dirname "$0")/test_minix_uefi.py"
mkdir -p "$out"
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-uefi-install.XXXXXX")
trap 'rm -rf "$work"' EXIT
disk=$work/target.img
summary=$out/uefi-install-results.tsv
printf 'test\tresult\texit\n' > "$summary"
failed=0
run_case() {
    local name=$1 rc=0
    shift
    (
        cp "$vars_template" "$work/$name.fd" || exit $?
        python3 "$harness" "$@" "$code" "$work/$name.fd" "$out/$name"
    ) > "$out/$name-case.log" 2>&1 || rc=$?
    if (( rc == 0 )); then
        printf '%s\tPASS\t0\n' "$name" >> "$summary"
    else
        printf '%s\tFAIL\t%s\n' "$name" "$rc" >> "$summary"
        failed=1
        printf -- '--- %s failed (exit %s), log tail ---\n' "$name" "$rc" >&2
        tail -n 25 "$out/$name-case.log" >&2
    fi
    return "$rc"
}

# Refusal tests require writable disks to detect writes. Give each its own
# copy so an installer regression cannot spoil another test's input.
run_guards() {
    local disk=$1 guard name copy rc
    for guard in partitioned mounted; do
        name=uefi-reject-$guard
        copy=$work/$name.img
        if cp --reflink=auto --sparse=always "$disk" "$copy" > "$out/$name-case.log" 2>&1; then
            run_case "$name" --install-to "$copy" --reject "$guard" "$iso" || :
        else
            rc=$?
            printf '%s\tFAIL\t%s\n' "$name" "$rc" >> "$summary"
            failed=1
        fi
        rm -f "$copy"
    done
}

run_ahci_posix() {
    local disk=$1 ahci_ready=$2
    if (( ahci_ready )); then
        run_case uefi-installed-ahci-posix --installed --ahci "$disk" || :
    else
        printf '%s\tSKIP (AHCI boot failed)\t-\n' uefi-installed-ahci-posix >> "$summary"
    fi
}

if [ "$mode" = all ] || [ "$mode" = primary ] || [ "$mode" = prepare ]; then
    # A broken guard must not modify the disk used for the real installation.
    truncate -s 4G "$work/unconfirmed.img" "$disk"
    run_case uefi-reject-confirmation --install-to "$work/unconfirmed.img" --reject confirmation "$iso" || :
    rm -f "$work/unconfirmed.img"

    if run_case uefi-install --install-to "$disk" "$iso"; then
        if [ "$mode" = prepare ]; then
            # Export only the image from the successful real installation,
            # before any installed probe or writable refusal case. Do not
            # suppress its export when the independent confirmation failed.
            mv -T -- "$disk" "$snapshot"
        else
            # Local full/primary suite preserves its original ordering.
            run_case uefi-installed-ide-boot --installed --storage-only "$disk" || :
            ahci_ready=0
            run_case uefi-installed-ahci --installed --ahci --storage-only "$disk" && ahci_ready=1
            run_guards "$disk"
            run_case uefi-installed --installed "$disk" || :
            run_ahci_posix "$disk" "$ahci_ready"
        fi
    elif [ "$mode" != prepare ]; then
        for name in uefi-installed-ide-boot uefi-installed-ahci uefi-installed uefi-installed-ahci-posix uefi-reject-partitioned uefi-reject-mounted; do
            printf '%s\tSKIP (installation failed)\t-\n' "$name" >> "$summary"
        done
    fi
fi

# Each CI lane receives its own verified copy of the exact successful
# primary install. Preserve the AHCI storage-before-POSIX prerequisite;
# IDE/POSIX and the two independently copied refusal disks are separate.
case "$mode" in
    ide)
        run_case uefi-installed-ide-boot --installed --storage-only "$snapshot" || :
        run_case uefi-installed --installed "$snapshot" || :
        ;;
    ahci)
        ahci_ready=0
        run_case uefi-installed-ahci --installed --ahci --storage-only "$snapshot" && ahci_ready=1
        run_ahci_posix "$snapshot" "$ahci_ready"
        ;;
    guards)
        run_guards "$snapshot"
        ;;
esac

if [ "$mode" = all ] || [ "$mode" = secondary ]; then
# Separate installation: primary slave with the CD still on secondary IDE.
# Boot from that disk first with the ISO attached, then via AHCI, then move
# it to slot zero. Each probe starts with the original installed snapshot.
second=$work/second.img
truncate -s 4G "$second"
if run_case uefi-install-second --disk-slot 1 --install-to "$second" "$iso"; then
    run_case uefi-second-with-cd --installed --storage-only --disk-slot 1 --keep-cd "$iso" "$second" || :
    run_case uefi-second-ahci --installed --storage-only --disk-slot 1 --ahci "$second" || :
    run_case uefi-moved-first --installed --storage-only "$second" || :
else
    for name in uefi-second-with-cd uefi-second-ahci uefi-moved-first; do
        printf '%s\tSKIP (installation failed)\t-\n' "$name" >> "$summary"
    done
fi
fi
cat "$summary"
exit "$failed"
