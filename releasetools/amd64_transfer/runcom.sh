#!/bin/sh
# Host-model qualification using the same service builders as EFI CI.
set -eu
umask 077
# build.sh exports its own make flags. The staged SDK recipes set theirs.
unset MAKEFLAGS MAKEOBJDIR MAKEOBJDIRPREFIX MACHINE MACHINE_ARCH TOOLDIR USETOOLS BUILDID MINIX_IPC_PAYLOAD MINIX_EXPECTED_IPC_PAYLOAD
[ "$#" = 2 ] || exit 2
case "$2" in 56|120) ;; *) exit 2;; esac
unset X86_VM_INSTALL_EXPORT_DIR AMD64_TRANSFER_GETTY_CHECK AMD64_TRANSFER_LOGIN_REEXEC_CHECK AMD64_TRANSFER_AUTH_SHELL_CHECK AMD64_TRANSFER_AUTH_SECRET_FILE AMD64_TRANSFER_RS_IMAGE_CHECK
case "${AMD64_RUNCOM_PHASE:-files}" in
    files) ;;
    completion|getty|reexec|auth)
        export AMD64_TRANSFER_RUNCOM_EXIT_CHECK=yes
        export AMD64_TRANSFER_RUNCOM_INIT_WAIT_CHECK=yes
        export AMD64_TRANSFER_RS_IMAGE_CHECK=yes
        if [ "$AMD64_RUNCOM_PHASE" = getty ] || [ "$AMD64_RUNCOM_PHASE" = reexec ] || [ "$AMD64_RUNCOM_PHASE" = auth ]; then
            export AMD64_TRANSFER_GETTY_CHECK=yes
        fi
        if [ "$AMD64_RUNCOM_PHASE" = reexec ] || [ "$AMD64_RUNCOM_PHASE" = auth ]; then
            export AMD64_TRANSFER_LOGIN_REEXEC_CHECK=yes
            if [ "$AMD64_RUNCOM_PHASE" = auth ]; then export AMD64_TRANSFER_AUTH_SHELL_CHECK=yes; fi
        fi;;
    *) echo "Invalid AMD64 runcom phase" >&2; exit 2;;
esac
cd "$(dirname "$0")/../.."
root=$(pwd -P)
case "$1" in /*) ;; *) exit 2;; esac
case "$(uname -s)" in
FreeBSD)
    case "$(uname -r)" in
    15.2-RELEASE*|15.[3-9]-RELEASE*|1[6-9].*-RELEASE*) ;;
    *) echo "FreeBSD 15.2-RELEASE or later required" >&2; exit 2;;
    esac;;
esac
for cmd in cc ld m4 qemu-system-x86_64; do command -v "$cmd" >/dev/null; done
for rom in CODE VARS; do
    test -r "${OVMF_DIR:-/usr/share/OVMF}/OVMF_${rom}_4M.fd" ||
        { echo "Missing OVMF $rom firmware" >&2; exit 2; }
done
mkdir -p "$1"
out=$(cd "$1" && pwd -P)
case "$out/" in "$root/"*) echo "Use an external -O directory" >&2; exit 2;; esac
work=$(mktemp -d "$out/amd64-ipc$2.XXXXXXXX")
echo "AMD64 runcom output $work"
export X86_IPC_PAYLOAD=$2
sdk=$work/sdk
nb=$work/nb/nbmake
init=$work/init
vm=$work/services
mkdir "$work/nb"
sh releasetools/bootstrap_nbmake.sh "$work/nb"
X86_HEADERS_EXPORT_DIR="$sdk" sh releasetools/test_x86_native_install_headers.sh "$nb" --host-check
grep -qx "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $2" "$sdk/ELF64/minix/ipc_abi_config.h"
sh releasetools/test_x86_nonexec_stack_sources.sh "$sdk"
sh releasetools/test_x86_static_segments.sh
sh releasetools/test_amd64_vm_stats_inline.sh
sh releasetools/test_x86_native_ahci_driver.sh "$nb" "$sdk"
sh releasetools/test_x86_native_random_driver.sh "$nb" "$sdk"
sh releasetools/test_x86_native_install_utils.sh "$nb" "$sdk"
sh releasetools/test_install_utility_bytes.sh
sh releasetools/test_install_durable_metadata.sh
sh releasetools/test_install_root_identity.sh
sh releasetools/test_minix_install_sizeup.sh "$sdk"
sh releasetools/test_minix_partition_geometry.sh "$sdk"
sh releasetools/test_ahci_bounds.sh
sh releasetools/test_ahci_open_close.sh
sh releasetools/test_ahci_startup.sh
sh releasetools/test_ahci_quiesce.sh
sh releasetools/test_x86_acpi_resource_gate.sh
sh releasetools/test_amd64_ahci_data_probe.sh
sh releasetools/test_amd64_ahci_guest_probe.sh
sh releasetools/test_verify_minix_installed_sata.sh
sh releasetools/test_x86_native_boot_image.sh "$sdk"
sh releasetools/test_x86_native_loader.sh "$sdk"
sh releasetools/test_amd64_ps_live.sh "$sdk"
sh releasetools/test_amd64_printroot.sh
sh releasetools/test_amd64_rtc_io.sh
sh releasetools/test_rtc_calendar.sh
sh releasetools/test_amd64_ramdisk_size.sh
sh releasetools/test_amd64_wc_stream.sh
sh releasetools/test_amd64_file_mmap.sh
sh releasetools/test_vm_metadata_census.sh
sh releasetools/test_vm_vfs_request_state.sh
sh releasetools/test_vm_positional_peek.sh
sh releasetools/test_fsdriver_builtin_peek.sh
sh releasetools/test_lmfs_peek_status.sh
sh releasetools/test_amd64_canonical_cache.sh
sh releasetools/test_vm_file_page_ownership.sh
sh releasetools/test_amd64_native_file_leaf_lifecycle.sh
sh releasetools/test_vm_file_io_completion.sh
sh releasetools/test_vm_prefix_unmap.sh
sh releasetools/test_amd64_stripped_service.sh
sh releasetools/test_amd64_native_pagefault.sh
cc -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_directory_io.c -o "$work/directory-io-test"
cc -std=c17 -Wall -Wextra -Werror -Iminix/servers/pm \
    releasetools/test_amd64_exec_queue.c -o "$work/exec-queue-test"
"$work/exec-queue-test"
"$work/directory-io-test"
sh releasetools/test_rcorder_startup.sh
sh releasetools/test_rc_boot_params.sh
sh releasetools/test_rc_boot_lifecycle.sh
sh releasetools/test_setup_media_arch.sh
sh releasetools/test_rs_exec_image_read.sh
sh releasetools/test_amd64_rs_native_image.sh
sh releasetools/test_amd64_rs_vm_image.sh
sh releasetools/test_amd64_detached_discard.sh
sh releasetools/test_rs_service_lifecycle.sh
sh releasetools/test_rs_publication_status.sh
sh releasetools/test_vfs_sync_status.sh
sh releasetools/test_reboot_transaction.sh
sh releasetools/test_lmfs_writeback_status.sh
sh releasetools/test_mfs_durable_sync.sh
sh releasetools/test_vnd_flush_status.sh
sh releasetools/test_rs_request_bounds.sh
sh releasetools/test_rs_staged_input.sh
sh releasetools/test_rs_state_ownership.sh
sh releasetools/test_rs_edit_transaction.sh
sh releasetools/test_priv_update_validation.sh
sh releasetools/test_amd64_rs_restrict.sh
sh releasetools/test_amd64_rs_sched_handoff.sh
sh releasetools/test_amd64_rs_anon.sh
sh releasetools/test_amd64_mfs_grant_direction.sh
sh releasetools/test_amd64_native_frame_roles.sh
sh releasetools/test_amd64_init_anon.sh
sh releasetools/test_amd64_exec_retirement.sh
sh releasetools/test_amd64_fork_topology.sh
sh releasetools/test_amd64_anon_publication.sh
sh releasetools/test_amd64_exec_vm_reap.sh
sh releasetools/test_amd64_vm_import_prefix.sh
sh releasetools/test_amd64_vm_replica_gate.sh
sh releasetools/test_minix_getcwd.sh
sh releasetools/test_minix_printf_builtin.sh
sh releasetools/test_vfs_last_dir_path.sh
sh releasetools/test_vfs_open_truncation.sh
sh releasetools/test_minix_sh_output.sh
sh releasetools/test_minix_sh_printf_combined.sh
MINIX_SH_OUTPUT_SANITIZE=1 sh releasetools/test_minix_sh_printf_combined.sh
sh releasetools/test_minix_sh_format.sh
MINIX_SH_FORMAT_SANITIZE=1 sh releasetools/test_minix_sh_format.sh
sh releasetools/test_minix_cat_write.sh
sh releasetools/test_minix_gzip_compress.sh
sh releasetools/test_amd64_gzip_heap_budget.sh
sh releasetools/test_amd64_archive_gzip_diag.sh
sh releasetools/test_minix_pax_restore.sh
sh releasetools/test_amd64_archive_pax_diag.sh
sh releasetools/test_amd64_random_stage.sh
sh releasetools/test_random_aes_alignment.sh
sh releasetools/test_amd64_archive_append_diag.sh
sh releasetools/test_amd64_archive_restore_probe.sh
sh releasetools/test_amd64_archive_empty_matrix.sh
sh releasetools/test_amd64_archive_scratch.sh
sh releasetools/test_amd64_login_reexec_probe.sh --pipe
sh releasetools/test_amd64_archive_exec.sh
sh releasetools/test_amd64_getty_gate.sh
cc -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_pm_runctl.c -o "$work/pm-runctl-test"
"$work/pm-runctl-test"
sh releasetools/test_amd64_vm_rs_priv.sh "$sdk"
sh releasetools/test_amd64_pm_boot_param.sh "$sdk"
sh releasetools/test_amd64_startup_io.sh "$sdk"
cc -std=c17 -Wall -Wextra -Werror -Ireleasetools \
    releasetools/test_amd64_runcom_diag.c -o "$work/runcom-diag-test"
"$work/runcom-diag-test"
cc -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_root_pool.c -o "$work/root-pool-test"
"$work/root-pool-test"
AMD64_BMAKE_KERNEL_EXPORT_DIR="$work/kernel" sh releasetools/test_amd64_kernel_bmake.sh "$nb" "$sdk"
sh releasetools/test_amd64_efi_identity.sh
AMD64_BMAKE_EFI_EXPORT_DIR="$work/efi" sh releasetools/test_amd64_efi_bmake.sh "$nb" "$sdk"
AMD64_BMAKE_EFI_PROFILE=installed sh releasetools/test_amd64_efi_bmake.sh "$nb" "$sdk"
bios_probe_status=0
sh releasetools/test_amd64_bios_transfer.sh "$nb" "$sdk" || bios_probe_status=$?
sh releasetools/test_x86_native_vfs_exec_grants.sh "$sdk"
sh releasetools/test_amd64_vfs_exec_identity.sh
sh releasetools/test_amd64_pm_exec_serial.sh "$sdk"
sh releasetools/test_amd64_pm_fork_prepare.sh
sh releasetools/test_amd64_vfs_fork_ownership.sh
case "${AMD64_DEV_MEDIA_CHECK:-no}" in
    no) ;;
    yes) export X86_INIT_HOST_MEDIA_TOOLS=yes;;
    *) exit 2;;
esac
X86_INIT_HOST_TOOLS_EXPORT_DIR="$work/tools" sh releasetools/test_x86_native_terminal_generators.sh "$nb" "$sdk"
if [ "${AMD64_DEV_MEDIA_CHECK:-no}" = yes ]; then
    sh releasetools/test_pax_install_archive.sh "$work/tools/nbpax"
fi
private=$(mktemp -d "$work/private.XXXXXXXX")
trap 'rm -rf "$private"' EXIT
trap 'exit 1' HUP INT TERM
cc -std=c17 -Wall -Wextra -Werror releasetools/amd64_transfer/new_login_test_verifier.c -lcrypt -o "$private/generate"
if [ "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes ]; then
    "$private/generate" "$private/password" > "$private/verifier"
    export AMD64_TRANSFER_AUTH_SECRET_FILE="$private/password"
else
    "$private/generate" > "$private/verifier"
fi
test "$(wc -c < "$private/verifier")" -eq 61
export X86_LOGIN_ROOT=yes X86_LOGIN_HASH_FILE="$private/verifier" X86_TTY_LINK=yes
export X86_STARTUP_UTILITIES=yes X86_AHCI_DATA_PROBE=yes X86_INSTALL_UTILITIES=yes
X86_INIT_GETTY=yes X86_INIT_SHELL=yes X86_INIT_EXPORT_DIR="$init" \
    sh releasetools/test_x86_init_link_prefix.sh "$nb" "$sdk" 64 "$work/tools/nbyacc" "$work/tools/nblex"
# The qualification app is linked but not added to the existing RAM root.
# Do not run it until a dedicated disposable AHCI disk and the production
# storage service are independently qualified and present in the guest.
test -s "$init/ahci_data_probe.elf"
"${NM:-nm}" -P "$init/ahci_data_probe.elf" > "$work/ahci-probe-symbols"
for sym in pread pwrite ioctl; do
    grep -Eq "^$sym [TW] " "$work/ahci-probe-symbols"
done
grep -aFq 'MINIX_AHCI_INITIAL_READ_OK' "$init/ahci_data_probe.elf"
grep -aFq 'MINIX_AHCI_READ_WRITE_FLUSH_OK' "$init/ahci_data_probe.elf"
grep -aFq 'MINIX_AHCI_PERSISTED_READ_OK' "$init/ahci_data_probe.elf"
if grep -aFq 'HOST_AHCI_COMPLETE_IMAGE_VERIFIED' "$init/ahci_data_probe.elf"; then
    echo 'Host fixture binary unexpectedly linked for MINIX' >&2
    exit 1
fi
# Verify actual ELF64 links for the separate installer tools, without
# adding them to the qualification login root.
for app in devsize partition repartition gptsetup cdprobe mkfs_mfs dd cmp stat cp ln pax gzip; do
    test -s "$init/$app.elf"
done
sh releasetools/stage_amd64_shell_root.sh --installer "$init"
sh releasetools/test_amd64_userland_loader.sh --installer "$sdk" "$init/install-tools"
sh releasetools/test_amd64_install_stage.sh "$init"
sh releasetools/stage_amd64_shell_root.sh "$init"
for app in devsize partition repartition gptsetup cdprobe mkfs_mfs dd cmp stat cp ln pax gzip; do
    test ! -e "$init/install/$app.elf"
done
test ! -e "$init/install/ahci_data_probe.elf"
export X86_QUALIFICATION_USERLAND="$init/install"
case "${X86_ARCHIVE_GUEST_CHECK:-no}" in
    no) ;;
    yes) test "${AMD64_TRANSFER_AUTH_SHELL_CHECK:-no}" = yes || exit 2
         export X86_QUALIFICATION_INSTALL_TOOLS="$init/install-tools"
         test -s "$init/file_mmap_probe.elf"
         test ! -e "$init/install/file_mmap_probe.elf"
         export X86_QUALIFICATION_FILE_MMAP="$init/file_mmap_probe.elf"
         export X86_VM_INSTALL_EXPORT_DIR="$work/installer-services";;
    *) exit 2;;
esac
sh releasetools/test_amd64_userland_loader.sh "$sdk" "$X86_QUALIFICATION_USERLAND"
X86_STORAGE_LINK=yes X86_STORAGE_LINK_EXPORT_DIR="$work/storage-services-$X86_IPC_PAYLOAD" \
    X86_RANDOM_LINK=yes X86_VM_BOOT_EXPORT_DIR="$vm" \
    sh releasetools/test_amd64_vm_production_support_link.sh "$nb" "$sdk" --minc-partial-host
(cd "$work/storage-services-$X86_IPC_PAYLOAD" && sha256sum -c SHA256SUMS)
for app in acpi ahci devman pci; do
    test ! -e "$vm/$app.elf"
done
sh releasetools/check_amd64_embedded_mfs.sh "$vm/memory.elf" "$vm/imgrd.mfs"
media_status=0
if [ "${AMD64_DEV_MEDIA_CHECK:-no}" = yes ]; then
    sh releasetools/test_amd64_dev_media_inputs.sh "$work/tools/nbmakefs" "$work/efi/BOOTX64.EFI" \
        "$work/kernel/kernel" "$vm" "$init/init.elf" && \
    sh releasetools/build_amd64_dev_media.sh "$work/tools/nbmakefs" "$work/efi/BOOTX64.EFI" \
        "$work/kernel/kernel" "$vm" "$init/init.elf" "$work/dev-media" both \
        && sh releasetools/test_amd64_dev_media.sh "$work/dev-media" || media_status=$?
fi
# Independently boot the real uninstrumented NBMake kernel and twelve
# services by way of the native BIOS loader. No disk or release image is
# involved. On the authenticated lane, use only its private job-local
# disposable account, not a real user password. Still run the EFI gate
# even if this independent BIOS runtime qualification encounters a blocker.
bios_status=0
AMD64_BIOS_TRANSFER_KERNEL="$work/kernel/kernel" \
    AMD64_BIOS_TRANSFER_SERVICES="$vm" AMD64_BIOS_TRANSFER_INIT="$init/init.elf" \
    AMD64_BIOS_TRANSFER_PASSWORD_FILE="${AMD64_TRANSFER_AUTH_SECRET_FILE:-}" \
    AMD64_BIOS_ARCHIVE_CHECK="${X86_ARCHIVE_GUEST_CHECK:-no}" \
    sh releasetools/test_amd64_bios_transfer.sh "$nb" "$sdk" || bios_status=$?
installer_status=0
if [ "${X86_ARCHIVE_GUEST_CHECK:-no}" = yes ]; then
    # Fresh BIOS boot with exact same service identities except the MEMORY
    # module whose checked root contains only the native installer fixture.
    sh releasetools/check_amd64_embedded_mfs.sh "$X86_VM_INSTALL_EXPORT_DIR/memory.elf" "$X86_VM_INSTALL_EXPORT_DIR/imgrd.mfs"
    AMD64_BIOS_TRANSFER_KERNEL="$work/kernel/kernel" \
        AMD64_BIOS_TRANSFER_SERVICES="$X86_VM_INSTALL_EXPORT_DIR" AMD64_BIOS_TRANSFER_INIT="$init/init.elf" \
        AMD64_BIOS_TRANSFER_PASSWORD_FILE="$AMD64_TRANSFER_AUTH_SECRET_FILE" \
        AMD64_BIOS_ARCHIVE_CHECK=installer AMD64_BIOS_SATA_SCRATCH=yes \
        sh releasetools/test_amd64_bios_transfer.sh "$nb" "$sdk" || installer_status=$?
fi
export AMD64_TRANSFER_SEF_CHECK=yes AMD64_TRANSFER_INIT_CHECK=yes
export AMD64_TRANSFER_BOOT_HEAP_CHECK=yes AMD64_TRANSFER_MEMORY_RESET_CHECK=yes
export AMD64_TRANSFER_TTY_IRQ_CHECK=yes AMD64_TRANSFER_ROOTFS_CHECK=yes
export AMD64_TRANSFER_INIT_POSTROOT_CHECK=yes AMD64_TRANSFER_INIT_FORK_CHECK=yes
export AMD64_TRANSFER_INIT_EXEC_COMMIT_CHECK=yes AMD64_TRANSFER_INIT_RUNCOM_CHECK=yes
export AMD64_TRANSFER_SHELL_ELF="$init/install/sh.elf"
export AMD64_TRANSFER_GETTY_ELF="$init/install/getty.elf"
export AMD64_TRANSFER_LOGIN_ELF="$init/install/login.elf"
unset AMD64_TRANSFER_BUILD_ONLY AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK
efi_status=0
sh releasetools/amd64_transfer/test.sh "$sdk" "$vm/vm-boot.elf" "$vm/rs.elf" "$vm/pm.elf" \
    "$vm/vfs.elf" "$vm/ds.elf" "$vm/sched.elf" "$vm/mib.elf" "$vm/pfs.elf" "$vm/mfs.elf" \
    "$vm/memory.elf" "$vm/tty.elf" "$init/init.elf" || efi_status=$?
printf 'Independent BIOS transfer, BIOS real kernel and EFI qualification exit status: %s %s %s\n' "$bios_probe_status" "$bios_status" "$efi_status"
printf 'Independent development USB and ISO media status: %s\n' "$media_status"
test "$bios_probe_status" = 0
test "$bios_status" = 0
printf 'Independent BIOS installer-only qualification exit status: %s\n' "$installer_status"
test "$installer_status" = 0
test "$efi_status" = 0
test "$media_status" = 0
