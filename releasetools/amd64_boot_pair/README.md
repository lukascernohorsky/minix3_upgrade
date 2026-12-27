# Experimental amd64 boot with two user contexts

For the interactive kernel IPC profile see [CORE.md](CORE.md).


From a Linux x86-64 checkout with GCC, binutils, QEMU and OVMF, run

```sh
PAIR_OUT="$PWD/pair-output" sh releasetools/test_amd64_efi_smoke.sh --qemu-pair
```

Use a new empty output directory. The script creates EFI/BOOT/BOOTX64.EFI
and serial logs for independent Q35 (256 and 6144 MiB) and i440fx
(512 MiB) boots. Each guest has its own OVMF variables and a temporary
EFI volume. Use --build-pair to build without QEMU. The artifact is for
emulation only. It stops after the client exits and has no login prompt.

The EFI loader enters a relocation-free bootstrap after ExitBootServices.
The two separately linked RX modules come from bin/echo/echo.c with
minix/lib/libc/sys/write.c and a small console receiver. The build compares
each image at two link addresses and embeds its text bytes. The bootstrap
sets up two independent four-level roots and a kernel-only interrupt stack.
Each context has one user RX page and one private RW/NX stack. Interrupt
0xf4 captures the native AMD64 general registers and hardware frame.
The synchronous dispatcher copies a bounded write to the waiting receiver,
switches CR3 and returns with IRETQ. Only the receiver can request UART
output. The test checks the actual output and six completed replies.

This path uses a small freestanding C runtime, the compact write layout
and a dedicated dispatcher. It does not initialize production kmain,
the scheduler, VM, RS, PM, VFS, TTY or init. External interrupts are
masked and the programs are trusted, fixed build inputs. Production
acceptance requires the real ELF loader, service grants and endpoints,
timer and fault handlers, root filesystem and a fresh login on a booted
disk. Keep the existing --qemu-native-user check independent.
