# Native AMD64 firmware transfer

Run `sh releasetools/amd64_transfer/test.sh "$sdk"` on Ubuntu 24.04 with the
staged MINIX ELF64 headers under `$sdk/ELF64`, GCC, binutils, QEMU and OVMF.
The script builds a temporary FAT volume and isolates the variable store for
each guest. It never uses an installed disk.

The EFI application opens the filesystem associated with its loaded image.
The root contains kernel, ds, rs, pm, sched, vfs, memory, tty, mib, vm, pfs,
mfs and init in the order expected by the native boot table. The loader
accepts trusted little-endian x86-64 ELF inputs up to 64 MiB per file.
It checks the kernel layout separately and leaves service segment validation
to the service loader. Files, tables, stack and handoff are backed by EFI
loader data below 4 GiB. Successful transfer switches to an independent
four-level CR3 and calls the linked high-half entry with interrupts masked.

## What the six boots prove

1. At 512 and 6144 MiB a small probe checks the new stack, CR3, initialized
   data, BSS and VM file alias. All service files are separate probe copies.
2. At both memory sizes the kernel ELF starts at amd64_native_kernel_entry.
   The real pre-entry, kmain, cstart, proc_init and arch_boot_proc reserve
   memory, load an ELF64 fixture in the VM slot and build its initial stack.
   The test-only MINIX_AMD64_VM_BOOT_TEST hook stops before arch_post_init.
   It invokes the same startup queue release as bsp_finish_booting. Only
   the admitted VM can lose both memory inhibits. The original boot root
   must be active during mapping checks. The test requires pick_proc to
   select VM, validates the user frame, and checks that every other
   service remains inhibited.
3. For each of those two kernel boots the test dispatches the fixture once
   with IF clear. User code checks argc, argv, ps_strings, data and BSS,
   then enters a test interrupt gate through the TSS stack. Success requires
   the expected user CS, SS, SP, code range and cookie, the VM CR3, and a
   switch back to the original kernel CR3. Repeated switches in the same
   direction must fail. The final marker is
   `NATIVE: VM FIXTURE CPL3 AND KERNEL RETURN OK`.
4. A zero ELF entry passes the firmware file checks but must fail in the
   kernel before VM publication. A missing VM file must fail in firmware
   before ExitBootServices.

The test links its own serial diagnostics, minimal C runtime and descriptor
setup. Only the fixture runs in userspace. The production VM server, normal
scheduler loop, system calls, other services, root filesystem and login remain
outside this test. The full native link guard stays enabled. The separate
--qemu-core target exercises the low-address monitor.

## Address-space ownership

Only use amd64_kernel_boot_switch_vm during serialized single-CPU startup
with interrupts masked, unchanged pinned tables and supervisor mappings.
Both pools have independent bounds. The kernel checks the active root on
each transition. The service root deliberately lacks its own writable page
table alias. Return to the boot root before using vm_lookup or p_cr3_v.
Run sh releasetools/test_x86_native_cr3.sh "$sdk" and
sh releasetools/test_x86_initial_vm_boot.sh "$sdk" for host-side checks.
