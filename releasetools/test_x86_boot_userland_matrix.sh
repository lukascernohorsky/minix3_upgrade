#!/bin/sh
# Build the real init/getty with fresh installed headers and the NetBSD
# host parser tools. This is a static host link gate, not a guest boot.
set -eu
[ "$#" -eq 4 ] || {
    echo "usage: $0 NBMAKE NBYACC NBLEX NEW_EXPORT_DIRECTORY" >&2
    exit 2
}
resolve()
{
    tool=$(command -v "$1") || return 2
    case "$tool" in /*) ;; *) tool="$PWD/$tool";; esac
    test -x "$tool" || return 2
    printf '%s\n' "$tool"
}
nbmake=$(resolve "$1")
nbyacc=$(resolve "$2")
nblex=$(resolve "$3")
# Refuse an existing output tree: no successful result can come from old files.
mkdir "$4"
out=$(cd "$4" && pwd -P)
root=$(cd "$(dirname "$0")/.." && pwd -P)
export LC_ALL=C
for payload in 56 120; do
    X86_IPC_PAYLOAD=$payload X86_HEADERS_EXPORT_DIR="$out/sdk-$payload" \
        sh "$root/releasetools/test_x86_native_install_headers.sh" "$nbmake" --host-check
done
for model in i386-56 amd64-56 amd64-120; do
    payload=${model##*-}
    case "$model" in i386-*) bits=32; machine='Intel 80386';; *) bits=64; machine='Advanced Micro Devices X86-64';; esac
    result="$out/$model"
    X86_IPC_PAYLOAD=$payload X86_INIT_GETTY=yes X86_INIT_EXPORT_DIR="$result" \
        sh "$root/releasetools/test_x86_init_link_prefix.sh" "$nbmake" "$out/sdk-$payload" "$bits" "$nbyacc" "$nblex"
    for program in init getty; do
        elf="$result/$program.elf"
        test -s "$elf"
        "${READELF:-readelf}" -h "$elf" > "$result/$program.header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$result/$program.header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$result/$program.header"
        grep -F "$machine" "$result/$program.header" >/dev/null
        "${NM:-nm}" -u -P "$elf" > "$result/$program.imports"
        test ! -s "$result/$program.imports"
        "${READELF:-readelf}" -lW "$elf" > "$result/$program.segments"
        # Require separate executable and writable load segments, with a
        # non-executable stack, and reject dynamic/interpreted output.
        awk '
            $1 == "INTERP" || $1 == "DYNAMIC" { bad=1 }
            $1 == "LOAD" || $1 == "GNU_STACK" {
                flags=""
                for (i=7; i<NF; i++) flags=flags $i
                if ($1 == "GNU_STACK") {
                    stacks++
                    if (flags ~ /E/ || flags !~ /W/) bad=1
                } else {
                    if (flags ~ /W/ && flags ~ /E/) bad=1
                    if (flags ~ /E/) execs++
                    if (flags ~ /W/) writes++
                }
            }
            END { exit bad || stacks!=1 || !execs || !writes }
        ' "$result/$program.segments"
        printf 'PASS: %s %s static executable, no imports, separate RX/RW and non-executable stack\n' "$model" "$program"
    done
done
# Both AMD64 profiles must actually produce a different binary rather than
# a stale artifact or an accidentally ignored IPC setting.
for program in init getty; do
    if cmp -s "$out/amd64-56/$program.elf" "$out/amd64-120/$program.elf"; then
        echo "IPC profile ignored for $program" >&2
        exit 1
    fi
done
printf 'PASS: six real static boot-userland links; guest execution not tested\n'
