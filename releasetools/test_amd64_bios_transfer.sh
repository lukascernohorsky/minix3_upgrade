#!/bin/sh
# Verify the actual low Multiboot envelope and shared native 64-bit handoff
# under QEMU/SeaBIOS. This is a direct Multiboot transport test, NOT an
# installation-media boot or a released BIOS installation.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE SDK" >&2; exit 2; }
nbmake=$(realpath "$1")
sdk=$(cd "$2/ELF64" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
pid=
probe_pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    if [ -n "$probe_pid" ]; then kill "$probe_pid" 2>/dev/null || :; wait "$probe_pid" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
arch=$root/minix/kernel/arch/x86_64
loader=$arch/bootloader
cc=${CC:-cc}; ld=${LD:-ld}; objcopy=${OBJCOPY:-objcopy}
builtin=$("$cc" -print-file-name=include)
cppflags="-D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ -nostdinc -I$sdk -isystem $builtin -I$root/minix -I$arch/include -I$arch -I$loader -I$root/sys"
cflags="-m64 -std=gnu99 -ffreestanding -fno-pie -fno-ident -fno-builtin -fno-stack-protector -U_FORTIFY_SOURCE -mno-red-zone -mgeneral-regs-only -fno-asynchronous-unwind-tables -O2 -Werror"
real=no; auth=no; boot_seconds=40
if [ -n "${AMD64_BIOS_TRANSFER_KERNEL:-}" ]; then
    real=yes; boot_seconds=300
    cppflags="$cppflags -DMINIX_AMD64_BIOS_SEPARATE_SERIAL"
fi
if [ -n "${AMD64_BIOS_TRANSFER_PASSWORD_FILE:-}" ]; then
    test "$real" = yes
    test -f "$AMD64_BIOS_TRANSFER_PASSWORD_FILE"
    auth=yes
fi
archive=no
case "${AMD64_BIOS_ARCHIVE_CHECK:-no}" in
    no) ;;
    yes|installer) test "$auth" = yes || exit 2; archive=${AMD64_BIOS_ARCHIVE_CHECK};;
    *) exit 2;;
esac
sata_scratch=${AMD64_BIOS_SATA_SCRATCH:-no}
case "$sata_scratch" in
    no) ;;
    yes) test "$real" = yes && test "$auth" = yes || exit 2;;
    *) exit 2;;
esac
"$nbmake" -r -C "$work" -f "$loader/Makefile.bios" SRCTOP="$root" \
    CC="$cc" LD="$ld" OBJCOPY="$objcopy" CPPFLAGS="$cppflags" CFLAGS="$cflags" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
for executable in native-bios64.elf native-bios.elf; do
    "${NM:-nm}" -u "$work/$executable" > "$work/imports"
    test ! -s "$work/imports"
    "${READELF:-readelf}" -lW "$work/$executable" > "$work/segments"
    awk '$1=="LOAD" {n++; if($0~/W E|W.*E/) bad=1} END{exit n!=2 || bad}' "$work/segments"
done
"${READELF:-readelf}" -hW "$work/native-bios64.elf" | grep -Eq 'Class:[[:space:]]+ELF64'
"${READELF:-readelf}" -hW "$work/native-bios.elf" | grep -Eq 'Class:[[:space:]]+ELF32'
"${READELF:-readelf}" -hW "$work/native-bios.elf" | grep -Eq 'Machine:[[:space:]]+Intel 80386'
echo 'PASS: NBMake native BIOS loader link (real NetBSD memory functions, bounded ELF32 Multiboot envelope)'
if [ "${AMD64_BIOS_BUILD_ONLY:-no}" = yes ]; then exit 0; fi
case "${AMD64_BIOS_BUILD_ONLY:-no}" in no) ;; *) exit 2;; esac
if [ "$real" = yes ]; then
    # Optional real kernel and twelve explicitly ordered module inputs.
    # Never accept a comma or relative path in the QEMU module transport.
    test -f "$AMD64_BIOS_TRANSFER_KERNEL"
    test -d "${AMD64_BIOS_TRANSFER_SERVICES:?}"
    test -f "${AMD64_BIOS_TRANSFER_INIT:?}"
    cp "$AMD64_BIOS_TRANSFER_KERNEL" "$work/kernel"
    for service in ds rs pm sched vfs memory tty mib vm pfs mfs; do
        file=$service; [ "$service" != vm ] || file=vm-boot
        cp "$AMD64_BIOS_TRANSFER_SERVICES/$file.elf" "$work/$service"
    done
    cp "$AMD64_BIOS_TRANSFER_INIT" "$work/init"
    expected='login:'
else
    # Exercise the actual handoff's CR3, stack and kernel BSS using the
    # same bounded probe already used for UEFI, not a production login.
    "$cc" $cppflags $cflags -mcmodel=kernel -I"$root/releasetools/amd64_boot_smoke" \
        -c "$root/releasetools/amd64_transfer/probe.c" -o "$work/probe.o"
    "$ld" -m elf_x86_64 -z max-page-size=4096 --fatal-warnings \
        -T "$arch/kernel.lds" "$work/probe.o" -o "$work/kernel"
    for name in ds rs pm sched vfs memory tty mib vm pfs mfs init; do cp "$work/kernel" "$work/$name"; done
    expected='NATIVE: CR3 STACK BSS HANDOFF OK'
fi
modules="$work/kernel"
for name in ds rs pm sched vfs memory tty mib vm pfs mfs init; do modules="$modules,$work/$name"; done
case "$work" in *,*) exit 2;; esac
cpu=qemu64
if [ "$archive" != no ]; then cpu=qemu64,+rdrand; fi
set -- -machine pc,accel=tcg -cpu "$cpu" -m 512 -smp 1 -no-reboot \
    -display none -net none -monitor none -serial "file:$work/kernel.log" \
    -kernel "$work/native-bios.elf" -initrd "$modules"
if [ "$sata_scratch" = yes ]; then
    # The fixture creates its own exclusive regular disk; no caller-provided
    # path or host block device can be attached. This is a RAM-root boot with
    # a real emulated AHCI controller, not an installed SATA or I/O test.
    "$cc" -std=c17 -Wall -Wextra -Werror "$root/releasetools/amd64_ahci_data_probe.c" -o "$work/sata-probe"
    scratch_nonce=0123456789abcdef0123456789abcdef
    "$work/sata-probe" create "$work/sata-scratch.img" "$scratch_nonce"
    set -- "$@" -device ich9-ahci,id=sataqual \
        -drive "if=none,id=sataqualdisk,file=$work/sata-scratch.img,format=raw" \
        -device ide-hd,drive=sataqualdisk,bus=sataqual.0
fi
if [ "$auth" = yes ]; then
    # Separate physical UARTs; ordinary named pipes rather than an AF_UNIX
    # listener. Raw post-password data stays out of retained logs.
    "$cc" -std=c17 -Wall -Wextra -Werror "$root/releasetools/amd64_transfer/login_reexec_probe.c" -o "$work/probe"
    mkfifo "$work/to-guest" "$work/from-guest"
    qemu-system-x86_64 "$@" -serial stdio -serial null < "$work/to-guest" > "$work/from-guest" 2> "$work/qemu.log" &
    pid=$!
    probe_mode=--stdio
    case "$archive" in yes) probe_mode=--archive-stdio;; installer) probe_mode=--installer-stdio;; esac
    "$work/probe" "$probe_mode" "$work/console.log" "$AMD64_BIOS_TRANSFER_PASSWORD_FILE" "$work/auth-result" > "$work/to-guest" < "$work/from-guest" &
    probe_pid=$!
elif [ "$real" = yes ]; then
    qemu-system-x86_64 "$@" -serial "file:$work/console.log" -serial null > "$work/qemu.log" 2>&1 &
    pid=$!
else
    qemu-system-x86_64 "$@" > "$work/qemu.log" 2>&1 &
    pid=$!
fi
serial_log=$work/kernel.log
if [ "$real" = yes ]; then serial_log=$work/console.log; fi
boot_done() {
    if [ "$auth" = yes ]; then
        grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$work/auth-result" 2>/dev/null &&
            grep -Fxq 'HOST: BOOTQA AMD64 AND RAM FILE VERIFIED' "$work/auth-result" 2>/dev/null &&
            { case "$archive" in
                no) :;;
                yes) grep -Fxq 'HOST: BOOTQA NATIVE ARCHIVE FIXTURE VERIFIED' "$work/auth-result" 2>/dev/null;;
                installer) grep -Fxq 'HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED' "$work/auth-result" 2>/dev/null;;
              esac; }
    else
        grep -Fq "$expected" "$serial_log" 2>/dev/null
    fi
}
for seconds in $(seq 1 "$boot_seconds"); do
    if boot_done||grep -Eq 'NATIVE: BIOS REJECTED|NATIVE: PANIC|NATIVE: CPU EXCEPTION|[[:alnum:]_]+\([0-9]+\): panic:' "$work/kernel.log" 2>/dev/null||
        ! kill -0 "$pid" 2>/dev/null; then break; fi
    if [ -n "$probe_pid" ] && ! kill -0 "$probe_pid" 2>/dev/null; then break; fi
    sleep 1
done
kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; pid=
if [ -n "$probe_pid" ]; then
    if boot_done; then wait "$probe_pid" || exit 1
    else kill "$probe_pid" 2>/dev/null || :; wait "$probe_pid" 2>/dev/null || :; fi
    probe_pid=
fi
if [ "$auth" = yes ]; then
    for log in "$work/kernel.log" "$serial_log" "$work/qemu.log"; do
        if grep -Fq -f "$AMD64_BIOS_TRANSFER_PASSWORD_FILE" "$log" 2>/dev/null; then
            echo 'Unexpected disposable credential in captured log; refusing to print it' >&2; exit 1
        fi
    done
fi
cat "$work/qemu.log"
test -f "$work/kernel.log"
tr -d '\r' < "$work/kernel.log" > "$work/kernel-text"
cat "$work/kernel-text"
grep -Fxq 'NATIVE: BIOS LONG MODE ENTRY' "$work/kernel-text"
grep -Fxq 'NATIVE: BIOS OWNED ROOT READY' "$work/kernel-text"
if [ "$real" = yes ]; then
    tr -d '\r' < "$serial_log" > "$work/console"
    cat "$work/console"
    boot_done
    grep -Fq 'Minix/amd64 ' "$work/console"
    grep -Eq '^login:' "$work/console"
    if [ "${AMD64_TRANSFER_RS_IMAGE_CHECK:-no}" = yes ]; then
        grep -Fq 'RS: native service PM preflight validated' "$work/kernel-text" "$work/console"
        grep -Fq 'RS: native service PM-mediated image check confirmed' "$work/kernel-text" "$work/console"
        grep -Eq 'VM: independent native RS service regions prepared \([1-9][0-9]* pages\)' "$work/kernel-text" "$work/console"
        grep -Eq 'VM: independent native RS service image released \([1-9][0-9]* pages\)' "$work/kernel-text" "$work/console"
        grep -Eq 'RS: native service image release confirmed \([1-9][0-9]* pages\)' "$work/kernel-text" "$work/console"
        test "$(sed -n 's/.*VM: independent native RS service image released (\([1-9][0-9]*\) pages).*/\1/p' "$work/kernel-text" "$work/console" | sort -u)" = "$(sed -n 's/.*RS: native service image release confirmed (\([1-9][0-9]*\) pages).*/\1/p' "$work/kernel-text" "$work/console" | sort -u)"
        test "$(sed -n 's/.*VM: independent native RS service regions prepared (\([1-9][0-9]*\) pages).*/\1/p' "$work/kernel-text" "$work/console" | sort -u)" = "$(sed -n 's/.*VM: independent native RS service image released (\([1-9][0-9]*\) pages).*/\1/p' "$work/kernel-text" "$work/console" | sort -u)"
        grep -Fq "RS: native service image transaction stopped: -86" "$work/kernel-text" "$work/console"
    fi
    if [ "$auth" = yes ]; then
        cat "$work/auth-result"
        if grep -Eq "init: could not (create init.*node|read init[.]root)|init: init[.]root is not a string|init: can.t add utmpx record" "$work/kernel-text" "$work/console"; then
            echo "Production INIT MIB or session-record initialization failed" >&2; exit 1
        fi
        echo 'PASS: production NBMake kernel authenticated bootqa, verified native AMD64, RAM file readback/cleanup and session-record minimum size'
        if [ "$archive" = yes ]; then
            echo 'PASS: real AMD64 RAM-root gzip/pax archive round trip and cleanup as bootqa'
        elif [ "$archive" = installer ]; then
            echo 'PASS: native installer mkfs/cmp and read-only fsck on a private RAM image as bootqa'
        fi
    else
        echo 'PASS: production NBMake kernel with twelve real native services reached the AMD64 login prompt (RAM root, no authentication claimed)'
    fi
else
    boot_done
fi
if grep -Eq 'NATIVE: BIOS REJECTED|NATIVE: PANIC|NATIVE: CPU EXCEPTION' "$work/kernel-text"; then exit 1; fi
echo 'PASS: QEMU/SeaBIOS direct Multiboot native AMD64 transfer (not an installation or disk boot)'
if [ "$sata_scratch" = yes ]; then
    # QEMU was stopped above; verify the entire original host file.
    "$work/sata-probe" verify-empty "$work/sata-scratch.img" "$scratch_nonce"
    echo 'PASS: RAM-root boot with private QEMU SATA scratch attached; host image unchanged (guest AHCI activation not established)'
fi
if [ "$real" = no ]; then
    # A missing real service/module list must stop at the firmware
    # boundary; never transfer execution to a kernel with fake services.
    qemu-system-x86_64 -machine pc,accel=tcg -cpu qemu64 -m 512 -smp 1 \
        -no-reboot -display none -net none -monitor none -serial "file:$work/rejected.log" \
        -kernel "$work/native-bios.elf" -initrd "$work/kernel" > "$work/rejected-qemu.log" 2>&1 &
    pid=$!
    for seconds in $(seq 1 32); do
        if grep -Fq 'NATIVE: BIOS REJECTED Multiboot lists' "$work/rejected.log" 2>/dev/null||! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; pid=
    tr -d '\r' < "$work/rejected.log" > "$work/rejected"
    grep -Fxq 'NATIVE: BIOS REJECTED Multiboot lists' "$work/rejected"
    if grep -Eq 'NATIVE: BIOS OWNED ROOT READY|NATIVE: HIGH HALF ENTRY' "$work/rejected"; then exit 1; fi
    echo 'PASS: real BIOS shim refuses incomplete Multiboot module list before handoff'
fi
