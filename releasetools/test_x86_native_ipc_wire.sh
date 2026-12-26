#!/bin/sh
# The real installed common IPC constants are available to both x86
# data models. The complete native AMD64 message header must still fail
# at exactly the eight remaining real layout assertions.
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
_Static_assert(MINIX_IPC_MESSAGE_BYTES == 64, "message bytes");
_Static_assert(MINIX_IPC_HEADER_BYTES == 8, "header bytes");
_Static_assert(MINIX_IPC_PAYLOAD_BYTES == 56, "payload bytes");
_Static_assert(SEND == 1 && RECEIVE == 2 && SENDREC == 3 && NOTIFY == 4 &&
               SENDNB == 5 && MINIX_KERNINFO == 6 && SENDA == 16 &&
               IPCNO_HIGHEST == 16, "historical IPC calls");
_Static_assert(IPC_STATUS_CALL_TO(SENDREC) == 3, "call encoding");
_Static_assert(IPC_STATUS_CALL(IPC_STATUS_CALL_TO(NOTIFY)) == NOTIFY, "call decoding");
_Static_assert(IPC_STATUS_CALL(IPC_STATUS_FLAGS(IPC_FLG_MSG_FROM_KERNEL) |
               IPC_STATUS_CALL_TO(SENDREC)) == SENDREC, "independent flags");
_Static_assert(IPC_STATUS_FLAGS_TEST(IPC_STATUS_FLAGS(IPC_FLG_MSG_FROM_KERNEL),
                                    IPC_FLG_MSG_FROM_KERNEL) == 1, "flag decoding");
_Static_assert(sizeof(mess_u8) == 56 && sizeof(((mess_u8 *)0)->data) == 56, "raw byte payload");
_Static_assert(sizeof(mess_u16) == 56 && sizeof(((mess_u16 *)0)->data[0]) == 2, "raw halfword payload");
_Static_assert(sizeof(mess_u32) == 56 && sizeof(((mess_u32 *)0)->data[0]) == 4, "raw word payload");
_Static_assert(sizeof(mess_u64) == 56 && sizeof(((mess_u64 *)0)->data[0]) == 8, "raw doubleword payload");
mess_u8 wire8;
mess_u16 wire16;
mess_u32 wire32;
mess_u64 wire64;
C
printf '%s\n' '#include <minix/ipc.h>' 'message complete_message;' > "$work/full.c"
cat > "$work/legacy.c" <<'C'
#include <minix/ipc.h>
#if KERVEC_INTR != 32 || IPCVEC_INTR != 33 || KERVEC_UM != 34 || IPCVEC_UM != 35
#error historical i386 trap declarations changed
#endif
#define STR_(x) #x
#define STR(x) STR_(x)
_Static_assert(sizeof(STR(IPC_STATUS_REG)) == 3, "i386 register name");
_Static_assert(sizeof(message) == 64, "i386 message ABI");
message complete_legacy_message;
C
cat > "$work/expected-errors" <<'EOF_ERRORS'
_ASSERT_mess_2
_ASSERT_mess_3
_ASSERT_mess_9
_ASSERT_mess_lc_mib_sysctl
_ASSERT_mess_lc_vfs_mount
_ASSERT_mess_lc_vfs_path
_ASSERT_mess_vfs_fs_lookup
_ASSERT_message
EOF_ERRORS
sort "$work/expected-errors" > "$work/expected-sorted"
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$root/minix/include/minix/ipc_wire.h" "$inc/minix/ipc_wire.h"
    cmp "$root/minix/include/minix/ipc_payload.h" "$inc/minix/ipc_payload.h"
    cmp "$root/minix/include/minix/ipcconst.h" "$inc/minix/ipcconst.h"
    cmp "$root/minix/include/minix/ipc.h" "$inc/minix/ipc.h"
    compile()
    {
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
            -I"$inc" -isystem "$builtin" -ffreestanding -std=gnu99 -Wall -Wextra -Werror "$@"
    }
    compile -c "$work/wire.c" -o "$work/wire$bits.o"
    "${READELF:-readelf}" -h "$work/wire$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    if [ "$bits" = 32 ]; then
        compile -c "$work/legacy.c" -o "$work/legacy.o"
        "${READELF:-readelf}" -h "$work/legacy.o" > "$work/elf"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/elf"
        compile -E -dM "$work/legacy.c" > "$work/legacy-macros"
        grep -Fx '#define IPC_STATUS_REG bx' "$work/legacy-macros"
    else
        if [ "$native_archive" = yes ]; then set -- -ferror-limit=0; else set -- -fmax-errors=0; fi
        if compile "$@" -fsyntax-only "$work/full.c" > "$work/errors" 2>&1; then
            echo "Unexpected compilation of unqualified native AMD64 message header" >&2; exit 1
        fi
        # Reject any additional diagnostic, including a missing target
        # header, and never suppress a size assertion in the real source.
        test "$(grep -c 'error:' "$work/errors")" -eq 8 || { cat "$work/errors"; exit 1; }
        sed -n '/error:/s/.*\(_ASSERT_[A-Za-z0-9_]*\).*/\1/p' "$work/errors" > "$work/actual-errors"
        sort "$work/actual-errors" > "$work/actual-sorted"
        if ! cmp "$work/expected-sorted" "$work/actual-sorted"; then cat "$work/errors"; exit 1; fi
    fi
    echo "PASS: $label ELF$bits actual installed shared IPC wire declarations; no machine trap or target execution"
done
echo "PASS: $label complete real i386 IPC header and exact eight remaining AMD64 production layout assertion failures (no bypass)"
