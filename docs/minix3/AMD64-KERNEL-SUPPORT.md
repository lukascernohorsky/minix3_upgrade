# Native AMD64 kernel support objects

[Česky](AMD64-KERNEL-SUPPORT.cs.md)

The AMD64 object-only kernel graph selects existing production MINIX and
NetBSD string/memory primitives, the standalone libsa formatter, MINIX
assertion reporting, CPU accounting and timer queue routines. The explicit
subset lives in `minix/kernel/Makefile.amd64-support.inc`, not in a second
implementation of these routines. It is built with the kernel's calling
convention and general-register-only/no-red-zone options. i386 continues
to use its existing sources and unpaged-object graph.

The formatter sends output to the real kernel `kputc`, which uses the
kernel diagnostic buffer; assertions call the real kernel `panic`, whose
shutdown, architecture reset and stack trace require the remaining native
architecture work. A separate freestanding Linux x86-64 fixture tests the
formatter and assertion logic with private test-only sinks, not real boot
or hardware console delivery. Those fixture sinks cannot enter the kernel
link: the relocatable test requires the production core's definitions.

For each of the 56- and 120-byte AMD64 IPC payload profiles, the local host
qualification compiles all 18 source objects with the actual NBMake graph
using installed MINIX headers, inspects ELF64 and disassembly, archives the
objects, and links them into the actual relocatable kernel core. It requires
that the expected 18 unresolved imports disappear without introducing any
new imports. The matching i386 graph remains unchanged. It also executes
memory alignment/overlap, string boundaries, 64-bit diagnostic formatting,
timer rollover and CPU-accounting initialization checks without host libc.

```sh
NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk
```

The SDK must be a staged header tree produced by
`releasetools/test_x86_native_install_headers.sh` (with `X86_IPC_PAYLOAD=56`
or `120`). The test reads the installed payload identity. The kernel-core
workflow runs both profiles sequentially on the same runner, not two extra
runners. Host-model GCC qualification is not a native MINIX Clang release
build, a complete kernel link, firmware boot, or a full system test. The
full AMD64 kernel remains fail-closed pending the architecture entry/MMU/
linker and remaining native system dependencies.
