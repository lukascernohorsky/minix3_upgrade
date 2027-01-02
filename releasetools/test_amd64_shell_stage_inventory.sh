#!/bin/sh
# Real staging and verification of compact ordinary login-root inputs.
# Usage accepts previously built matching AMD64 userland sets, not a guest.
set -eu
[ "$#" -eq 2 ] || exit 2
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
source56=$(CDPATH= cd -- "$1" && pwd)
source120=$(CDPATH= cd -- "$2" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
. "$here/amd64_shell_stage_inventory.sh"
export X86_STARTUP_UTILITIES=no X86_LOGIN_ROOT=yes
programs="init sh getty rcorder login sleep sysenv expr stty"
for payload in 56 120; do
    case "$payload" in 56) input=$source56;; 120) input=$source120;; esac
    for repeat in a b; do
        dir="$work/$payload-$repeat"
        mkdir "$dir"
        cp "$input/profile" "$dir/"
        for app in $programs; do cp "$input/$app.elf" "$dir/"; done
        X86_IPC_PAYLOAD=$payload sh "$here/stage_amd64_shell_root.sh" "$dir"
        amd64_check_stage_inventory "$dir/install" $programs
    done
    a="$work/$payload-a/install"; b="$work/$payload-b/install"
    cmp "$a/inventory.sha256" "$b/inventory.sha256"
    # Expected application list can be in either of the actual consumer orders.
    amd64_check_stage_inventory "$a" sh init getty rcorder login sleep sysenv expr stty
    amd64_check_stage_for_root "$a" yes no sh init getty
    if amd64_check_stage_for_root "$a" yes no sh cat; then exit 1; fi
    if amd64_check_stage_for_root "$a" no yes sh; then exit 1; fi
    # Test ordinary accidental changes, no target execution.
    printf '\n' >> "$a/sh.elf"
    if amd64_check_stage_inventory "$a" $programs >/dev/null 2>&1; then exit 1; fi
    cp "$b/sh.elf" "$a/sh.elf"
    amd64_check_stage_inventory "$a" $programs
    mv "$a/inventory.sha256" "$a/saved"
    if amd64_check_stage_inventory "$a" $programs >/dev/null 2>&1; then exit 1; fi
    mv "$a/saved" "$a/inventory.sha256"
    if amd64_check_stage_inventory "$a" $programs cat >/dev/null 2>&1; then exit 1; fi
    printf 'PASS: actual IPC%s staged ordinary login inventory deterministic; changed/missing file and list mismatch rejected\n' "$payload"
done
