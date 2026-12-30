#!/bin/sh
# Validate the actual stage inventory over ordinary inert byte fixtures.
# This is a manifest test, not ELF validation or guest boot qualification.
set -eu
cd "$(dirname "$0")/.."
. releasetools/amd64_shell_stage_inventory.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for payload in 56 120; do
    for profile in compact login full; do
        case "$profile" in compact) login=no; startup=no; count=3;;
            login) login=yes; startup=no; count=9;;
            full) login=yes; startup=yes; count=33;; esac
        programs=$(amd64_stage_programs "$login" "$startup")
        test "$(printf '%s\n' $programs | wc -l | tr -d ' ')" -eq "$count"
        dest="$work/$payload-$profile"
        mkdir "$dest"
        printf 'ELF64 IPC%s\n' "$payload" > "$dest/profile"
        for app in $programs; do printf 'ordinary byte fixture %s %s\n' "$payload" "$app" > "$dest/$app.elf"; done
        amd64_stage_inventory "$dest" $programs > "$dest/inventory.sha256"
        amd64_check_stage_for_root "$dest" "$login" "$startup" sh init getty
        amd64_check_stage_for_root "$dest" "$login" "$startup" $programs
        if amd64_check_stage_for_root "$dest" "no" "yes" sh; then exit 1; fi
        if amd64_check_stage_for_root "$dest" "$login" "$startup" missing; then exit 1; fi
        if [ "$profile" = full ]; then
            # The compact consumer must still validate an unselected file.
            printf 'normal changed content\n' >> "$dest/devmand.elf"
            if amd64_check_stage_for_root "$dest" yes yes sh init getty >/dev/null 2>&1; then exit 1; fi
            printf 'ordinary byte fixture %s devmand\n' "$payload" > "$dest/devmand.elf"
            amd64_check_stage_for_root "$dest" yes yes sh init getty
            mv "$dest/devmand.elf" "$dest/devmand.saved"
            if amd64_check_stage_for_root "$dest" yes yes sh init getty >/dev/null 2>&1; then exit 1; fi
            mv "$dest/devmand.saved" "$dest/devmand.elf"
            if amd64_check_stage_for_root "$dest" no no sh init getty >/dev/null 2>&1; then exit 1; fi
            amd64_check_stage_for_root "$dest" yes yes sh init getty
        fi
    done
done
printf 'PASS: actual AMD64 stage inventory, compact/login/full profiles and full-stage subset verification (ordinary byte fixtures)\n'
