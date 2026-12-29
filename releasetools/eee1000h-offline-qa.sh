#!/bin/sh
# Read-only artifact and CPU-only QA. Hardware outcomes are operator input.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
usage()
{
    echo "usage: $0 artifact RAW_BIOS_IMAGE SHA256SUMS.raw | preflight [--amd64-tree TREE] | record ARTIFACT_WRITE BIOS_BOOT ROOT_LOGIN INSTALL SSD_BOOT MARKER USB_SOURCE | record-hid ROOT_LOGIN USB_KEYBOARD USB_MODIFIERS USB_MOUSE USB_REPLUG BUILTIN_KEYBOARD" >&2
    exit 2
}
test "$#" -gt 0 || usage
command=$1
shift
case "$command" in
    artifact)
        test "$#" -eq 2 || usage
        test "${1##*/}" = minix_x86_usb_bios.img || {
            echo 'Eee PC legacy BIOS image required' >&2; exit 2;
        }
        exec sh "$root/verify_minix_usb_artifact.sh" "$@";;
    preflight)
        exec sh "$root/test_offline_driver_diagnostics.sh" "$@";;
    record)
        test "$#" -eq 7 || usage
        for status in "$@"; do
            case "$status" in PASS|FAIL|NOT_RUN) ;; *) usage;; esac
        done
        first=$1
        previous=PASS
        position=0
        for status in "$@"; do
            position=$((position+1))
            if test "$status" = PASS; then
                if test "$position" -le 6 && test "$previous" != PASS; then
                    echo "Inconsistent operator record: missing prerequisite for stage $position" >&2; exit 2
                fi
                if test "$position" -eq 7 && test "$first" != PASS; then
                    echo 'USB source preservation requires verified artifact/write' >&2; exit 2
                fi
            fi
            previous=$status
        done
        printf '%s\n' 'Operator-recorded statuses only; this command does not test hardware.'
        failed=0
        incomplete=0
        for stage in artifact-and-write bios-boot root-login installation ssd-boot marker usb-source-preserved; do
            printf '%s: %s\n' "$stage" "$1"
            case "$1" in FAIL) failed=1;; NOT_RUN) incomplete=1;; esac
            shift
        done
        if test "$failed" -eq 1; then echo 'Operator recorded failure.'; exit 1; fi
        if test "$incomplete" -eq 1; then echo 'Operator record incomplete; no full QA acceptance.'; exit 3; fi
        echo 'All operator-recorded stages passed.';;
    record-hid)
        test "$#" -eq 6 || usage
        for status in "$@"; do
            case "$status" in PASS|FAIL|NOT_RUN) ;; *) usage;; esac
        done
        login=$1
        keyboard=$2
        modifiers=$3
        replug=$5
        shift
        for status in "$@"; do
            if test "$status" = PASS && test "$login" != PASS; then
                echo 'Inconsistent HID operator record: runtime root login not confirmed' >&2
                exit 2
            fi
        done
        if { test "$modifiers" = PASS || test "$replug" = PASS; } &&
            test "$keyboard" != PASS; then
            echo 'Inconsistent HID operator record: modifiers or replug require working USB keyboard' >&2
            exit 2
        fi
        printf '%s\n' 'Operator-recorded runtime HID statuses only; this command does not test hardware.'
        printf '%s: %s\n' root-login "$login"
        failed=0
        incomplete=0
        case "$login" in FAIL) failed=1;; NOT_RUN) incomplete=1;; esac
        for stage in usb-keyboard-typing usb-keyboard-modifiers usb-mouse usb-keyboard-replug built-in-keyboard; do
            printf '%s: %s\n' "$stage" "$1"
            case "$1" in FAIL) failed=1;; NOT_RUN) incomplete=1;; esac
            shift
        done
        if test "$failed" -eq 1; then echo 'Operator recorded runtime HID failure.'; exit 1; fi
        if test "$incomplete" -eq 1; then echo 'Runtime HID operator record incomplete; no full HID QA acceptance.'; exit 3; fi
        echo 'All operator-recorded runtime HID stages passed (not installation qualification).';;
    *) usage;;
esac
