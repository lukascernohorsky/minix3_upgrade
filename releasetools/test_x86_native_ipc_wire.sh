#!/bin/sh
# Actual installed IPC ABI: 64-byte legacy i386 and 128-byte native
# LP64 x86 messages. No mixed-bitness transport or target execution.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
cat > "$work/wire.c" <<'C'
#include <minix/ipc_payload.h>
#if defined(KERVEC_INTR) || defined(IPCVEC_INTR) || defined(IPC_STATUS_REG)
#error The common IPC declaration must not invent a machine trap ABI
#endif
_Static_assert(MINIX_IPC_MESSAGE_BYTES == EXPECTED, "message bytes");
_Static_assert(MINIX_IPC_HEADER_BYTES == 8, "header bytes");
_Static_assert(MINIX_IPC_PAYLOAD_BYTES == EXPECTED - 8, "payload bytes");
_Static_assert(SEND == 1 && RECEIVE == 2 && SENDREC == 3 && NOTIFY == 4 &&
               SENDNB == 5 && MINIX_KERNINFO == 6 && SENDA == 16 &&
               IPCNO_HIGHEST == 16, "historical IPC calls");
_Static_assert(IPC_STATUS_CALL_TO(SENDREC) == 3, "call encoding");
_Static_assert(IPC_STATUS_CALL(IPC_STATUS_CALL_TO(NOTIFY)) == NOTIFY, "call decoding");
_Static_assert(IPC_STATUS_CALL(IPC_STATUS_FLAGS(IPC_FLG_MSG_FROM_KERNEL) |
               IPC_STATUS_CALL_TO(SENDREC)) == SENDREC, "independent flags");
_Static_assert(IPC_STATUS_FLAGS_TEST(IPC_STATUS_FLAGS(IPC_FLG_MSG_FROM_KERNEL),
                                    IPC_FLG_MSG_FROM_KERNEL) == 1, "flag decoding");
_Static_assert(sizeof(mess_u8) == EXPECTED-8 && sizeof(((mess_u8 *)0)->data) == EXPECTED-8, "raw byte payload");
_Static_assert(sizeof(mess_u16) == EXPECTED-8 && sizeof(((mess_u16 *)0)->data[0]) == 2, "raw halfword payload");
_Static_assert(sizeof(mess_u32) == EXPECTED-8 && sizeof(((mess_u32 *)0)->data[0]) == 4, "raw word payload");
_Static_assert(sizeof(mess_u64) == EXPECTED-8 && sizeof(((mess_u64 *)0)->data[0]) == 8, "raw doubleword payload");
mess_u8 wire8;
mess_u16 wire16;
mess_u32 wire32;
mess_u64 wire64;
C
cat > "$work/full.c" <<'C'
#include <minix/ipc.h>
_Static_assert(sizeof(message) == EXPECTED, "complete message ABI");
_Static_assert(__alignof__(message) == 16, "message alignment");
_Static_assert(__builtin_offsetof(message, m_source) == 0, "source offset");
_Static_assert(__builtin_offsetof(message, m_type) == 4, "type offset");
_Static_assert(__builtin_offsetof(message, m_u8) == 8, "raw data offset");
_Static_assert(sizeof(asynmsg_t) == EXPECTED + 16, "asynchronous entry");
_Static_assert(__builtin_offsetof(asynmsg_t, msg) == 16, "async message offset");
#if EXPECTED == 64
#if KERVEC_INTR != 32 || IPCVEC_INTR != 33 || KERVEC_UM != 34 || IPCVEC_UM != 35
#error historical i386 trap declarations changed
#endif
#else
#if defined(KERVEC_INTR) || defined(IPCVEC_INTR) || defined(IPC_STATUS_REG)
#error AMD64 trap ABI must still be implemented separately
#endif
#endif
message complete_message;
asynmsg_t complete_async;
int main(void)
{
    message src, dst;
    asynmsg_t q[2];
    unsigned i;
    src.m_source = 13;
    src.m_type = 71;
    for (i = 0; i < sizeof(src.m_u8.data); ++i)
        src.m_u8.data[i] = (unsigned char)(i ^ 0x5a);
    dst = src;
    if (dst.m_source != 13 || dst.m_type != 71) return 1;
    q[0].msg = dst;
    q[1].msg = src;
    for (i = 0; i < sizeof(src.m_u8.data); ++i)
        if (q[0].msg.m_u8.data[i] != (unsigned char)(i ^ 0x5a) ||
            q[1].msg.m_u8.data[i] != (unsigned char)(i ^ 0x5a)) return 2;
    return 0;
}
C
cat > "$work/oversize.c" <<'C'
#include <minix/ipc_wire.h>
typedef struct { unsigned char bytes[MINIX_IPC_PAYLOAD_BYTES+1]; } oversized_payload;
_ASSERT_MSG_SIZE(oversized_payload);
C
cat > "$work/short.c" <<'C'
#include <minix/ipc_wire.h>
typedef struct { unsigned char bytes[55]; } short_payload;
_ASSERT_MSG_SIZE(short_payload);
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    case "$bits" in 32) expected=64;; 64) expected=128;; esac
    cmp "$root/minix/include/minix/ipc_wire.h" "$inc/minix/ipc_wire.h"
    cmp "$root/minix/include/minix/ipc_payload.h" "$inc/minix/ipc_payload.h"
    cmp "$root/minix/include/minix/ipcconst.h" "$inc/minix/ipcconst.h"
    cmp "$root/minix/include/minix/ipc.h" "$inc/minix/ipc.h"
    compile()
    {
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DEXPECTED="$expected" -nostdinc \
            -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 -Wall -Wextra -Werror "$@"
    }
    compile -c "$work/wire.c" -o "$work/wire$bits.o"
    compile -c "$work/full.c" -o "$work/full$bits.o"
    "${READELF:-readelf}" -h "$work/full$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    "${READELF:-readelf}" -sW "$work/full$bits.o" > "$work/symbols"
    awk -v sz="$expected" '$4=="OBJECT"&&$NF=="complete_message"&&$3==sz{m++}
        $4=="OBJECT"&&$NF=="complete_async"&&$3==sz+16{a++}
        END{exit m!=1||a!=1}' "$work/symbols"
    if compile -fsyntax-only "$work/oversize.c" > "$work/error" 2>&1; then
        echo "Oversized payload assertion did not fail" >&2; exit 1
    fi
    grep -Fq '_ASSERT_oversized_payload' "$work/error"
    if [ "$bits" = 32 ]; then
        if compile -fsyntax-only "$work/short.c" > "$work/error" 2>&1; then
            echo "Legacy exact payload assertion did not fail" >&2; exit 1
        fi
        grep -Fq '_ASSERT_short_payload' "$work/error"
        compile -E -dM "$work/full.c" > "$work/legacy-macros"
        grep -Fx '#define IPC_STATUS_REG bx' "$work/legacy-macros"
    else
        compile -fsyntax-only "$work/short.c"
        # The real legacy assembly copies exactly the old 64 bytes.
        # Reject selecting either implementation under the wide ABI.
        for arch in i386 earm; do
            case "$arch" in i386) name=i386;; earm) name=ARM;; esac
            if x86_archive_compile -D__ASSEMBLY__ -D__NetBSD__ -D_MINIX \
                -nostdinc -I"$inc" -isystem "$builtin" -E -x assembler-with-cpp \
                "$root/minix/kernel/arch/$arch/klib.S" > "$work/legacy-$arch.log" 2>&1; then
                echo "Wide ABI accepted legacy $arch copy implementation" >&2; exit 1
            fi
            grep -Fq "The existing $name message copy routines implement the legacy 64-byte IPC ABI only" "$work/legacy-$arch.log"
        done
        echo "PASS: $label rejects both actual legacy assembly message-copy implementations under wide IPC ABI"
    fi
    echo "PASS: $label ELF$bits complete actual installed IPC header, $expected-byte message and checked typed capacity; no target execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/full64.o" -o "$work/full-host"
    "$work/full-host"
    echo "PASS: host-ABI ELF64 actual 128-byte message and asynchronous-entry byte preservation"
fi
