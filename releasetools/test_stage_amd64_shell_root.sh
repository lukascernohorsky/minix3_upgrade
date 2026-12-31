#!/bin/sh
# Offline staging qualification with two real previously built userlands.
# Neither the programs nor the installation scripts are ever executed.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 IPC56_USERLAND IPC120_USERLAND" >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
source56=$(CDPATH= cd -- "$1" && pwd)
source120=$(CDPATH= cd -- "$2" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
stage="$root/releasetools/stage_amd64_shell_root.sh"
programs='init sh getty rcorder login sleep sysenv expr stty date cat mkdir rm mv chmod hostname sync ps printroot ramdisk mount umount readclock id uname fmt cut wc sysctl fsck fsck_mfs minix-service devmand'
unset X86_IPC_PAYLOAD
export X86_LOGIN_ROOT=yes X86_STARTUP_UTILITIES=yes
# Keep the caller's original and repeat destinations distinct.
copy_profile()
(
    source=$1; dest=$2
    mkdir "$dest"
    cp "$source/profile" "$dest/"
    for name in $programs; do cp "$source/$name.elf" "$dest/"; done
)
check_clean()
{
    [ ! -e "$1/install" ] && [ ! -L "$1/install" ] && [ ! -e "$1/.install.lock" ]
    for item in "$1"/.install.*; do [ ! -e "$item" ] || exit 1; done
}
expect_fail()
{
    dest=$1; shift
    if "$@" "$dest" > "$work/failure.log" 2>&1; then
        echo "unexpected staging success: $dest" >&2; exit 1
    fi
    check_clean "$dest"
}
for profile in 56 120; do
    case "$profile" in 56) input=$source56;; 120) input=$source120;; esac
    case "$profile" in 56) other=120;; 120) other=56;; esac
    dest=$work/ok-$profile
    copy_profile "$input" "$dest"
    X86_IPC_PAYLOAD=$profile sh "$stage" "$dest"
    cmp "$input/profile" "$dest/install/profile"
    for name in $programs; do
        test -s "$dest/install/$name.elf"
        cmp "$input/$name.elf" "$dest/$name.elf"
    done
    test "$(find "$dest/install" -type f | wc -l | tr -d ' ')" -eq 35
    ( . "$root/releasetools/amd64_shell_stage_inventory.sh"; amd64_check_stage_inventory "$dest/install" $programs )
    repeat=$work/repeat-$profile
    copy_profile "$input" "$repeat"
    X86_IPC_PAYLOAD=$profile sh "$stage" "$repeat"
    cmp "$dest/install/inventory.sha256" "$repeat/install/inventory.sha256"
    (
        . "$root/releasetools/amd64_shell_stage_inventory.sh"
        amd64_check_stage_for_root "$dest/install" yes yes sh init getty
        amd64_check_stage_for_root "$dest/install" yes yes $programs
        printf "\n" >> "$dest/install/devmand.elf"
        if amd64_check_stage_for_root "$dest/install" yes yes sh init getty; then exit 1; fi
        cp "$repeat/install/devmand.elf" "$dest/install/devmand.elf"
        amd64_check_stage_for_root "$dest/install" yes yes sh init getty
    )
    if sh "$stage" "$dest" > "$work/failure.log" 2>&1; then exit 1; fi
    test -s "$dest/install/sh.elf"
    test ! -e "$dest/.install.lock"
    wrong=$work/wrong-$profile
    copy_profile "$input" "$wrong"
    expect_fail "$wrong" env X86_IPC_PAYLOAD=$other sh "$stage"
    printf 'PASS: actual IPC%s 33 executable inputs atomically staged; opposite requested profile rejected\n' "$profile"
done
# Fail a real objcopy invocation only after one ordinary file was stripped.
# The private test output must disappear, while source files remain identical.
real_objcopy=$(command -v "${OBJCOPY:-objcopy}")
export real_objcopy
cat > "$work/fail-objcopy" <<'WRAPPER'
#!/bin/sh
set -eu
if [ -e "$fixture_counter" ]; then exit 73; fi
"$real_objcopy" "$@"
: > "$fixture_counter"
WRAPPER
chmod 0700 "$work/fail-objcopy"
export fixture_counter=$work/objcopy-called
copy_profile "$source56" "$work/tool-failure"
if env OBJCOPY="$work/fail-objcopy" sh "$stage" "$work/tool-failure" > "$work/failure.log" 2>&1; then
    exit 1
else
    test "$?" -eq 73
fi
check_clean "$work/tool-failure"
test -f "$fixture_counter"
for name in $programs; do cmp "$source56/$name.elf" "$work/tool-failure/$name.elf"; done
# Reject a malformed ordinary file and a symlink, neither of which is run.
copy_profile "$source56" "$work/malformed"
printf 'not an executable\n' > "$work/malformed/sh.elf"
expect_fail "$work/malformed" sh "$stage"
# The new utilities are mandatory members of the expanded stage.
for app in cut wc ramdisk mount umount readclock fsck fsck_mfs minix-service devmand; do
    dest=$work/missing-$app
    copy_profile "$source56" "$dest"
    rm "$dest/$app.elf"
    expect_fail "$dest" sh "$stage"
done
copy_profile "$source56" "$work/symlink"
rm "$work/symlink/sh.elf"
ln -s "$source56/sh.elf" "$work/symlink/sh.elf"
expect_fail "$work/symlink" sh "$stage"
copy_profile "$source56" "$work/duplicate-profile"
printf 'ELF64 IPC56\nELF64 IPC120\n' > "$work/duplicate-profile/profile"
expect_fail "$work/duplicate-profile" sh "$stage"
# Static ELF32 and ordinary dynamic host ELF64 are deliberately not MINIX
# AMD64 install artifacts; compile them as inert local files, never run them.
printf "void _start(void) {}\n" > "$work/wrong.c"
"${CC:-cc}" -m32 -fno-pie -ffreestanding -c "$work/wrong.c" -o "$work/wrong.o"
"${LD:-ld}" -m elf_i386 -e _start "$work/wrong.o" -o "$work/wrong32"
copy_profile "$source56" "$work/wrong-class"
cp "$work/wrong32" "$work/wrong-class/sh.elf"
expect_fail "$work/wrong-class" sh "$stage"
printf "int main(void) {return 0;}\n" > "$work/host.c"
"${CC:-cc}" -m64 -no-pie "$work/host.c" -o "$work/host64"
copy_profile "$source56" "$work/wrong-host"
cp "$work/host64" "$work/wrong-host/sh.elf"
expect_fail "$work/wrong-host" sh "$stage"
# A normal second publisher must not enter or remove the first one's lock.
copy_profile "$source56" "$work/locked"
mkdir "$work/locked/.install.lock"
if sh "$stage" "$work/locked" > "$work/failure.log" 2>&1; then exit 1; fi
test -d "$work/locked/.install.lock"
test ! -e "$work/locked/install"
printf '%s\n' 'PASS: tool failure, malformed input, symlink, duplicate profile, foreign ELF and publisher lock rejected without partial installation'
