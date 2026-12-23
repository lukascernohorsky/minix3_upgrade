# Experimental amd64 EFI entry smoke test

[Czech](AMD64-BOOT-SMOKE.cs.md)

This isolated development test is a first, deliberately small step toward a native
amd64 MINIX boot. It is not a kernel, release or installer. It does not relax the
`build.sh` amd64 qualification gate or change the i386 build or bootloader.

## Run

With an x86-64 GCC and GNU binutils (ELF x86-64 and i386pep emulations):

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-only
```

This compiles the freestanding native ELF64 object with warnings as errors,
links a native ELF64 executable (without interpreter or unresolved imports),
and links the same object as the PE32+ application that x64 UEFI requires. The
script validates both formats, the EFI entry RVA and the base relocation table.
These checks are not execution proof.

For runtime qualification, install `qemu-system-x86_64` and non-Secure-Boot
OVMF firmware, including the matching variable-store image. On Debian/Ubuntu
these are provided by the `qemu-system-x86` and `ovmf` packages. Run:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu
```

If the matching firmware pair is not at a standard location, specify it with
`OVMF_CODE` and `OVMF_VARS` (both required). `QEMU` can select an alternate
QEMU executable. The fixture automatically selects TCG and one vCPU; it uses
no real disk or network and cleans up its own temporary volume, copied firmware
variables and QEMU process. It must observe the exact serial line
`MINIX AMD64 EFI SMOKE: ENTRY` within 90 seconds. Missing tools, missing firmware,
failed build, or missing marker is a failure, never a successful skipped test.

The native entry uses the x64 UEFI calling convention and checks a relocated
native pointer before printing the marker. It runs under firmware ownership;
it does not exit boot services. Although an ELF64 executable is linked and
validated from its object, UEFI executes the corresponding PE32+ application,
not the ELF executable. The experiment is for QEMU only, not a physical PC.

## Next steps

The next boot stage must load and enter a distinct native ELF64 MINIX kernel,
with validated ELF64 load ranges, explicit firmware exit and kernel-owned
memory initialization. Then bring up kernel-specific VM, interrupt and context
interfaces and finally the native services and IPC. The current i386 EFI loader
still targets the established ELF32 kernel. A successful smoke marker therefore
must not be described as a successful native MINIX kernel boot.
