#!/bin/sh
# Actual linked installer utilities: share the native stage validator,
# prove both success and refusal without executing a target application.
set -eu
[ "$#" -eq 1 ] || exit 2
input=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
root=$PWD
. releasetools/amd64_shell_stage_inventory.sh
programs=$(amd64_install_programs)
profile=$(cat "$input/profile")
case "$profile" in 'ELF64 IPC56') opposite=120;; 'ELF64 IPC120') opposite=56;; *) exit 2;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
stage="$root/releasetools/stage_amd64_shell_root.sh"
copy_inputs()
{
    mkdir "$1"
    cp "$input/profile" "$1/"
    for app in $programs; do cp "$input/$app.elf" "$1/"; done
}
no_stage()
{
    [ ! -e "$1/install-tools" ] && [ ! -L "$1/install-tools" ]
    [ ! -e "$1/.install-tools.lock" ]
    for item in "$1"/.install-tools.*; do [ ! -e "$item" ] || exit 1; done
}
amd64_check_stage_inventory "$input/install-tools" $programs
copy_inputs "$work/repeat"
sh "$stage" --installer "$work/repeat"
cmp "$input/install-tools/inventory.sha256" "$work/repeat/install-tools/inventory.sha256"
test ! -e "$work/repeat/install"
test "$(find "$work/repeat/install-tools" -type f | wc -l | tr -d '[:space:]')" = 15
if sh "$stage" --installer "$work/repeat" >/dev/null 2>&1; then exit 1; fi
amd64_check_stage_inventory "$work/repeat/install-tools" $programs
copy_inputs "$work/wrong"
if X86_IPC_PAYLOAD=$opposite sh "$stage" --installer "$work/wrong" >/dev/null 2>&1; then exit 1; fi
no_stage "$work/wrong"
for app in $programs; do
    dest="$work/missing-$app"
    copy_inputs "$dest"
    rm "$dest/$app.elf"
    if sh "$stage" --installer "$dest" >/dev/null 2>&1; then exit 1; fi
    no_stage "$dest"
done
copy_inputs "$work/link"
rm "$work/link/gptsetup.elf"
ln -s "$input/gptsetup.elf" "$work/link/gptsetup.elf"
if sh "$stage" --installer "$work/link" >/dev/null 2>&1; then exit 1; fi
no_stage "$work/link"
printf '\n' >> "$work/repeat/install-tools/mkfs_mfs.elf"
if amd64_check_stage_inventory "$work/repeat/install-tools" $programs >/dev/null 2>&1; then exit 1; fi
printf '%s\n' "PASS: $profile thirteen actual installer tools separately staged; profile, missing-member, symlink, overwrite and drift controls"
