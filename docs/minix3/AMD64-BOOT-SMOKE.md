# Experimental amd64 EFI and ELF64 payload smoke test

[Czech](AMD64-BOOT-SMOKE.cs.md)

This isolated development test is a deliberately small step toward native
amd64 MINIX boot. It is not a kernel, release or installer. It does not relax
`build.sh`'s amd64 qualification gate or change the i386 build or bootloader.

## Run

With x86-64 GCC and GNU binutils (ELF x86-64 and i386pep emulations):

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-only
```

This builds a separate freestanding, position-independent ELF64 payload with
one read/execute segment, no interpreter, dynamic relocations or unresolved
imports. It embeds this *known test image* in the native EFI loader object
and links the latter as ELF64 and PE32+ (the format used by x64 UEFI).
The script verifies these formats and the EFI entry and DIR64 relocation.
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
variables and QEMU process. Within 90 seconds it must observe these exact
serial lines **in order**:

```text
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 ELF64 PAYLOAD: ENTRY
MINIX AMD64 ELF64 PAYLOAD: RETURN
```

Missing tools, missing firmware, failed build, or missing markers is a failure,
never a successful skipped test. The EFI entry uses the x64 UEFI calling
convention. It validates the embedded test ELF header and its one-page segment,
allocates one firmware-owned loader-code page, copies that segment, invokes
the SysV payload entry, and frees the page after the payload returns. The
payload emits its own marker and returns a checked test value. It is independent
of the EFI entry. Arbitrary ELF files, other segment layouts and external media
are not accepted by this test. No firmware memory-protection change is made.

## Next steps

Firmware still owns boot services and memory. The next boot stage must load
and enter the actual native ELF64 MINIX kernel, with a production loader,
explicit firmware exit and kernel-owned memory initialization. Then bring up
kernel-specific VM, interrupt and context interfaces and finally native
services and IPC. The current i386 EFI loader still targets the established
ELF32 kernel. A successful smoke must not be described as a successful native
MINIX kernel boot. The experiment is for QEMU only, not a physical PC.
