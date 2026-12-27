# AMD64 kernel IPC boot in QEMU

Extract the entire amd64-efi-kernel-ipc artifact. Run `sh run-core.sh`
in the extracted directory with QEMU and a matching OVMF firmware pair.
Set OVMF_CODE and OVMF_VARS for custom firmware locations. The optional
UEFI_ROM environment variable selects a combined firmware file instead.
Only the split OVMF configuration is exercised in CI. The script uses a
temporary FAT directory and one emulated CPU. No host disk is attached.

The serial monitor starts at `amd64> ` after the initial echo program.
Try `help`, `ps`, `ticks`, `echo hello` and `halt`. Use Ctrl-A X in
the QEMU terminal to exit the emulator after the guest stops.

## What runs

After ExitBootServices the loader transfers control to a freestanding ELF64
payload. The first eight pages of its reservation are supervisor RX. The
remaining 120 pages hold zero-initialized kernel tables with RW/NX permissions.
Both private page tables cover these regions. Each user task sees only its
own RX code and writable NX stack as user-accessible pages.

The payload activates the GDT, TSS and IDT, calls proc_init and arch_proc_init,
and schedules a console and a client using enqueue, dequeue and pick_proc.
IRQ0 runs through irq_handle with a 100 Hz PIT callback. Exceptions report
a fatal error on a separate stack. The trap adapter dispatches RECEIVE,
SENDREC and SEND through do_ipc. Only the two designated peers can exchange
messages. The user console writes one character at a time through the adapter.
The write buffer crosses address spaces via a bounded kernel copy. A second
entry in the client image runs the monitor with a cleared stack and fresh
registers after bin/echo completes. The monitor reads COM1 via a polling
trap with an interruptible wait. The two programs are trusted inputs.

## Reproduction and limits

Use the installed compact (56-byte payload) ELF64 SDK produced by
releasetools/test_x86_native_install_headers.sh. From the repository root
with X86_HEADERS_EXPORT_DIR pointing to the SDK parent of ELF64, run

```sh
export X86_HEADERS_EXPORT_DIR
PAIR_OUT="$PWD/core-out" sh releasetools/test_amd64_efi_smoke.sh --qemu-core
```

Use a new output directory. The Linux runner requires GCC, binutils, Python 3,
OVMF and QEMU. The three fresh boots cover Q35 with 256 and 6144 MiB and
i440fx with 512 MiB. The host checks both denied IPC requests, ordered boot
messages, process states, a fresh random echo, invalid input, counter progress
and halt. The original --qemu-pair mode remains separate.

This is a fixed two-process environment. The firmware path bypasses kmain,
the service ELF loader and the full timer accounting and preemption path.
There is no general page-fault recovery, VM, RS, PM, VFS, TTY, filesystem,
init, authentication or POSIX shell. The console occupies the VFS slot only
within this profile. Use the image solely in an isolated emulator. Full
acceptance still requires booting a mounted root with the production services,
logging in and running commands from that filesystem.
