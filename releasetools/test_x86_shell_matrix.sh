#!/bin/sh
# Host-model userland regression. No guest executable is run here.
set -eu
[ "$#" -eq 6 ] || {
    echo "usage: $0 NBMAKE SDK56 SDK120 MFS56 MFS120 NEW_DIRECTORY" >&2
    exit 2
}
case "${X86_LOGIN_ROOT:-no}" in
    no) ;;
    yes) test -f "${X86_LOGIN_HASH_FILE:-}" || exit 2; umask 077;;
    *) exit 2;;
esac
startup=${X86_STARTUP_UTILITIES:-no}
case "$startup" in
    no) ;;
    yes) test "${X86_LOGIN_ROOT:-no}" = yes || exit 2;;
    *) exit 2;;
esac
mkdir "$6"
out=$(cd "$6" && pwd -P)
here=$(cd "$(dirname "$0")" && pwd -P)
unset X86_QUALIFICATION_USERLAND X86_IPC_PAYLOAD MINIX_IPC_PAYLOAD MINIX_EXPECTED_IPC_PAYLOAD
X86_INIT_HOST_TOOLS_EXPORT_DIR="$out/tools" \
    sh "$here/test_x86_native_terminal_generators.sh" "$1" "$2"
for lane in i386 amd64-56 amd64-120; do
    bits=64; payload=56; sdk=$2; mfs=$4; lane_startup=$startup
    case "$lane" in
        i386) bits=32; lane_startup=no;;
        amd64-120) payload=120; sdk=$3; mfs=$5;;
    esac
    dir="$out/$lane"
    X86_STARTUP_UTILITIES=$lane_startup X86_IPC_PAYLOAD=$payload X86_INIT_GETTY=yes X86_INIT_SHELL=yes \
        X86_INIT_EXPORT_DIR="$dir" sh "$here/test_x86_init_link_prefix.sh" \
        "$1" "$sdk" "$bits" "$out/tools/nbyacc" "$out/tools/nblex"
    if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then
        sh "$here/test_x86_login_providers.sh" "$dir"
    fi
    grep -Fx "ELF$bits IPC$payload" "$dir/profile"
    for list in "$dir/"*.list "$dir/term-manifest"; do
        awk -v name="${list##*/}" -v arch="ELF$bits" '
            $0=="[" name "]" || $0=="[" arch "/" name "]" {
                if (getline<=0) exit 1
                for(i=1;i<=NF;i++) print $i
                n++
            }
            END {if(n!=1)exit 1}' "$here/x86-shell-objects.manifest" > "$out/expected"
        cmp "$out/expected" "$list"
    done
    rm "$out/expected"
    if [ "$bits" = 64 ]; then
        sh "$here/test_amd64_shell_trace.sh" "$dir"
        X86_STARTUP_UTILITIES=$lane_startup X86_IPC_PAYLOAD=$payload sh "$here/stage_amd64_shell_root.sh" "$dir"
        X86_STARTUP_UTILITIES=$lane_startup X86_IPC_PAYLOAD=$payload sh "$here/test_amd64_userland_loader.sh" "$sdk" "$dir/install"
        if [ "${X86_LOGIN_ROOT:-no}" = yes ]; then
            sh "$here/test_amd64_login_trace.sh" "$dir"
            X86_STARTUP_UTILITIES=$lane_startup X86_IPC_PAYLOAD=$payload sh "$here/build_amd64_qualification_ramdisk.sh" "$1" "$mfs" "$dir" "$dir/install" "$X86_LOGIN_HASH_FILE"
        else
            X86_STARTUP_UTILITIES=$lane_startup X86_IPC_PAYLOAD=$payload sh "$here/build_amd64_qualification_ramdisk.sh" "$1" "$mfs" "$dir" "$dir/install"
        fi
    fi
done
mkdir "$out/small"
X86_STARTUP_UTILITIES=no sh "$here/build_amd64_qualification_ramdisk.sh" "$1" "$4" "$out/small"
(cd "$out" && cksum */*.elf */install/*.elf */imgrd.mfs > manifest.cksum)
