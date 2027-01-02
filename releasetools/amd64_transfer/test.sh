#!/bin/sh
set -eu
case "$#" in 1|2|3|5|8|10|11|12|13) ;; *) echo "usage: $0 SDK [VM [RS [PM VFS [DS SCHED MIB [PFS MFS [MEMORY [TTY [INIT]]]]]]]]" >&2; exit 2;; esac
if [ "$#" -ge 12 ]; then
    test "${AMD64_TRANSFER_SEF_CHECK:-no}" = yes &&
        test "${AMD64_TRANSFER_INIT_CHECK:-no}" = yes || {
        echo 'Real TTY trial requires the SEF and initialization checks' >&2; exit 2;
    }
fi
if [ "${AMD64_TRANSFER_BOOT_HEAP_CHECK:-no}" = yes ] && [ "$#" -lt 12 ]; then
    echo 'MFS heap check needs the eleven-real-image initialization trial' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_MEMORY_RESET_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_BOOT_HEAP_CHECK:-no}" != yes ]; then
    echo 'MEMORY reset check requires the MFS heap qualification' >&2
    exit 2
fi
if [ "$#" -eq 13 ] && [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" != yes ]; then
    echo 'Real INIT trial requires the real TTY and preceding service qualifications' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_ROOTFS_CHECK:-no}" = yes ] && [ "$#" -ne 13 ]; then
    echo 'Root file system trial requires all twelve real boot images' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_POSTROOT_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_ROOTFS_CHECK:-no}" != yes ]; then
    echo 'Post-root INIT trial requires the root filesystem qualification' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_FORK_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_INIT_POSTROOT_CHECK:-no}" != yes ]; then
    echo 'INIT fork trial requires post-root INIT qualification' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_INIT_FORK_CHECK:-no}" != yes ]; then
    echo 'INIT regions trial requires the fork qualification path' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_CLONE_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" != yes ]; then
    echo 'INIT detached clone trial requires the region and real fork request qualification' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK:-no}" = yes ] &&
    [ "${AMD64_TRANSFER_INIT_RUNCOM_CHECK:-no}" != yes ]; then
    echo 'Runcom close qualification requires the real runcom trial' >&2
    exit 2
fi
case "${AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK:-no}" in
    no) ;;
    yes)
        if [ "${AMD64_TRANSFER_INIT_RUNCOM_CHECK:-no}" != yes ] ||
            [ "${AMD64_TRANSFER_RUNCOM_EXIT_CHECK:-no}" != yes ] ||
            [ "${AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK:-no}" = yes ]; then
            echo 'INIT wait qualification requires real runcom exit, not the close trial' >&2
            exit 2
        fi;;
    *) echo 'Invalid INIT wait qualification selector' >&2; exit 2;;
esac
case "${AMD64_TRANSFER_GETTY_CHECK:-no}" in
    no) ;;
    yes)
        [ "${AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK:-no}" = yes ] &&
            [ -f "${AMD64_TRANSFER_GETTY_ELF:-}" ] || {
            echo 'Getty qualification requires completed runcom and the real staged ELF' >&2; exit 2;
        };;
    *) echo 'Invalid getty qualification selector' >&2; exit 2;;
esac
case "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" in
    no) ;;
    yes) [ "${AMD64_TRANSFER_GETTY_CHECK:-no}" = yes ] &&
         [ -f "${AMD64_TRANSFER_LOGIN_ELF:-}" ] || exit 2 ;;
    *) exit 2;;
esac
case "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" in
    no) ;;
    yes) [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ] &&
         [ -f "${AMD64_TRANSFER_AUTH_SECRET_FILE:-}" ] || exit 2 ;;
    *) exit 2;;
esac
if [ "${AMD64_TRANSFER_INIT_RUNCOM_CHECK:-no}" = yes ] &&

    [ "${AMD64_TRANSFER_INIT_EXEC_COMMIT_CHECK:-no}" != yes ]; then
    echo 'Runcom qualification requires the real exec-commit trial' >&2
    exit 2
fi
if [ "${AMD64_TRANSFER_INIT_EXEC_COMMIT_CHECK:-no}" = yes ]; then
    export AMD64_TRANSFER_INIT_EXEC_STAGE_CHECK=yes
    test -f "${AMD64_TRANSFER_SHELL_ELF:-}" || {
        echo 'Exec commit qualification needs the actual staged shell ELF' >&2; exit 2;
    }
fi
if [ "${AMD64_TRANSFER_INIT_EXEC_STAGE_CHECK:-no}" = yes ] &&
    { [ "${AMD64_TRANSFER_INIT_FORK_CHECK:-no}" != yes ] ||
      [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" = yes ]; }; then
    echo 'INIT exec stage requires the real child qualification' >&2
    exit 2
fi
tty_qualification_define=
if [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" = yes ]; then
    [ "${AMD64_TRANSFER_MEMORY_RESET_CHECK:-no}" = yes ] || {
        echo 'TTY IRQ check requires the MEMORY and MFS initialization checks' >&2; exit 2;
    }
    tty_qualification_define=-DMINIX_AMD64_TTY_IRQ_TEST
fi
sdk=$(cd "$1/ELF64" && pwd)
out=$(mktemp -d)
pid=
probe_pid=
cleanup() {
    if [ -n "$probe_pid" ]; then kill "$probe_pid" 2>/dev/null || :; wait "$probe_pid" || :; fi
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" || :; fi
    rm -rf "$out"
}
trap cleanup EXIT
arch=minix/kernel/arch/x86_64
src=releasetools/amd64_transfer
if [ "${AMD64_TRANSFER_INIT_CLONE_CHECK:-no}" = yes ]; then
    sh "$src/test_init_clone_trace.sh"
fi
esp=$out/esp
mkdir -p "$esp/EFI/BOOT"
compile() {
    cc -m64 -std=gnu99 -D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -nostdinc -I"$sdk" -isystem "$(cc -print-file-name=include)" -Iminix -I"$out" -I"$arch/include" \
        -I"$arch" -I"$arch/bootloader" -Ireleasetools/amd64_boot_smoke \
        -I sys/external/bsd/gnu-efi/dist/inc -fshort-wchar -DGNU_EFI_USE_MS_ABI \
        -ffreestanding -fno-ident -fno-builtin -fno-stack-protector -U_FORTIFY_SOURCE -mno-red-zone \
        -mgeneral-regs-only -fno-asynchronous-unwind-tables -O2 -Werror ${tty_qualification_define} -c "$@"
}
compile -fno-pie -mcmodel=kernel "$src/probe.c" -o "$out/probe.o"
ld -m elf_x86_64 -z max-page-size=4096 --fatal-warnings -T "$arch/kernel.lds" "$out/probe.o" -o "$esp/kernel"
mkdir "$out/efi"
for file in "$arch/bootloader/native_loader.c" "$arch/bootloader/native_efi_main.c" "$arch/bootloader/native_efi_finish.c" "$arch/bootloader/native_transfer.S" \
    "$arch/boot_memory.c" "$arch/experimental/bootstrap_memory.c" "$src/string.c"; do
    compile -DMINIX_LOADER_DIAGNOSTICS -fpie -fvisibility=hidden "$file" -o "$out/efi/${file##*/}.o"
done
# PE linking does not synthesize ELF GOT slots. A GOT load can silently
# read instruction bytes in place of the transition address.
readelf -rW "$out"/efi/*.o > "$out/relocations"
if grep -E "GOTPCREL|GOTPC32|GOT64" "$out/relocations"; then exit 1; fi
ld -mi386pep --subsystem 10 --entry efi_main --enable-reloc-section --no-insert-timestamp \
    -nostdlib --fatal-warnings "$out"/efi/*.o -o "$esp/EFI/BOOT/BOOTX64.EFI"
# Initial probe boots exercise allocation only. The kmain case replaces vm.
for name in ds rs pm sched vfs memory tty mib vm pfs mfs init; do cp "$esp/kernel" "$esp/$name"; done
. "$src/serial_diagnostics.sh"
boot_getty_observed() {
    # Getty emits a prompt without a newline. Another process can write
    # a diagnostic on the same console while the prompt remains active.
    # Match the start of the actual prompt, not the end of the line.
    grep -Fq 'NATIVE: REAL GETTY CPL3 KERNEL GATE' "$out/$boot_ram.log" &&
        { grep -Eq '^([[:alnum:]_.-]+[[:space:]]+)?login:([[:space:]]|$)' "$out/$boot_ram.tty1.log" ||
          grep -Eq '^([[:alnum:]_.-]+[[:space:]]+)?login:([[:space:]]|$)' "$out/$boot_ram.tty2.log"; }
}
boot_done() {
    grep -Fq "$boot_expected" "$out/$boot_ram.log" || return 1
    if [ "$boot_expected" = 'NATIVE: REAL SHELL RUNCOM FILES OK' ] &&
        [ "${AMD64_TRANSFER_GETTY_CHECK:-no}" = yes ]; then
        boot_getty_observed || return 1
        if [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ]; then
            grep -Fq 'NATIVE: REAL GETTY LOGIN REEXEC CPL3' "$out/$boot_ram.log" || return 1
        fi
        if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
            grep -Fq 'NATIVE: REAL LOGIN SHELL REEXEC CPL3' "$out/$boot_ram.log" || return 1
            test -f "$out/$boot_ram.auth-result" || return 1
            grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$out/$boot_ram.auth-result" || return 1
        fi
    fi
}
boot() {
    boot_ram=$1; boot_expected=$2
    shift 2
    : > "$out/$boot_ram.log"
    if [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" = yes ]; then
        : > "$out/$boot_ram.tty1.log"
        : > "$out/$boot_ram.tty2.log"
        if [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ] &&
            [ "$boot_expected" = 'NATIVE: REAL SHELL RUNCOM FILES OK' ]; then
            cc -std=c17 -Wall -Wextra -Werror "$src/login_reexec_probe.c" -o "$out/login-probe"
            "$out/login-probe" --selftest
            if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
                set -- "$@" -chardev "socket,id=loginprobe,path=$out/login.sock,server=on,wait=off" \
                    -serial chardev:loginprobe -serial null
                "$out/login-probe" "$out/login.sock" "$out/$boot_ram.tty1.log" "$AMD64_TRANSFER_AUTH_SECRET_FILE" "$out/$boot_ram.auth-result" &
            else
                set -- "$@" -chardev "socket,id=loginprobe,path=$out/login.sock,server=on,wait=off" \
                    -serial chardev:loginprobe -serial "file:$out/$boot_ram.tty2.log"
                "$out/login-probe" "$out/login.sock" "$out/$boot_ram.tty1.log" &
            fi
            probe_pid=$!
        else
            set -- "$@" -serial "file:$out/$boot_ram.tty1.log" -serial "file:$out/$boot_ram.tty2.log"
        fi

    fi
    cp "${OVMF_DIR:-/usr/share/OVMF}/OVMF_VARS_4M.fd" "$out/vars.fd"
    cpu=qemu64
    if [ "${X86_ARCHIVE_GUEST_CHECK:-no}" = yes ]; then cpu=qemu64,+rdrand; fi
    qemu-system-x86_64 -machine q35,accel=tcg -cpu "$cpu" -m "$boot_ram" -smp 1 -no-reboot \
        -display none -net none -monitor none -serial "file:$out/$boot_ram.log" "$@" \
        -drive if=pflash,format=raw,readonly=on,"file=${OVMF_DIR:-/usr/share/OVMF}/OVMF_CODE_4M.fd" \
        -drive "if=pflash,format=raw,file=$out/vars.fd" -drive "file=fat:rw:$esp,format=raw" &
    pid=$!
    boot_timeout=32
    if [ "$boot_expected" = "NATIVE: REAL SHELL RUNCOM FILES OK" ]; then
        boot_timeout=300
    fi
    for i in $(seq 1 "$boot_timeout"); do
        if boot_done || grep -Eq "ABORT BEFORE EXIT|NATIVE: PANIC|NATIVE: RS DIAGNOSTIC .*panic:" "$out/$boot_ram.log" 2>/dev/null || ! kill -0 "$pid"; then break; fi
        sleep 1
    done
    kill "$pid" 2>/dev/null || :
    wait "$pid" || :
    pid=
    if [ -n "$probe_pid" ]; then
        wait "$probe_pid" || :
        probe_pid=
    fi
    tr -d '\r' < "$out/$boot_ram.log" | grep 'NATIVE:' > "$out/seen" || tail -c 1200 "$out/$boot_ram.log"
    cat "$out/seen"
    if ! grep -Fxq "$boot_expected" "$out/seen" || ! boot_done; then
        # Preserve ordinary service diagnostics, not only the NATIVE
        # checkpoints, when real initialization stops before the gate.
        if [ "$boot_expected" = 'NATIVE: REAL SHELL RUNCOM FILES OK' ] &&
            [ "${AMD64_TRANSFER_GETTY_CHECK:-no}" = yes ] &&
            grep -Fxq "$boot_expected" "$out/seen"; then
            if boot_getty_observed && [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ]; then
                if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
                    echo 'Authentication/interactive shell gate not yet satisfied; see bounded getty and host status markers'
                else
                    echo 'Runcom and real getty completed; missing login reexec CPL3 checkpoint'
                fi
            else
                echo 'Runcom completed, but the real getty CPL3 entry and console prompt were not both observed'
            fi
        else
            echo "Service serial output before missing checkpoint: $boot_expected"
        fi
        tail -c 12000 "$out/$boot_ram.log"
        if [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" = yes ]; then
            amd64_service_serial_diagnostics "$out/$boot_ram"
        fi
        return 1
    fi
    if [ "$boot_expected" != "NATIVE: ABORT BEFORE EXIT" ]; then
        test "$(grep -Fxc "NATIVE: HIGH HALF ENTRY" "$out/seen")" = 1
        test "$(grep -Fxc "NATIVE: ROOT READY" "$out/seen")" = 1
        test "$(grep -Ec "^NATIVE: ACPI MEMORY INVENTORY (PRESENT|EMPTY)$" "$out/seen")" = 1
        test "$(grep -Ec "^NATIVE: ACPI ROOT TABLE (VERIFIED|UNAVAILABLE)$" "$out/seen")" = 1
        grep -Fxq "NATIVE: ACPI ROOT TABLE VERIFIED" "$out/seen" || {
            echo "Firmware ACPI root table could not be qualified"; return 1;
        }
        test "$(grep -Ec "^NATIVE: ACPI CHILD CATALOG (VERIFIED|UNAVAILABLE)$" "$out/seen")" = 1
        grep -Fxq "NATIVE: ACPI CHILD CATALOG VERIFIED" "$out/seen" || {
            echo "Firmware ACPI child catalog could not be qualified"; return 1;
        }
        test "$(grep -Fxc "NATIVE: ACPI RESOURCE TABLE LAYOUT VERIFIED" "$out/seen")" = 1
        test "$(grep -Ec "^NATIVE: ACPI MCFG (PRESENT|ABSENT)$" "$out/seen")" = 1
        if grep -q "ABORT BEFORE EXIT" "$out/seen"; then exit 1; fi
    fi
}
# Opt-in local compiler/linker qualification on hosts without QEMU/OVMF.
# Default execution retains every existing runtime and negative gate.
if [ "${AMD64_TRANSFER_BUILD_ONLY:-no}" = yes ] && [ "$#" -eq 1 ]; then
    . "$src/kmain.inc"
    echo 'PASS: actual firmware test kernel, VM and EFI application linked (no guest execution)'
    exit 0
fi
if [ "${AMD64_TRANSFER_BUILD_ONLY:-no}" != yes ]; then
boot 512 'NATIVE: CR3 STACK BSS HANDOFF OK'
boot 6144 'NATIVE: CR3 STACK BSS HANDOFF OK'
sh releasetools/test_x86_native_vm_service_objects.sh "$1"
sh releasetools/test_x86_native_cr3.sh "$1"
sh releasetools/test_x86_initial_vm_boot.sh "$1"
. "$src/kmain.inc"
nm --defined-only "$esp/kernel" > "$out/kernel-symbols"
test "$(grep -Ec "[[:space:]]T[[:space:]]+vm_pt64_insert_user_pages$" "$out/kernel-symbols")" -eq 1
echo "PASS: actual firmware-test kernel links the sparse user mapping transaction"
test "$(grep -Ec "[[:space:]]T[[:space:]]+amd64_kernel_snapshot_user$" "$out/kernel-symbols")" -eq 1
echo "PASS: firmware-test kernel links the logical user manifest walker"
nm --defined-only "$esp/vm" > "$out/vm-symbols"
test "$(grep -Ec "[[:space:]]T[[:space:]]+pt_bind$" "$out/vm-symbols")" -eq 1
echo "PASS: firmware-test VM links the native boot binding provider"
for ram in 512 6144; do
    boot "$ram" "NATIVE: RS FIXTURE CPL3 AND KERNEL RETURN OK"
    grep -Fxq "NATIVE: VM FIXTURE CPL3 AND KERNEL RETURN OK" "$out/seen"
    grep -Fxq "NATIVE: VM SELF TLB ROUNDTRIP VERIFIED" "$out/seen"
    grep -Fxq "NATIVE: EFI SERIAL CONSOLE PARAMS VERIFIED" "$out/seen"
    grep -Fxq "NATIVE: ALL BOOT SLOT ROOTS DISTINCT AND PRIVILEGES OK" "$out/seen"
    grep -Fxq "NATIVE: VM RECEIVE AND RS SENDREC RESUME OK" "$out/seen"
    grep -Fxq "NATIVE: KMAIN VM READY" "$out/seen"
    grep -Fxq "NATIVE: PIT IRQ0 AND SYS_TIMES OK" "$out/seen"
    grep -Fxq "NATIVE: FIRST RUNNABLE VM SELECTED" "$out/seen"
    grep -Fxq "NATIVE: VM GETINFO ALLOCATOR VMCTL PT INIT SELF MAP IPC PRIVATE ROOT SERVICE ELF OK" "$out/seen"
done
# Keep the firmware ELF identification valid, invalidate e_entry in the kernel.
printf "\000\000\000\000\000\000\000\000" | dd of="$esp/vm" bs=1 seek=24 count=8 conv=notrunc 2>/dev/null
boot 512 "NATIVE: PANIC native initial VM boot reservation or image failed"
if grep -Eq "KMAIN VM READY|VM FIXTURE" "$out/seen"; then exit 1; fi
rm "$esp/vm"
boot 256 'NATIVE: ABORT BEFORE EXIT'
grep -Fxq 'NATIVE: MODULE REJECTED' "$out/seen"
if grep -q 'HIGH HALF' "$out/seen"; then exit 1; fi
fi

# Opt-in actual host-linked VM boot candidate. The existing fixtures above
# remain independent, including their expected negative controls. This
# trial is required to reach a real kernel-verified service admission
# checkpoint; absence is a real test failure, not a fixture pass.
if [ "$#" -ge 2 ]; then
    real_vm=$(realpath "$2")
    test -f "$real_vm"
    if [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" = yes ]; then
        nm --defined-only "$real_vm" > "$out/real-vm-region-symbols"
        for symbol in map_boot_regions_add map_boot_regions_check pt_record_boot_regions pt_verify_boot_regions; do
            test "$(grep -Ec "[[:space:]]T[[:space:]]+$symbol$" "$out/real-vm-region-symbols")" = 1
        done
        if [ "${AMD64_TRANSFER_INIT_CLONE_CHECK:-no}" = yes ]; then
            for symbol in pt_clone_boot_root pt_discard_boot_clone; do
                test "$(grep -Ec "[[:space:]]T[[:space:]]+$symbol$" "$out/real-vm-region-symbols")" = 1
            done
        fi
    fi
    readelf -h "$real_vm" > "$out/real-vm-header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-vm-header"
    entry=$(awk '/Entry point address:/{print $4}' "$out/real-vm-header")
    printf '%s\n' "$entry" | grep -Eq '^0x[0-9a-fA-F]+$'
    real_vm_entry_define="-DMINIX_AMD64_REAL_VM_ENTRY=$entry"
    if [ "$#" -ge 3 ]; then
        real_rs=$(realpath "$3")
        test -f "$real_rs"
        readelf -h "$real_rs" > "$out/real-rs-header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-rs-header"
        rs_entry=$(awk '/Entry point address:/{print $4}' "$out/real-rs-header")
        printf '%s\n' "$rs_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_RS_ENTRY=$rs_entry"
    fi
    if [ "$#" -ge 5 ]; then
        real_pm=$(realpath "$4")
        real_vfs=$(realpath "$5")
        for service in pm vfs; do
            case "$service" in pm) elf=$real_pm; tag=PM;; vfs) elf=$real_vfs; tag=VFS;; esac
            test -f "$elf"
            readelf -h "$elf" > "$out/real-$service-header"
            grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-$service-header"
            service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-$service-header")
            printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_${tag}_ENTRY=$service_entry"
        done
    fi
    if [ "$#" -ge 8 ]; then
        real_ds=$(realpath "$6")
        real_sched=$(realpath "$7")
        real_mib=$(realpath "$8")
        for service in ds sched mib; do
            case "$service" in ds) elf=$real_ds; tag=DS;; sched) elf=$real_sched; tag=SCHED;; mib) elf=$real_mib; tag=MIB;; esac
            test -f "$elf"
            readelf -h "$elf" > "$out/real-$service-header"
            grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-$service-header"
            service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-$service-header")
            printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_${tag}_ENTRY=$service_entry"
        done
    fi
    if [ "$#" -ge 10 ]; then
        real_pfs=$(realpath "$9")
        real_mfs=$(realpath "${10}")
        for service in pfs mfs; do
            case "$service" in pfs) elf=$real_pfs; tag=PFS;; mfs) elf=$real_mfs; tag=MFS;; esac
            test -f "$elf"
            readelf -h "$elf" > "$out/real-$service-header"
            grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-$service-header"
            service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-$service-header")
            printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_${tag}_ENTRY=$service_entry"
        done
    fi
    if [ "$#" -ge 11 ]; then
        real_memory=$(realpath "${11}")
        test -f "$real_memory"
        readelf -h "$real_memory" > "$out/real-memory-header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-memory-header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-memory-header"
        service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-memory-header")
        printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_MEMORY_ENTRY=$service_entry"
    fi
    if [ "$#" -ge 12 ]; then
        real_tty=$(realpath "${12}")
        test -f "$real_tty"
        readelf -h "$real_tty" > "$out/real-tty-header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-tty-header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-tty-header"
        service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-tty-header")
        printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_TTY_ENTRY=$service_entry"
    fi
    if [ "$#" -eq 13 ]; then
        real_init=$(realpath "${13}")
        test -f "$real_init"
        readelf -h "$real_init" > "$out/real-init-header"
        grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-init-header"
        grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-init-header"
        service_entry=$(awk '/Entry point address:/{print $4}' "$out/real-init-header")
        printf '%s\n' "$service_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_ENTRY=$service_entry"
        if [ "${AMD64_TRANSFER_ROOTFS_CHECK:-no}" = yes ]; then
            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_ROOTFS_CHECK"
            if [ "${AMD64_TRANSFER_INIT_POSTROOT_CHECK:-no}" = yes ]; then
                real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_POSTROOT_CHECK"
                if [ "${AMD64_TRANSFER_INIT_FORK_CHECK:-no}" = yes ]; then
                    real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_FORK_CHECK"
                    if [ "${AMD64_TRANSFER_INIT_EXEC_STAGE_CHECK:-no}" = yes ]; then
                        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_EXEC_STAGE_CHECK"
                        if [ "${AMD64_TRANSFER_INIT_EXEC_COMMIT_CHECK:-no}" = yes ]; then
                            readelf -h "$AMD64_TRANSFER_SHELL_ELF" > "$out/real-shell-header"
                            grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-shell-header"
                            grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-shell-header"
                            shell_entry=$(awk '/Entry point address:/{print $4}' "$out/real-shell-header")
                            printf '%s\n' "$shell_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
                            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_EXEC_COMMIT_CHECK -DMINIX_AMD64_REAL_EXEC_SHELL_ENTRY=$shell_entry"
                            if [ "${AMD64_TRANSFER_GETTY_CHECK:-no}" = yes ]; then
                                readelf -h "$AMD64_TRANSFER_GETTY_ELF" > "$out/real-getty-header"
                                grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-getty-header"
                                grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-getty-header"
                                getty_entry=$(awk '/Entry point address:/{print $4}' "$out/real-getty-header")
                                printf '%s\n' "$getty_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
                                real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_GETTY_CHECK -DMINIX_AMD64_REAL_GETTY_ENTRY=$getty_entry"
                                if [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ]; then
                                    readelf -h "$AMD64_TRANSFER_LOGIN_ELF" > "$out/real-login-header"
                                    grep -Eq 'Class:[[:space:]]+ELF64' "$out/real-login-header"
                                    grep -Eq 'Type:[[:space:]]+EXEC' "$out/real-login-header"
                                    login_entry=$(awk '/Entry point address:/{print $4}' "$out/real-login-header")
                                    printf '%s\n' "$login_entry" | grep -Eq '^0x[0-9a-fA-F]+$'
                                    real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_LOGIN_REEXEC_CHECK -DMINIX_AMD64_REAL_LOGIN_ENTRY=$login_entry"
                                    if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
                                        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_AUTH_SHELL_CHECK"
                                    fi
                                fi

                            fi
                            if [ "${AMD64_TRANSFER_INIT_RUNCOM_CHECK:-no}" = yes ]; then
                                # Embed independent source bytes in the observer only.
                                for spec in rc:rc subr:rc.subr conf:rc.conf; do
                                    file=etc/${spec#*:}
                                    test -s "$file"
                                    echo "static const unsigned char script_${spec%:*}[]={"
                                    od -An -v -tu1 "$file" | awk '{for(i=1;i<=NF;i++) printf "%s,",$i; print ""}'
                                    echo '};'
                                done > "$out/runcom_expected.h"
                                real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_RUNCOM_CHECK"
                                if [ "${AMD64_TRANSFER_RUNCOM_EXIT_CHECK:-no}" = yes ]; then
                                    real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_RUNCOM_EXIT_CHECK"
                                    if [ "${AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK:-no}" = yes ]; then
                                        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_RUNCOM_INIT_WAIT_CHECK"
                                    fi
                                fi
                                if [ "${AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK:-no}" = yes ]; then
                                    real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_RUNCOM_CLOSE_CHECK"
                                fi
                            fi
                        fi
                    fi
                    if [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" = yes ]; then
                        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_REGIONS_CHECK"
                    fi
                fi
            fi
        fi
    fi
    if [ "${AMD64_TRANSFER_SEF_CHECK:-no}" = yes ]; then
        [ "$#" -ge 5 ] || { echo "SEF check requires real VM, RS, PM and VFS" >&2; exit 2; }
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_SEF_CHECK"
    fi
    if [ "${AMD64_TRANSFER_INIT_CHECK:-no}" = yes ]; then
        [ "$#" -ge 11 ] && [ "${AMD64_TRANSFER_SEF_CHECK:-no}" = yes ] || {
            echo "PM/VFS init check requires at least ten real images and SEF check" >&2; exit 2;
        }
        real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_INIT_CHECK"
        if [ "${AMD64_TRANSFER_BOOT_HEAP_CHECK:-no}" = yes ]; then
            real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_BOOT_HEAP_CHECK"
            if [ "${AMD64_TRANSFER_MEMORY_RESET_CHECK:-no}" = yes ]; then
                real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_MEMORY_RESET_CHECK"
                if [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" = yes ]; then
                    real_vm_entry_define="$real_vm_entry_define -DMINIX_AMD64_REAL_TTY_IRQ_CHECK"
                fi
            fi
        fi
    fi
    . "$src/kmain.inc"
    if [ "${AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK:-no}" = yes ]; then
        nm --defined-only "$esp/kernel" > "$out/clock-symbols"
        for setter in do_stime do_settime; do
            grep -Eq "[[:space:]]T[[:space:]]+$setter$" "$out/clock-symbols"
        done
    fi
    cp "$real_vm" "$esp/vm"
    sha256sum "$esp/vm"
    if [ "$#" -ge 3 ]; then
        cp "$real_rs" "$esp/rs"
        if [ "$#" -ge 5 ]; then
            cp "$real_pm" "$esp/pm"
            cp "$real_vfs" "$esp/vfs"
            sha256sum "$esp/pm" "$esp/vfs"
            if [ "$#" -ge 8 ]; then
                cp "$real_ds" "$esp/ds"
                cp "$real_sched" "$esp/sched"
                cp "$real_mib" "$esp/mib"
                sha256sum "$esp/ds" "$esp/sched" "$esp/mib"
                if [ "$#" -ge 10 ]; then
                    cp "$real_pfs" "$esp/pfs"
                    cp "$real_mfs" "$esp/mfs"
                    sha256sum "$esp/pfs" "$esp/mfs"
                    if [ "$#" -ge 11 ]; then
                        cp "$real_memory" "$esp/memory"
                        sha256sum "$esp/memory"
                        if [ "$#" -ge 12 ]; then
                            cp "$real_tty" "$esp/tty"
                            sha256sum "$esp/tty"
                        fi
                    fi
                fi
            fi
        fi
        if [ "$#" -eq 13 ]; then
            cp "$real_init" "$esp/init"
            sha256sum "$esp/init"
        fi
        sha256sum "$esp/rs"
        if [ "${AMD64_TRANSFER_BUILD_ONLY:-no}" = yes ]; then
            echo 'PASS: actual firmware test kernel with real service entry checks linked (no guest execution)'
            exit 0
        fi
        if [ "${AMD64_TRANSFER_SEF_CHECK:-no}" = yes ]; then
            if [ "${AMD64_TRANSFER_INIT_CHECK:-no}" = yes ]; then
                if [ "${AMD64_TRANSFER_BOOT_HEAP_CHECK:-no}" = yes ]; then
                    if [ "${AMD64_TRANSFER_MEMORY_RESET_CHECK:-no}" = yes ]; then
                        if [ "${AMD64_TRANSFER_TTY_IRQ_CHECK:-no}" = yes ]; then
                            if [ "$#" -eq 13 ]; then
                                if [ "${AMD64_TRANSFER_ROOTFS_CHECK:-no}" = yes ]; then
                                    if [ "${AMD64_TRANSFER_INIT_POSTROOT_CHECK:-no}" = yes ]; then
                                        if [ "${AMD64_TRANSFER_INIT_FORK_CHECK:-no}" = yes ]; then
                                            if [ "${AMD64_TRANSFER_INIT_REGIONS_CHECK:-no}" = yes ]; then
                                                boot 512 'NATIVE: REAL INIT REGIONS VERIFIED FORK STILL UNSUPPORTED'
                                                grep -Eq 'VM: native INIT region inventory verified \([1-9][0-9]* pages, [1-9][0-9]* regions\)' "$out/seen"
                                                if [ "${AMD64_TRANSFER_INIT_CLONE_CHECK:-no}" = yes ]; then
                                                    awk -f "$src/check_init_clone.awk" "$out/seen"
                                                fi
                                                for marker in 'REAL INIT MIB ROOT NODE CREATED' 'REAL INIT MIB ROOT PATH NODE CREATED' 'REAL INIT MIB SECURELEVEL READ OK' 'REAL INIT PM FORK REQUEST DELIVERED' 'REAL INIT VM FORK REQUEST DELIVERED' 'REAL INIT VM FORK UNSUPPORTED REPLY' 'REAL INIT PM FORK UNSUPPORTED REPLY' 'REAL INIT POSTROOT SIGNALS AND CLOSE OK'; do
                                                    grep -Fxq "NATIVE: $marker" "$out/seen"
                                                done
                                            else
                                                if [ "${AMD64_TRANSFER_INIT_EXEC_COMMIT_CHECK:-no}" = yes ]; then
                                                    if [ "${AMD64_TRANSFER_INIT_RUNCOM_CHECK:-no}" = yes ]; then
                                                        if [ "${AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK:-no}" = yes ]; then
                                                            # Separate checkpoint only: a read reply need not be successful.
                                                            boot 512 'NATIVE: REAL SHELL RUNCOM DUP AND CLOSE OK'
                                                            for marker in 'REAL SHELL RUNCOM OPEN REQUEST' 'REAL SHELL RUNCOM OPEN REPLY OK' 'REAL SHELL RUNCOM READ REQUEST' 'REAL SHELL RUNCOM READ REPLY OBSERVED' 'REAL SHELL RUNCOM DUP REPLY OK' 'REAL SHELL RUNCOM ORIGINAL CLOSE REQUEST' 'REAL SHELL RUNCOM ORIGINAL CLOSE REPLY OK'; do
                                                                grep -Fxq "NATIVE: $marker" "$out/seen"
                                                            done
                                                        else
                                                            boot 512 'NATIVE: REAL SHELL RUNCOM FILES OK'
                                                            if [ "${AMD64_TRANSFER_RUNCOM_EXIT_CHECK:-no}" = yes ]; then
                                                                grep -Fxq "NATIVE: REAL RUNCOM EXEC ROOT RELEASED" "$out/seen"
                                                            fi
                                                            if [ "${AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK:-no}" = yes ]; then
                                                                grep -Fxq "NATIVE: REAL RS RESTRICTIVE EDIT VERIFIED" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RS EDIT SCHEDULING VERIFIED" "$out/seen"
                                                                # MIB, PFS and the root MFS must actually acquire SCHED
                                                                # after their respective restrictive RS edits.
                                                                test "$(grep -Fxc 'NATIVE: RS EDIT CHECK: userspace service scheduling verified' "$out/seen")" -ge 3
                                                                grep -Fxq "NATIVE: REAL RS ACTIVE ANON PAGE MAPPED" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL INIT RUNCOM EXIT ZERO" "$out/seen"
                                                                if [ "${AMD64_TRANSFER_RS_IMAGE_CHECK:-no}" = yes ]; then
                                                                    grep -Fq 'RS: native service PM preflight validated' "$out/seen"
                                                                    grep -Fq 'RS: native service PM-mediated image check confirmed' "$out/seen"
                                                                    grep -Eq 'VM: independent native RS service regions prepared \([1-9][0-9]* pages\)' "$out/seen"
                                                                    grep -Eq 'VM: independent native RS service image released \([1-9][0-9]* pages\)' "$out/seen"
                                                                    grep -Eq 'RS: native service image release confirmed \([1-9][0-9]* pages\)' "$out/seen"
                                                                    test "$(sed -n 's/.*VM: independent native RS service image released (\([1-9][0-9]*\) pages).*/\1/p' "$out/seen" | sort -u)" = "$(sed -n 's/.*RS: native service image release confirmed (\([1-9][0-9]*\) pages).*/\1/p' "$out/seen" | sort -u)"
                                                                    test "$(sed -n 's/.*VM: independent native RS service regions prepared (\([1-9][0-9]*\) pages).*/\1/p' "$out/seen" | sort -u)" = "$(sed -n 's/.*VM: independent native RS service image released (\([1-9][0-9]*\) pages).*/\1/p' "$out/seen" | sort -u)"
                                                                    grep -Fq "RS: native service image transaction stopped: -86" "$out/seen"
                                                                fi
                                                                if [ "${AMD64_TRANSFER_GETTY_CHECK:-no}" = yes ]; then
                                                                    grep -Fxq "NATIVE: REAL GETTY CPL3 KERNEL GATE" "$out/seen"
                                                                    boot_getty_observed
                                                                    echo 'PASS: actual getty entered CPL3 and emitted a console login prompt'
                                                                    if [ "${AMD64_TRANSFER_LOGIN_REEXEC_CHECK:-no}" = yes ]; then
                                                                        grep -Fxq 'NATIVE: REAL GETTY LOGIN REEXEC CPL3' "$out/seen"
                                                                        echo 'PASS: actual getty exec replaced its root and entered the login ELF in CPL3'
                                                                        if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
                                                                            grep -Fxq 'NATIVE: REAL LOGIN SHELL REEXEC CPL3' "$out/seen"
                                                                            grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$out/512.auth-result"
                                                                            echo 'PASS: ordinary bootqa login entered real shell and returned UID 1001'
                                                                        fi
                                                                    fi

                                                                fi
                                                                grep -Fxq "NATIVE: REAL RUNCOM REPEATED CHILD EXEC CPL3 OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL DYNAMIC ROOT RESERVATION REUSED" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM PS CPL3 KERNEL GATE" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM GETDENTS REPLY OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM RCORDER CPL3 KERNEL GATE" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM RCORDER PIPE STAT OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM SYSENV PARAMETER COPY OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM STTY TERMINAL IOCTL OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM PM WALL CLOCK UPDATE OK" "$out/seen"
                                                                grep -Fxq "NATIVE: REAL RUNCOM PRINTROOT CPL3 KERNEL GATE" "$out/seen"
                                                            fi
                                                            for marker in 'REAL SHELL RUNCOM OPEN REQUEST' 'REAL SHELL RUNCOM OPEN REPLY OK' 'REAL SHELL RUNCOM READ REQUEST' 'REAL SHELL RUNCOM PROBE VERIFIED' 'REAL SHELL RUNCOM CONTENT VERIFIED' 'REAL SHELL RUNCOM READ REPLY OK' 'REAL SHELL VERIFIED /etc/rc' 'REAL SHELL VERIFIED /etc/rc.subr' 'REAL SHELL VERIFIED /etc/rc.conf' 'REAL SHELL STARTUP PIPE OK' 'REAL SHELL TWO CHILDREN REAPED'; do
                                                                grep -Fxq "NATIVE: $marker" "$out/seen"
                                                            done
                                                        fi
                                                    else
                                                        boot 512 'NATIVE: REAL INIT CHILD SHELL STARTED'
                                                    fi
                                                    for marker in 'REAL CHILD EXEC REQUEST DELIVERED' 'REAL CHILD VFS EXEC FORWARDED' 'REAL CHILD VM EXEC STAGE REQUEST' 'REAL CHILD VM EXEC IMAGE STAGED OK' 'REAL CHILD PM NEWEXEC RECEIVED' 'REAL CHILD VM EXEC COMMIT REQUEST' 'REAL CHILD VFS EXEC REPLY OK' 'REAL CHILD SYS_EXEC SHELL ENTRY PUBLISHED' 'REAL CHILD SHELL CPL3 KERNEL GATE'; do
                                                        grep -Fxq "NATIVE: $marker" "$out/seen"
                                                    done
                                                elif [ "${AMD64_TRANSFER_INIT_EXEC_STAGE_CHECK:-no}" = yes ]; then
                                                    boot 512 'NATIVE: REAL INIT CHILD EXEC STAGED OLD ROOT RETAINED'
                                                    grep -Eq 'VM: native exec image and caller stack verified, detached pages released \([1-9][0-9]* pages\)' "$out/seen"
                                                    for marker in 'REAL CHILD EXEC REQUEST DELIVERED' 'REAL CHILD VFS EXEC FORWARDED' 'REAL CHILD VM EXEC STAGE REQUEST' 'REAL CHILD VFS EXEC STAGE REFUSED REPLACEMENT'; do
                                                        grep -Fxq "NATIVE: $marker" "$out/seen"
                                                    done
                                                else
                                                    boot 512 'NATIVE: REAL INIT FORK CHILD RUNNING OK'
                                                fi
                                                for marker in 'REAL INIT MIB ROOT NODE CREATED' 'REAL INIT MIB ROOT PATH NODE CREATED' 'REAL INIT MIB SECURELEVEL READ OK' 'REAL INIT PM FORK REQUEST DELIVERED' 'REAL INIT VM FORK REQUEST DELIVERED' 'REAL INIT FORK SEPARATE ROOT AND LEAVES OK' 'REAL INIT VM FORK REPLY OK' 'REAL INIT VFS FORK REPLY OK' 'REAL INIT FORK PARENT PID REPLY OK' 'REAL INIT FORK CHILD ZERO REPLY OK' 'REAL INIT CHILD IPC DELIVERED' 'REAL INIT POSTROOT SIGNALS AND CLOSE OK'; do
                                                    grep -Fxq "NATIVE: $marker" "$out/seen"
                                                done
                                            fi
                                        else
                                            boot 512 'NATIVE: REAL INIT POSTROOT SIGNALS AND CLOSE OK'
                                        fi
                                        grep -Fxq 'NATIVE: REAL ROOT MFS AND INIT CONSOLE ACCESS OK' "$out/seen"
                                        grep -Fxq 'NATIVE: REAL INIT SIGNAL HANDLERS REGISTERED' "$out/seen"
                                        grep -Fxq 'NATIVE: REAL INIT SIGNAL MASK SET' "$out/seen"
                                        grep -Fxq 'NATIVE: REAL INIT STANDARD DESCRIPTORS CLOSED' "$out/seen"
                                    else
                                        boot 512 'NATIVE: REAL ROOT MFS AND INIT CONSOLE ACCESS OK'
                                    fi
                                    grep -Fxq 'NATIVE: REAL INIT PID1 ROOT IDENTITY OK' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL MFS ROOT READSUPER REPLY OK' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL MFS CONSOLE LOOKUP REPLY OK' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL INIT CONSOLE ACCESS REPLY OK' "$out/seen"
                                    # Normal startup may remain inside the admitted heap reserve.
                                    # The separate extension marker is emitted only when actually used.
                                    grep -Fxq 'NATIVE: REAL VFS BRK REPLY OK' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL RS MACHINE INFO REPLY VERIFIED' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL VFS ACTIVE ANON PAGE MAPPED' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL MFS ACTIVE ANON PAGE MAPPED' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL DS ACTIVE ANON PAGE MAPPED' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL VFS ACTIVE ANON PAGE UNMAPPED' "$out/seen"
                                    grep -Fxq 'NATIVE: REAL VFS GUARD MMAP REPLY OK' "$out/seen"
                                else
                                    boot 512 'NATIVE: REAL INIT PID1 ROOT IDENTITY OK'
                                fi
                                grep -Fxq 'NATIVE: TWELVE REAL BOOT IMAGES ADMITTED' "$out/seen"
                                grep -Fxq 'NATIVE: REAL INIT CPL3 KERNEL GATE' "$out/seen"
                                grep -Fxq 'NATIVE: REAL INIT UID0 REPLY DELIVERED' "$out/seen"
                                grep -Fxq 'NATIVE: REAL INIT PID1 REPLY DELIVERED' "$out/seen"
                                grep -Fxq 'NATIVE: REAL TTY UART IRQ3 IRQ4 INIT OK' "$out/seen"
                            else
                                boot 512 'NATIVE: REAL TTY UART IRQ3 IRQ4 INIT OK'
                            fi
                            grep -Fxq 'NATIVE: REAL PM VFS MFS MEMORY INIT OK' "$out/seen"
                            grep -Fxq 'NATIVE: REAL TTY UART IRQ3 HANDLED' "$out/seen"
                            grep -Fxq 'NATIVE: REAL TTY UART IRQ4 HANDLED' "$out/seen"
                            grep -Fxq 'NATIVE: REAL TTY FRESH INIT RESPONSE OK' "$out/seen"
                            grep -Fxq 'NATIVE: REAL TTY RS INIT ACK DELIVERED' "$out/seen"
                            grep -Fxq 'NATIVE: REAL MEMORY EMPTY STATE TABLE OK' "$out/seen"
                            grep -Fxq 'NATIVE: REAL TTY EMPTY STATE TABLE OK' "$out/seen"
                            grep -Fxq 'NATIVE: REAL VM ALL ACTIVE BOOT ROOT PERMISSIONS OK' "$out/seen"
                        else
                            boot 512 'NATIVE: REAL PM VFS MFS MEMORY INIT OK'
                        fi
                        grep -Fxq 'NATIVE: REAL PM VFS AND MFS INIT OK' "$out/seen"
                        grep -Fxq 'NATIVE: REAL MEMORY OWN IPC RESET OK' "$out/seen"
                        grep -Fxq 'NATIVE: REAL MEMORY FRESH INIT RESPONSE OK' "$out/seen"
                        grep -Fxq 'NATIVE: REAL MEMORY RS INIT ACK DELIVERED' "$out/seen"
                    else
                        boot 512 'NATIVE: REAL PM VFS AND MFS INIT OK'
                    fi
                    grep -Fxq 'NATIVE: REAL PM VFS BOOT TABLE SYNC OK' "$out/seen"
                    grep -Fxq 'NATIVE: REAL MFS VM BRK REPLY OK' "$out/seen"
                    grep -Fxq 'NATIVE: REAL MFS FRESH INIT RESPONSE OK' "$out/seen"
                    grep -Fxq 'NATIVE: REAL MFS RS INIT ACK DELIVERED' "$out/seen"
                else
                    boot 512 'NATIVE: REAL PM VFS BOOT TABLE SYNC OK'
                fi
                grep -Fxq 'NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK' "$out/seen"
                grep -Fxq 'NATIVE: REAL PM BOOT TABLE DELIVERED TO VFS' "$out/seen"
                if [ "$#" -ge 12 ]; then
                    grep -Fxq 'NATIVE: ELEVEN REAL SERVICE IMAGES ADMITTED' "$out/seen"
                    grep -Fxq 'NATIVE: EFI SERIAL CONSOLE PARAMS VERIFIED' "$out/seen"
                fi
            else
                boot 512 'NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK'
            fi
            grep -Fxq 'NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED' "$out/seen"
            grep -Fxq 'NATIVE: REAL VM RS GRANT COPIED' "$out/seen"
            grep -Fxq 'NATIVE: REAL VM SEF INIT ASYNC ACCEPTED' "$out/seen"
            grep -Fxq 'NATIVE: REAL RS PM QUANTUM VERIFIED' "$out/seen"
            grep -Fxq 'NATIVE: REAL RS PM PRIVILEGE RELEASE VERIFIED' "$out/seen"
        else
            boot 512 'NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED'
        fi
        grep -Fxq 'NATIVE: REAL RS BOOT METADATA RETURNED TO USER' "$out/seen"
        grep -Fxq 'NATIVE: REAL RS CPL3 KERNEL GATE' "$out/seen"
        grep -Fxq 'NATIVE: REAL RS WHOAMI REPLY VERIFIED' "$out/seen"
        grep -Fxq "NATIVE: REAL RS FILTER RESET VERIFIED" "$out/seen"
        grep -Fxq "NATIVE: REAL RS GRANT TABLE VERIFIED" "$out/seen"
        grep -Fxq "NATIVE: REAL RS CLOCK HZ VERIFIED" "$out/seen"
        grep -Fxq "NATIVE: REAL RS BOOT IMAGE VERIFIED" "$out/seen"
        grep -Fxq 'NATIVE: REAL VM AND RS IMAGES ADMITTED' "$out/seen"
        if [ "$#" -ge 5 ]; then
            grep -Fxq "NATIVE: REAL VM RS PM VFS IMAGES ADMITTED" "$out/seen"
            if [ "$#" -ge 8 ]; then
                grep -Fxq "NATIVE: SEVEN REAL SERVICE IMAGES ADMITTED" "$out/seen"
                if [ "$#" -ge 10 ]; then
                    grep -Fxq "NATIVE: NINE REAL SERVICE IMAGES ADMITTED" "$out/seen"
                    if [ "$#" -ge 11 ]; then
                        grep -Fxq "NATIVE: TEN REAL SERVICE IMAGES ADMITTED" "$out/seen"
                    fi
                fi
            fi
        fi
    else
        if [ "${AMD64_TRANSFER_BUILD_ONLY:-no}" = yes ]; then
            echo 'PASS: actual firmware test kernel with real VM entry checks linked (no guest execution)'
            exit 0
        fi
        boot 512 'NATIVE: REAL VM INITIAL SERVICES ADMITTED'
    fi
    grep -Fxq 'NATIVE: REAL VM CPL3 KERNEL GATE' "$out/seen"
fi
