# AMD64 kernel link imports: diagnostics and native helpers

This increment is based on the verified #552 commit
`8f207eca82846c97ab624d03c3cf0a0e96e8d09b`. It is not a full kernel link
or an installation image.

The common debug implementation is included in the actual kernel core
qualification. The native process diagnostic now supplies the full-width
page-table-root argument, and its following arguments match the format.
The existing NetBSD bounded string concatenation routine and existing MINIX
interrupt timestamp sampler are selected by the native kernel NBMake graph.
The sampler uses explicit 32-bit halves, preserving the existing sample
format and legacy i386 object code. The native helper obtains both halves
from the actual timestamp implementation. The common idle helper uses the
existing native interrupt/idle instruction sequence; it is not executed in
a host test.

Both 56- and 120-byte IPC payload profiles compile and relocatably link
using the real kernel units and NBMake support archive. The baseline
inventory was 29 unresolved strong imports after linking the archive.
The new inventory is 26; `get_randomness`, `halt_cpu` and
`print_proc_recursive` are now supplied by real production objects.
The support archive has 20 real objects and resolves 21 of 47 core imports.
The two remaining linker-defined names `usermapped_end` and
`usermapped_nonglo_start` remain intentionally visible in the relocatable
inventory and are defined by the native linker script; this is not proof
of a complete executable.

Both profiles passed the existing kernel core, support, process initialization
and scheduler checks, plus bounded strlcat, timestamp split and full-bin
sample checks and exact native diagnostic formatting of a synthetic process.
The hardware timestamp rate is a fixture in the host samples; the provider
itself and source graph are real. No privileged halt was executed on the host.
An i386 strict compile of the original versus updated timestamp sampler
produced byte-identical ELF32 objects.

Reproduce with the existing installed native header SDKs and real NBMake:

    NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk-56
    NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk-120

The remaining architecture-specific syscall, memory, process context,
FPU, signal, tracing, shutdown and diagnostic providers must be completed
and tested before lifting the full-link guard. No full guest boot or
installation has been qualified by this increment.
