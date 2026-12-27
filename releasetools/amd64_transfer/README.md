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

The CI probe is a small freestanding ELF linked with the kernel script. It
checks the new stack, CR3, initialized data, BSS and VM file alias. The
service filenames hold separate copies of the fixture for allocation and
ordering tests only. No service is executed. The missing VM case must return
before ExitBootServices. A successful probe halts after the serial marker.
Use the separate --qemu-core target for the interactive low-address monitor.
