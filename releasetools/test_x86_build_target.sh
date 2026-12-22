#!/bin/sh
# Native build.sh architecture check plus real C data-model evidence.
# No target toolchain or full release is built; no Python or multilib runtime.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

sh build.sh -m i386 -a i386 target-check > "$work/i386.log"
grep -q 'MINIX target: i386 / i386' "$work/i386.log"
sh build.sh -m i386 target-check > "$work/default.log"
grep -q 'MINIX target: i386 / i386' "$work/default.log"
sh build.sh -m amd64 -a x86_64 list-arch > "$work/architectures"
grep -Eq 'MACHINE=amd64[[:space:]]+MACHINE_ARCH=x86_64' "$work/architectures"

# The amd64 name is inherited from NetBSD, not proof of a completed port.
# An unqualified target must never start bootstrap or silently run i386.
reject64()
{
    if sh build.sh -m amd64 -a x86_64 -U \
        -O "$work/obj.amd64" -D "$work/destdir.amd64" \
        -T "$work/tools.amd64" -R "$work/release.amd64" \
        "$@" > "$work/amd64.log" 2>&1; then
        echo 'unqualified 64-bit target was accepted' >&2
        exit 1
    fi
    grep -q 'Native x86-64 MINIX port is not qualified' "$work/amd64.log"
    test ! -e "$work/obj.amd64"
    test ! -e "$work/destdir.amd64"
    test ! -e "$work/tools.amd64"
    test ! -e "$work/release.amd64"
    if grep -q 'Bootstrapping nbmake' "$work/amd64.log"; then
        echo 'gate ran too late' >&2
        exit 1
    fi
}
reject64 target-check
reject64 tools
reject64 release
if sh build.sh -m i386 -a x86_64 target-check > "$work/wrong.log" 2>&1; then
    echo 'mismatched machine and architecture accepted' >&2
    exit 1
fi
if sh build.sh -m i386 -a i386 target-check tools > "$work/multiple.log" 2>&1; then
    echo 'target-check accepted mixed operation' >&2
    exit 1
fi
grep -q 'target-check must be used alone' "$work/multiple.log"

# Pull actual payload structs from production IPC headers. C assertions
# compile under both data models, without replacing them with mock layouts.
# Future LP64 port changes must update this evidence deliberately.
{
    grep '^#define MINIX_IPC_.*_BYTES' minix/include/minix/ipcconst.h
    cat <<'C_TYPES'
typedef __UINT8_TYPE__ uint8_t;
typedef __UINT64_TYPE__ uint64_t;
typedef __INT64_TYPE__ int64_t;
typedef uint64_t u64_t;
typedef uint8_t u8_t;
C_TYPES
    awk '
        BEGIN {
            expected["mess_u64"]=56; expected["mess_1"]=80;
            expected["mess_3"]=64; expected["mess_4"]=80;
            expected["mess_7"]=72; expected["mess_9"]=80;
            expected["mess_10"]=72; expected["mess_vmmcp_reply"]=64;
        }
        /^typedef struct \{/ { capture=1; block=$0; next }
        capture {
            block=block "\n" $0;
            if ($0 ~ /^} mess_[[:alnum:]_]+;$/) {
                name=$2; sub(/;$/, "", name);
                if (name in expected) {
                    print block;
                    printf "_Static_assert(sizeof(%s) == (TEST_BITS == 32 ? 56 : %d), \"%s layout\");\n", name, expected[name], name;
                    count++;
                }
                capture=0;
            }
        }
        END { if (count != 8) exit 1 }
    ' minix/include/minix/ipc.h
    printf '_Static_assert(sizeof(void *) * 8 == TEST_BITS, "wrong target ABI");\n'
} > "$work/probe.c"
for bits in 32 64; do
    "${CC:-cc}" -m"$bits" -ffreestanding -DTEST_BITS="$bits" \
        -c "$work/probe.c" -o "$work/probe$bits.o"
    "${READELF:-readelf}" -h "$work/probe$bits.o" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "ELF$bits actual IPC payload data-model assertions passed"
done
echo 'Native build.sh architecture selection and IPC data model checks passed'
