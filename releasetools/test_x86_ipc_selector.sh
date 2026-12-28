#!/bin/sh
# Actual shell build selection, isolated roots and installed target SDKs.
# No target execution, native kernel transport or release is implied.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE COMPACT_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1"); case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
compact=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
for spec in i386:56 amd64:56 amd64:120; do
    machine=${spec%:*}; value=${spec#*:}
    TMPDIR="$work/absent" sh build.sh -m "$machine" -V MINIX_IPC_PAYLOAD="$value" ipc-profile > "$work/profile"
    grep -Fx "Payload bytes: $value" "$work/profile"
    grep -Fx "Message bytes: $((value+8))" "$work/profile"
done
for spec in i386:120 amd64:54 amd64:128 amd64:; do
    machine=${spec%:*}; value=${spec#*:}
    if TMPDIR="$work/absent" sh build.sh -m "$machine" -V MINIX_IPC_PAYLOAD="$value" ipc-profile > "$work/error" 2>&1; then
        echo "Invalid build profile $spec was accepted" >&2; exit 1
    fi
    grep -Fq 'MINIX_IPC_PAYLOAD must be' "$work/error"
done
test ! -e "$work/absent"
if TMPDIR="$work/absent" sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=120 target-check > "$work/error" 2>&1; then exit 1; fi
grep -Fq 'Native x86-64 MINIX port is not qualified' "$work/error"
# Check/claim are independently tested in temporary roots, without a real build.
check="$root/releasetools/minix-ipc-output-roots.sh"
for value in 56 120; do
    o="$work/obj$value"; d="$work/dest$value"; r="$work/release$value"
    TMPDIR="$work/absent" sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD="$value" -O "$o" -D "$d" -R "$r" ipc-profile
    test ! -e "$o" && test ! -e "$d" && test ! -e "$r"
    sh "$check" claim "$value" "$o" "$d" "$r"
    sh "$check" check "$value" "$o" "$d" "$r"
    other=56; [ "$value" = 120 ] || other=120
    if sh "$check" claim "$other" "$o" "$d" "$r" > "$work/error" 2>&1; then exit 1; fi
    grep -Fq 'existing IPC ABI differs' "$work/error"
    printf 'MINIX_IPC_ABI_V1 amd64 x86_64 %s\n' "$value" | cmp - "$o/.minix-ipc-abi"
done
if sh "$check" check 56 "$work/obj56" "$work/obj56/sub" "$work/release56" > "$work/error" 2>&1; then exit 1; fi
grep -Fq 'output roots overlap' "$work/error"
mkdir "$work/old"; touch "$work/old/stale"
if sh "$check" claim 56 "$work/old" "$work/newdest" "$work/newrelease" > "$work/error" 2>&1; then exit 1; fi
grep -Fq 'unmarked nonempty output root' "$work/error"
test ! -e "$work/newdest" && test ! -e "$work/newrelease" && test -f "$work/old/stale"
echo 'PASS: build.sh IPC profile validation, separate output roots and existing-ABI rejection; native build gate retained'

# Actual include install must not overwrite an existing incompatible identity.
mkdir -p "$work/reject-sdk/usr/include/minix"
cp "$compact/ELF64/minix/ipc_abi_config.h" "$work/reject-sdk/usr/include/minix/"
if MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/minix/include/minix" \
    MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" MAKECONF=/dev/null USETOOLS=no \
    DESTDIR="$work/reject-sdk" MINIX_IPC_PAYLOAD=120 MINIX_EXPECTED_IPC_PAYLOAD=120 includes > "$work/error" 2>&1; then exit 1; fi
grep -Fq "Existing installed IPC ABI differs" "$work/error"
cmp "$compact/ELF64/minix/ipc_abi_config.h" "$work/reject-sdk/usr/include/minix/ipc_abi_config.h"
echo "PASS: actual NBMake rejects installing a different IPC SDK over compact headers"

# Existing archive suite stages compact SDK; stage wide SDK once with the
# very same compiler and NBMake, not a second compiler/toolchain build.
if [ "$native_archive" = yes ]; then set --; else set -- --host-check; fi
if ! X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR="$work/wide" sh releasetools/test_x86_native_install_headers.sh "$nbmake" "$@" > "$work/wide-stage.log" 2>&1; then
    cat "$work/wide-stage.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_ipc_wire.sh "$work/wide" > "$work/wide-wire.log" 2>&1; then
    cat "$work/wide-wire.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_ipc_consumers.sh "$work/wide" > "$work/wide-consumers.log" 2>&1; then
    cat "$work/wide-consumers.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_ipc_wide_mount.sh "$work/wide" > "$work/wide-mount.log" 2>&1; then
    cat "$work/wide-mount.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_ipc_wide_path.sh "$work/wide" > "$work/wide-path.log" 2>&1; then
    cat "$work/wide-path.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_service_components.sh "$work/wide" > "$work/wide-service.log" 2>&1; then
    cat "$work/wide-service.log"; exit 1
fi
if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_libsys_components.sh "$nbmake" "$work/wide" > "$work/wide-libsys.log" 2>&1; then
    cat "$work/wide-libsys.log"; exit 1
fi
# The TTY helper regression runs under the host ABI only; the matching
# production target-compiler qualification is a separate future gate.
if [ "$native_archive" = no ]; then
    if ! X86_IPC_PAYLOAD=120 sh releasetools/test_x86_tty_production.sh "$nbmake" "$work/wide" > "$work/wide-tty.log" 2>&1; then
        cat "$work/wide-tty.log"; exit 1
    fi
    sed 's/^/IPC120: /' "$work/wide-tty.log"
fi
# Preserve independent evidence without duplicating compact-lane markers.
for log in wide-stage wide-wire wide-consumers wide-mount wide-path wide-service wide-libsys; do
    sed 's/^/IPC120: /' "$work/$log.log"
done
cat > "$work/profile.c" <<'C'
#include <minix/ipc.h>
_Static_assert(sizeof(message) == EXPECTED + 8, "selected message");
_Static_assert(sizeof(asynmsg_t) == EXPECTED + 24, "selected queue stride");
_Static_assert(sizeof(mess_u8) == EXPECTED, "selected raw payload");
#if EXPECTED == 120
_Static_assert(sizeof(mess_2)==72 && sizeof(mess_3)==64 && sizeof(mess_9)==80,
    "full generic fields");
_Static_assert(sizeof(mess_vfs_fs_lookup)==72 && sizeof(mess_lc_mib_sysctl)==80,
    "full lookup/sysctl native fields");
_Static_assert(sizeof(mess_lc_vfs_path)==64 && sizeof(mess_lc_vfs_mount)==96,
    "full path/mount fields");
#else
_Static_assert(sizeof(mess_2)==56 && sizeof(mess_3)==56 && sizeof(mess_9)==56 &&
    sizeof(mess_vfs_fs_lookup)==56 && sizeof(mess_lc_mib_sysctl)==56 &&
    sizeof(mess_lc_vfs_path)==56 && sizeof(mess_lc_vfs_mount)==56, "compact fields");
#endif
message sample;
C
bits=64
for value in 56 120; do
    X86_IPC_PAYLOAD=$value
    x86_archive_model
    inc="$compact/ELF64"; [ "$value" = 56 ] || inc="$work/wide/ELF64"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DEXPECTED="$value" \
        -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -std=gnu99 -Wall -Wextra -Werror \
        -c "$work/profile.c" -o "$work/profile$value.o"
    other=56; [ "$value" = 120 ] || other=120
    otherinc="$compact/ELF64"; [ "$other" = 56 ] || otherinc="$work/wide/ELF64"
    if x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DEXPECTED="$value" \
        -nostdinc -I"$otherinc" -isystem "$builtin" -ffreestanding -std=gnu99 \
        -fsyntax-only "$work/profile.c" > "$work/error" 2>&1; then exit 1; fi
    grep -Fq 'Configured IPC payload differs from installed SDK' "$work/error"
done
for arch in i386 earm; do
    if x86_archive_compile -D__ASSEMBLY__ -D__NetBSD__ -D_MINIX -nostdinc \
        -I"$work/wide/ELF64" -isystem "$builtin" -E -x assembler-with-cpp \
        "$root/minix/kernel/arch/$arch/klib.S" > "$work/error" 2>&1; then exit 1; fi
    grep -Fq "message copy routines implement the legacy 64-byte IPC ABI only" "$work/error"
done
echo "PASS: $label rejects both actual legacy assembly message-copy implementations under wide IPC ABI"

cmp "$compact/ELF32/minix/ipc_abi_config.h" "$work/wide/ELF32/minix/ipc_abi_config.h"
cmp "$compact/ELF32/minix/ipc.h" "$work/wide/ELF32/minix/ipc.h"
echo "PASS: $label actual independent 56/120 AMD64 SDKs, wrong SDK rejection and unchanged i386 profile"
