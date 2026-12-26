# Native 32-bit and 64-bit MINIX 3

**English** | [Čeština](ARCHITECTURE.cs.md)

[Build](BUILD.md) · [Testing](TESTING.md) · [README](../../README.md)

## Target choice

The long-term goal is two native builds from one source tree:

| Selection | Build machine / architecture | Kernel and services | Qualification |
|---|---|---|---|
| 32 | i386 / i386 | ELF32, 32-bit x86 | Existing development target; keep all current CI tests |
| 64 | amd64 / x86_64 | ELF64, native 64-bit x86 | Partial port and isolated qualification; full build selection still stops before building |

The ASUS Eee PC 1000H with Atom N270 uses the 32-bit build. The existing
x64 EFI loader runs as a 64-bit firmware program but loads an ELF32 MINIX
kernel; that is not a native 64-bit MINIX system.

The existing NetBSD-style POSIX-shell `build.sh` selects the machine
and CPU architecture with `-m` and `-a`, bootstraps bmake and the
cross-toolchain, then uses the Makefiles to build tools and release sets.
No Python build wrapper is used.

From the source root, after preparing required sources as in [BUILD.md](BUILD.md):

```sh
sh build.sh -m i386 -a i386 target-check
sh build.sh -U -u -m i386 -a i386 -O ../obj.i386 \
  -D ../obj.i386/destdir.i386 -j 2 -V USE_JEMALLOC=no -V HAVE_GOLD=no tools
sh build.sh -U -u -m i386 -a i386 -O ../obj.i386 \
  -D ../obj.i386/destdir.i386 -j 2 -V USE_JEMALLOC=no -V HAVE_GOLD=no release
```

The architecture is selected explicitly (the `-a` argument is usually
deduced from `-m`). The amd64 port is developed separately from i386.
The original `arch/x86_64` branch is historical; the active draft stack
follows `arch/x86_64-night-2026-12-24` with tests on
`tests/minix-amd64-clang-*`.
The following command is a readiness check, not a 64-bit build:

```sh
sh build.sh -m amd64 -a x86_64 target-check
```

Until native amd64 is qualified, `build.sh` reports the missing port
components and refuses its build operations before bootstrapping bmake.
No fallback to i386 or misleading x86_64 artifact is allowed. Once ready,
the plan is to build in separate object, destination, tools and release
directories (for example `-O ../obj.amd64 -D ../obj.amd64/destdir.amd64
-T ../obj.amd64/tools -R ../obj.amd64/releasedir`). Keep the existing i386
image names; reserve `minix_x86_64` for validated ELF64 releases.
The isolated architecture workflow qualifies the development contract and
known EFI payload, while the separate native x86 Clang host-toolchain
workflow builds selected native SDK components and host cross-tools.
Neither qualifies the full native AMD64 release. See the
[verified experimental status](AMD64-BOOT-SMOKE.md).

## What must be ported

At the #411 draft, the explicit `build.sh` readiness check still reports
five missing inputs: the native kernel `Makefile.inc` and `kernel.lds`,
the native VM `pagetable.h`, native MINIX `ipcconst.h`, and the native
libc syscall `sys/Makefile.inc`. The existing libsys/libc manifests and
machine-header directory do not qualify their complete implementations.
The readiness gate remains in effect.

Source inspection in `test/full-e2e` at commit
[`cd7c692`](https://github.com/lukascernohorsky/minix3_upgrade/tree/cd7c6920fc27a23267151e4fa43a151d99d4845e)
showed that MINIX-specific kernel, VM, libc/libsys and machine headers
at that historical checkpoint had i386 and ARM implementations, not x86_64. The NetBSD
userland tree contains some x86_64 libc routines, and build.sh knows the
NetBSD amd64/x86_64 machine pair, but `sys/arch/amd64` was absent and
the MINIX toolchain naming explicitly used elf32. These inherited pieces
are a useful starting point, not a buildable native port.

The IPC envelope is explicitly defined as 64 bytes, with an 8-byte header
and a 56-byte payload. Compile-time assertions now also pin the endpoint,
message type and payload offsets without changing existing i386 layout. The host data-model test compiles **actual
existing payload definitions** as both ELF32 and ELF64 objects, with no
guest or multilib runtime required. For example:

| Payload | i386 | x86_64 LP64 |
|---|---:|---:|
| mess_1 | 56 B | 56 B |
| mess_3 | 56 B | 64 B |
| mess_4 | 56 B | 56 B |
| mess_7 | 56 B | 56 B |
| mess_u64 | 56 B | 56 B |
| mess_9 | 56 B | 80 B |
| mess_10 | 56 B | 56 B |
| mess_vmmcp_reply | 56 B | 56 B |

The following paragraphs record the historical qualification stages.
The compact experimental production size census is 256/256 for both i386 and AMD64.
Pathname and mount metadata now have actual native representations;
the former five oversized payloads now fit, while native IPC runtime is not qualified.

The first incremental migration reuses reserved payload space in five
structures for native-width pointers and longs. LP64 alignment is explicit
and i386 member offsets remain unchanged. The test verifies sizes, member
offsets and widths under both data models and compiles the complete i386
IPC header. Remaining types (including mess_2, mess_3 and mess_9) need further
audit; mixed-bitness IPC compatibility is not provided.

The next increment ports twelve native kernel/service payloads:
scheduler accounting, SYS_FORK, SYS_TRACE, SYS_UMAP, block-driver
requests, PM exec, groups, itimer, mcontext, ptrace, rusage and signal
requests. Native addresses, lengths and long values retain the machine
width; endpoint/grant IDs and other fixed-width fields keep their original
width. It checks all meaningful member offsets and widths of these
payloads in both data models. The same offset checks compile with the
complete production i386 header. In total the host probe covers 20
payload layouts (17 migrated, one already width-independent, two
deliberately still recorded as incompatible). This does not qualify
native 64-bit IPC or port the actual kernel routines.

The third increment ports sixteen more IPC payloads for file systems,
VFS, character/socket drivers, gcov and the VM cache. Sizes and pointers
remain native-width; grant and endpoint IDs remain 32-bit, and device
and inode numbers remain 64-bit. Existing i386 offsets are unchanged.
The host test now covers 36 payloads (33 migrated, one previously
width-independent and two still incompatible), and compiles ten actual
i386 source files that use these interfaces. Native LP64 service code
still needs review; for example, mess_vm_vfs_mmap uses explicit 32-bit
addresses and is intentionally not changed here.

These results are not a 64-bit kernel test. There are 256 asserted message
payload types in this snapshot; audit every field and all protocol users,
including pointer and length conversions. Do not remove the assertions
or truncate addresses to make an LP64 build compile.

## Initial amd64 machine headers

The port now has partial native C/ABI headers in `sys/arch/amd64/include`
derived from the existing NetBSD headers: ANSI types, limits, fixed-width
integers, byte order, virtual and physical address types. Real
`sys/types.h` and `sys/stdint.h` compile as ELF32 and ELF64 with strict
warnings, including a negative check that amd64 headers reject an i386
compiler data model. The 36 IPC layout checks now use the real target C
types on both architectures instead of hand-written substitutes for the
fundamental typedefs. The complete LP64 IPC header, machine/kernel
interfaces, CPU context, native boot and release are not ready; the
`build.sh` qualification gate remains active.

Native `inttypes.h` formats for GCC and compilers that supply format
macros, ELF64 metadata and the shared x86 floating-point header are now
available. Host checks use `-Wformat=2 -Werror` for printf/scanf formats,
native ELF structure sizes, the actual object class and machine, and
all 38 relocation numbers in the existing LLVM table. This describes
the object format, not a loader, relocation engine, or 32-bit process
compatibility on a 64-bit kernel.

The common native address and vector ABI now lives in
`<minix/addr_types.h>`, independent of the legacy Multiboot and interrupt
headers. The public `<minix/type.h>` still includes it. Compile checks
use the real header on both targets and verify endpoint/grant widths,
copy vectors, VM map vectors and I/O vectors, including offsets and
sizes. Historical click counts remain 32-bit pending the VM audit;
this does not establish a native amd64 VM or driver runtime.

Native amd64 floating-point headers now expose the existing shared x86
math and IEEE definitions and the 32-byte x87/SSE environment expected
by the in-tree x86-64 libm. The actual libm fenv implementation compiles
as ELF64 with strict warnings and runs a host user-space smoke test of
rounding modes, exception flags, and environment restoration. ELF32
header layout is also checked; this is not yet a target libm build or
proof of kernel FPU context switching.

An initial amd64 ELF assembler header now supplies native user-space
entry, alignment, symbol-size and alias directives. Twenty-two existing
x86-64 libc arithmetic, string and byte-order assembly sources compile
as genuine ELF64 objects; a host smoke test exercises representative
leaf functions and LP64 arithmetic. The i386 assembler is unchanged
and its existing `abs.S` also compiles. Kernel, standalone and
profiling assembly are explicitly rejected until separately ported;
no syscall or kernel entry is implemented by this header.

The complete common MINIX `type.h` and `const.h` now compile on both
data models. Legacy Multiboot and interrupt header inclusion is retained
for the existing architectures, but not imported into native amd64
common declarations. The amd64 MINIX header install target supplies
the x86 tick configuration and the existing 4 KiB click unit. Native
click-to-byte conversion widens before shifting; tests cover an
ordinary address above 4 GiB, native machine/signal/kernel-information
data layouts and the historical clock offsets. The actual paging,
timer, interrupt, signal and boot backends remain unported.

Fifteen further libc-to-VFS payloads (file I/O, metadata, link paths,
fcntl/ioctl, statvfs and unmount) use native addresses and lengths
while preserving 32-bit file descriptors, flags and IDs, 64-bit
file offsets/devices, and every i386 offset. There are now 51 actual
payload layout checks (48 migrated, one previously native, two still
incompatible) and 24 i386 production consumers compile. Mount and
inline-path messages still require a separate protocol redesign;
the full native message header remains unqualified.

Ten more payload layouts cover select and socket operations, process
information, clock requests, wait4, the RTC service and svrctl.
Native addresses, lengths and long values use the LP64 width, while
fixed IDs, descriptors, flags and socket address lengths stay 32-bit.
The host checks now cover 61 actual layouts (58 migrated, one already
native and two incompatible) and compile 35 production i386 consumers.
This preserves the old i386 wire layout; it does not qualify mixed ABI
or execution of the native services.

Ten more payload layouts cover System V semaphore and shared-memory
requests, brk, shared-memory unmap, and system information. Native
key_t, pointers and byte lengths follow the target data model; existing
32-bit IDs, flags and the semaphore operation count retain their widths.
The latter still needs a separate caller/semantic audit before native
runtime qualification. All i386 offsets are unchanged. The host checks
now cover 71 actual layouts (68 migrated, one already native, two still
incompatible) and 46 production i386 consumers. Native service execution
and full-message ABI qualification remain outstanding.

The native amd64 libc jump-buffer header is now installed by the
machine-header manifest. Its definitions follow the pinned NetBSD 11
source (sys/arch/amd64/include/setjmp.h, commit
654655e59c0a07a220db08a3e12954e2dd33b064), with a native LP64-only guard.
The actual public jump-buffer declarations compile for both models, and
the existing amd64 non-signal-saving libc routine passes host smoke tests
at -O0 and -O2. Signal-aware jump and context restoration are not yet
qualified. Seven actual extended-precision classification/constant libc
sources per architecture also compile; the amd64 host test checks
ordinary finite, signed zero, subnormal, infinite and NaN values.
These are user-space host checks, not a native MINIX libc or boot test.

Seven additional native IPC layouts now cover clock requests/replies,
file timestamps, system-control reply/information and VM resource usage.
LP64 addresses, lengths, signed status and native long fields keep their
full widths; clock seconds remain 64-bit, while grant IDs, endpoint IDs,
file descriptors and flags stay 32-bit. All i386 offsets are unchanged.
Host tests now check 78 actual payload layouts (75 migrated, one already
native, two incompatible) and compile 62 production i386 consumers.
This does not qualify execution of native services or widen existing
fixed-width protocol fields.

The native amd64 disk-label header now follows pinned NetBSD 11
(sys/arch/amd64/include/disklabel.h, commit
654655e59c0a07a220db08a3e12954e2dd33b064), with the native LP64-only
guard and existing host-tool exception. Tests compile the actual public
disk-label definitions for ELF32/ELF64, check the unchanged 404-byte
partition metadata extent and field offsets, and distinguish the legacy
i386 disk-minor mapping from native amd64 numbering. The native structure
has four trailing padding bytes; those are not persistent metadata.
The existing libutil checksum implementation compiles on both targets and
its amd64 host test uses only an ordinary in-memory valid label. This
does not qualify disk I/O, installation or any storage driver on amd64.

The existing common native amd64 libc atomic assembly now implements the
byte and word compare-and-swap operations declared by the public userland
atomic header. The new entry points are userland-only; i386 code and
kernel-specific paths are unchanged. The actual atomic assembly sources
compile with fatal warnings for ELF32 and ELF64. Native amd64 host smoke
tests exercise ordinary 8/16/32/64-bit compare-and-swap, addition,
long-width swap, and memory barriers. This qualifies neither kernel
atomic operations nor target libc startup or MINIX service execution.

The existing native amd64 signal-aware jump assembly now builds with
the ELF PIC call macro and aligns the caller stack before invoking the
signal-mask function. The actual i386 and amd64 sources compile as
ELF32/ELF64 objects. Native host checks exercise ordinary setjmp/longjmp
and sigsetjmp/siglongjmp with and without saving a mask, at -O0/-O2,
against a local ABI-boundary fixture that verifies call alignment and
balanced mask save/restore. This is not the native MINIX PM signal path:
target signal delivery, actual context restoration by the kernel and
native libc startup still require qualification.

Seven further native IPC payload layouts now preserve LP64 addresses and
lengths for mmap, VM information/reference queries, endpoint information,
socket path and profiling requests. The existing i386 field offsets and
widths, 64-bit file offset, 32-bit endpoint/grant/descriptor fields, and
56-byte payload extent remain unchanged. Current tests check 85 actual
layout definitions (82 migrated, one already native, two incompatible),
plus 70 real i386 production consumers. The separate VM-to-VFS mmap
protocol still carries explicitly 32-bit address fields; that protocol
and native service behavior require further work before qualifying mmap
on amd64, in particular addresses beyond 4 GiB.

Native amd64 public signal and machine-context storage declarations now
allow ordinary libc signal-set code to compile using actual target headers.
The data definitions follow pinned NetBSD 11 amd64 mcontext.h, signal.h
and frame_regs.h (commit 654655e59c0a07a220db08a3e12954e2dd33b064), but do
not import NetBSD-specific context flags, kernel frame definitions,
XSAVE semantics or legacy MINIX sigreturn. The explicit userland-only
guards reject kernel and incorrect data models. Actual ELF32/ELF64
declarations and libc sigsetops.c compile; amd64 host checks exercise only
ordinary signal-set operations in local memory. Current i386 MINIX
ucontext storage is 784 bytes including its existing magic/flags, not
the historical NetBSD 776; the same amd64 total size does not imply
mixed-bitness compatibility. Native signal delivery and kernel context
restoration still require a separately qualified protocol.

Six more VFS-to-filesystem request payloads now preserve LP64 byte and
pathname lengths for block read/write, create, getdents, link, mkdir
and mknod. Their existing device/inode IDs, grant IDs, mode and uid/gid
widths and all i386 field offsets remain unchanged; only unused data
space and LP64 alignment were adapted. The lookup payload remains a
separate protocol redesign because its native fields cannot fit in 56
bytes even without padding. There are now 91 selected layout/offset
checks (88 migrated, one already native, two incompatible) and 71 actual
i386 production consumer compilations.

A separate exhaustive size census checks all 256 actual payload
declarations for ELF32/ELF64: 256/256 fit in the i386 payload, 216/256
fit in the amd64 payload and 40 currently exceed it. Every remaining
exception has an explicit exact expected size in the regression script.
The temporary census replaces assertions only in its generated probe;
the production 56-byte payload assertions and complete i386 header test
are unchanged. Fitting the envelope alone does not qualify every field
or caller, and the complete native message ABI remains unqualified.

Ten more ordinary memory-operation IPC definitions now use native-width
addresses and byte lengths for VM mapping/unmapping/remapping, address
queries, scalar/vector copy and memory fill/map requests. Existing
endpoint/grant IDs and explicitly fixed-width counters retain their
32-bit widths; every i386 field offset is unchanged. This is a data
layout migration only; kernel authorization, memory-management semantics,
DMA and behavior of target services are unchanged and are not qualified
by these host checks. The permanent census now records 256/256 i386
payloads fitting in 56 bytes, 226/256 amd64 payloads fitting, and 30
exact tracked size exceptions. There are 101 selected layout/offset
checks (98 migrated, one already native, two incompatible) and 80
actual i386 production consumer compilations.

An additional nine signal-context and service-lifecycle payloads retain
their i386 offsets and fixed identifiers, while native pointer and address
fields fit the 56-byte amd64 envelope by reusing unused padding. The
production size assertions remain unchanged. The exhaustive census now
records 256/256 i386 and 235/256 amd64 payloads fitting, with 21 exact
size exceptions. There are 110 selected layouts (107 migrated, one already
native, two incompatible), and 94 actual i386 consumer compilations.
These layout and compile checks do not qualify native context restoration,
service restart behavior, mixed-model IPC, or native boot.

Four additional information and diagnostic payloads qualify the native
data layout: firmware information, diagnostic buffer, system information
and PCI BAR metadata. Their i386 offsets and fixed-width fields are
unchanged, including the 32-bit BAR base and flags; this does not add
64-bit BAR addressing or qualify firmware, diagnostic or PCI runtime.
The full census now has 239/256 amd64 payloads fitting in 56 bytes,
17 exact exceptions, and 256/256 i386 payloads fitting. Selected layout
checks total 114 (111 migrated, one already native, two incompatible),
with 99 actual i386 consumer compilations.

Two additional driver I/O data layouts now fit the native 56-byte
envelope, preserving all i386 field offsets and existing fixed-width
request, endpoint and vector-count fields. The data-layout change
adds no I/O operations or access permissions and does not qualify
hardware runtime. The exhaustive size census is 241/256 amd64 and
256/256 i386 payloads fitting, with 15 exact native exceptions. The
selected layout checks total 116 (113 migrated, one already native,
two incompatible), and 106 actual i386 consumer source compilations.

Three more payloads fit natively: process startup, remote MIB dispatch
and driver registration. The latter two put native-width fields first
only on LP64, retaining all original identifiers, lengths, versions and
eight driver domains. All i386 offsets and types remain unchanged. The
census now records 244/256 amd64 and 256/256 i386 payloads fitting,
12 exact exceptions, 119 selected layouts (116 migrated, one already
native, two incompatible) and 109 actual i386 consumer compilations.

Seven of the remaining payloads have more than 56 bytes of actual
fields, even without alignment holes: the three generic legacy layouts
2, 3 and 9, sysctl, mount, path and filesystem lookup. A future design
review must select a native protocol representation for larger data
without narrowing pointers, removing meaningful fields or changing i386.
Native sender and receiver changes must be coordinated; their compatibility
and ordinary target operation must be verified before enabling the ABI.
The other five exceptions remain explicitly tracked for separate review.
These layout changes do not qualify native process startup, MIB dispatch
or driver registration at runtime.

The five remaining payloads whose existing fields fit have now passed
layout checks with LP64 padding changes only. The original authority,
request meanings, endpoints, field widths and i386 offsets are unchanged;
no control or diagnostic operation is exercised by these compile checks.
The census now records 249/256 amd64 and 256/256 i386 payloads fitting,
seven exact size exceptions, 124 selected layouts (121 migrated, one
already native, two incompatible), and 117 actual i386 consumer source
compilations.

For the seven genuinely oversized layouts, the preferred design to
review is to retain the fixed 64-byte message envelope and introduce an
explicitly versioned native representation for larger data, using the
existing checked data-transfer mechanism where appropriate. A per-message
review should establish the full required widths, object ownership,
lifetime, completion rules, and ordinary error handling; it should
qualify both native sender and receiver and preserve the i386 ABI.
Alternatively a new envelope would require separate whole-system ABI
review. Neither proposal is implemented here. Production size assertions
remain in force, and complete native IPC and runtime remain unqualified.

A first review-only candidate is the oversized pathname payload. The
existing sender retains the address even for an inline path, so the
proposed fixed 64-byte data record retains the full 64-bit address and
length, 32-bit flags and mode, and all 40 inline bytes. A separate
56-byte descriptor shape carries version and record size; its reference
remains reserved and has no assigned interpretation. The test fixture
checks exact offsets with real ELF32 and ELF64 objects and verifies
byte preservation on the x86-64 host without dereferencing any value.
No production declaration, message number, sender or receiver has changed.
The original pathname message is still 56 bytes on i386 and 64 on amd64;
its selected offset checks bring the total to 125 (121 migrated, one
already native, three incompatible), and its actual i386 clients bring
the compilation total to 124. The census remains 249/256 amd64. Native
transport, record ownership and lifetime, existing authorization and
receiver error handling must be reviewed together and tested before any
runtime activation. Mixed-width IPC remains unsupported.

A second review-only candidate covers mount metadata. Its fixed
72-byte record retains the 32-bit flags, four complete 64-bit lengths
and four complete 64-bit address values. The separate 56-byte
descriptor has the same proposed version and size shape, with the
reference reserved and unassigned. Both candidate fixtures now compile
against actual target headers as ELF32 and ELF64 and pass host
byte-preservation checks; no address is dereferenced or filesystem
operation performed. Actual legacy mount payload offsets are verified
(56 bytes i386, 96 amd64), increasing selected checks to 126 (121
migrated, one already native, four incompatible) and actual i386
consumer compilations to 125. The production census remains 249/256
amd64, 256/256 i386; two of seven oversized records have only proposed
representations, not production migrations.

Before a mount transport can be activated, review its record ownership
and lifetime through completion and error paths, preservation of all
original data meanings and existing authorization, and coordination of
its native sender and receiver. Assign no protocol number or reference
semantics until that review and subsequent isolated target tests pass.
The current i386 ABI and runtime gate are unchanged.

The verified stable i386 CI #103 commit d7c50d99ba10e271c847ea8fd411e12
is now included in the independent amd64 integration history, without
changing the stable i386 branch. The imported RNG, console, USB2 and
ALE host fixtures run in the isolated architecture workflow; seven
portable production driver cores additionally compile to real ELF32
and ELF64 objects using the respective target headers. Neither object
compilation nor CPU-only fixture success qualifies native device runtime,
DMA, IRQs, service IPC or hardware activation. The full native release
gate remains in force.

A third review-only candidate covers filesystem lookup metadata. A
72-byte data record retains the two original 64-bit inode IDs, all
three native length fields at 64 bits, the flags, grant and user/group
identifiers at their actual fixed widths, and all eight inline bytes.
The 56-byte descriptor reference remains reserved and unassigned.
The test uses actual MINIX identifier types and compiles as ELF32
and ELF64, with a host byte-preservation check. These numeric samples
have no authority; no lookup, credential, grant or transfer operation
is performed. The original lookup payload is still 56 bytes on i386
and 72 on amd64; explicit old offsets bring selected checks to 127
(121 migrated, one already native, five incompatible). Both original
i386 consumers already compile in the 125-consumer suite.

Before a native lookup protocol can be activated, review preservation
of the existing data and authority meanings, ownership and lifetime,
completion and error handling and coordinated native participants.
The test-only shape defines no runtime protocol or reference semantics.
Three of seven oversized layouts now have candidate representations;
production size census remains 249/256 amd64 and 256/256 i386.

A fourth review-only candidate covers system information (sysctl)
metadata. The proposed fixed 80-byte record retains three complete
64-bit address values, both complete 64-bit lengths, the 32-bit
name count and all eight original signed 32-bit inline name entries.
The reference in its 56-byte version and size descriptor remains
reserved and unassigned. Actual production CTL_SHORTNAME and envelope
constants drive the ELF32/ELF64 regression and the host byte
preservation test. No query, update, dereference or data transfer
is performed. The original sysctl payload remains 56 bytes i386
and 80 bytes amd64; explicit old offsets bring selected checks to
128 (121 migrated, one already native, six incompatible). Existing
libc and MIB consumer sources are both in the 125-consumer suite.

Before activating any native system-information transport, review
existing data meanings and authority, record ownership and lifetime,
completion and error handling and coordinated native participants.
No runtime protocol or reference semantics have been assigned. Four
of seven oversized layouts now have review-only representations;
production size census remains 249/256 amd64 and 256/256 i386.

A fifth review-only candidate covers generic legacy type 3. Its fixed
64-byte data record preserves both 32-bit signed integers, the full
64-bit pointer value, and all 44 inline bytes; a 56-byte descriptor
shape has a reserved unassigned reference. The fixture checks the
actual ELF32 and ELF64 layout and host byte preservation without
dereferencing any value. The original type remains 56 bytes i386
and 64 amd64, and the already counted layout now has explicit field
offset and width checks. The existing IPC alias for the USB
registration name leads to the real i386 libusb source, now also
compiled, increasing the existing consumer suite to 126. No USB
operation, new protocol, production layout or authority is activated.

Before a native representation for this generic type is chosen,
review every actual named use, including aliases, and prefer
message-specific semantics over assigning a single meaning to all
generic fields. Review ownership, lifetime, existing authority and
completion/error handling for each actual sender and receiver.
Five of seven oversized types now have review-only representations,
not production migrations: census unchanged at 249/256 amd64 and
256/256 i386; 128 selected layout checks and 126 i386 consumers.

A sixth review-only candidate covers generic legacy type 9. Its fixed
64-byte data record preserves both unsigned 64-bit fields, all five
signed native long values at 64 bits, and all four signed 16-bit
fields. A separate 56-byte version and size descriptor has a
reserved unassigned reference. Actual ELF32 and ELF64 layout and
host byte preservation are verified using numeric samples only; no
VM, transfer or other operation is performed. The original type
remains 56 bytes i386 and 80 amd64; explicit old offsets and widths
are now checked for all fields. Existing named aliases identify
three real i386 library, VFS and VM consumers, now syntax-compiled
without exercising any operation. The suite contains 129 consumers.

Before a native representation for generic type 9 can be chosen,
review each actual named use, data meanings, existing authority,
ownership and lifetime and coordinated native participants and
completion/error handling. No protocol number or reference semantics
have been assigned. Six of seven oversized types have review-only
representations, not production migrations; size census remains
249/256 amd64 and 256/256 i386, 128 selected layouts and 129
i386 consumers.

The seventh review-only candidate covers generic legacy type 2. Its
fixed 64-byte data record retains the signed 64-bit value, both
signed native long values at 64 bits, the complete 64-bit pointer
value, the full actual 16-byte signal-set storage, all three signed
32-bit integers and the signed 16-bit field. Its separate 56-byte
descriptor reference is reserved and unassigned. Actual ELF32 and
ELF64 objects verify the proposed shape and actual signal-set type;
the host fixture checks every data field and all signal-set bytes as
opaque data. No pointer is dereferenced, signal delivered or device
operation performed. Legacy type 2 remains 56 bytes i386 and 72
amd64 with every original data-field offset and width checked,
bringing selected layouts to 129. Six real i386 PCI library source
files that use the legacy aliases are now syntax-compiled, bringing
the real i386 consumer suite to 135.

All seven oversized types now have review-only representations,
not production migrations. The census remains 249/256 amd64 and
256/256 i386; the seven original production size assertions remain
in force. Before any activation, resolve each actual named message
and participating native sender/receiver, and review original data
meanings and authority, record ownership and lifetime, completion
and error handling, then qualify ordinary isolated target operation.
No protocol numbers or descriptor reference semantics are assigned;
mixed-width IPC and the full native kernel remain unqualified.

A native public `machine/param.h` now supplies the missing userland
machine identity, 4 KiB page units, 16-byte stack alignment and
existing 512-byte disk conversion unit used by the common
`sys/param.h` macros. The reference is NetBSD 11 amd64 param.h
at 654655e59c0a07a220db08a3e12954e2dd33b064; no NetBSD kernel
addresses, CPU limits or VM-layout assumptions are imported. The
header explicitly rejects i386 compiler mode, kernel and standalone
contexts; i386 header and ABI are unchanged. Actual existing libc
`basename.c` and `dirname.c` now compile as ELF32 and ELF64 against
the target headers, and their native objects pass host lexical-only
tests for empty, root, single-component and trailing-slash strings.
No file access, IPC or target runtime is exercised. Native page and
disk unit calculations above 4 GiB are checked without narrowing.
Production IPC census, all seven proposals and runtime gate remain
unchanged.

The existing libc sorting implementation now tests swap alignment
using the native unsigned address type `uintptr_t` rather than
subtracting a null pointer. Ordinary aligned and byte-sized record
sorting behavior and the public i386 ABI are unchanged. Actual
optimized `qsort.c` and `bsearch.c` sources compile against target
headers as ELF32 and ELF64. Native host smoke links these actual
ELF64 objects, sorting signed native-long values above and below
32-bit limits with duplicates, and three-byte records while
preserving associated bytes; ordinary successful and unsuccessful
search cases are checked. No filesystem request, target IPC,
authority or kernel operation is performed. This qualifies the
ordinary library objects and not complete native libc or a
native release. IPC census and runtime gate remain unchanged.

The existing libc radix-64 number conversions `a64l`, `l64a`
and `l64a_r` now explicitly use a 32-bit internal representation
instead of native long width. This follows the
[POSIX a64l/l64a contract](https://pubs.opengroup.org/onlinepubs/9699919799/functions/a64l.html):
encoding ignores bits above 31; decoding extends the sign of the
32-bit result to the native long width. Public function signatures
and the i386 ABI are unchanged. Actual optimized libc sources
compile against target headers as ELF32 and ELF64. Native host
smoke links the actual ELF64 objects and verifies ordinary
zero, single-digit and multi-digit conversions, signed 32-bit
limits, high native-long bits and the reentrant output routine.
No file, IPC or privileged operation is performed. The manpage
now explains the fixed representation. IPC census and runtime
gate remain unchanged.

The public `strings.h` now declares the existing `ffsl` and
`ffsll` library functions under the same NetBSD-source/XSI feature
gate as the pinned NetBSD 11 header (654655e59c0a07a220db08a3e12954e2dd33b064).
No function signature or i386 ABI changes. Actual optimized libc
`ffs`, `ffsl`, `ffsll`, `popcount32` and `popcount64` sources
compile against target headers as ELF32 and ELF64. Public native
function types are compiled in both models, including X/Open 800
visibility; native host smoke invokes the actual ELF64 functions
without compiler builtin substitution, checks ordinary values above
bit 31, the signed high bit, zero, full-width population counts and
native-width aliases. No hardware instruction availability, target
IPC, privilege or kernel runtime is assumed or exercised.
Production IPC census and runtime gate remain unchanged.

Public `string.h` and `wchar.h` now expose the already built libc
`mempcpy`, `strchrnul` and `wmempcpy` interfaces, following their
pinned NetBSD 11 declarations (654655e59c0a07a220db08a3e12954e2dd33b064).
No existing signature or i386 ABI changes. Actual optimized
`mempcpy.c`, `strchrnul.c`, `wmemcpy.c` and `wmempcpy.c` compile
against target headers as ELF32 and ELF64 with fatal warnings and
prototype checks. The host smoke links these actual native objects
and the native memcpy leaf, verifying ordinary byte and wide-character
copying, end pointers, zero-length copying and character search.

The same test entry point additionally invokes an optional compiler
analyzer on 15 actual ordinary libc sources for each model: current
string helpers and earlier lexical path, sorting, searching, radix-64
and bit-operation cohorts. GCC analyzer compilation uses fatal
warnings, no builtin substitution, and verifies each ELF class. On
GCC 14 the 30 analyzer compilations pass without diagnostics. A
compiler lacking that optional pass still must pass the strict
normal compilation and host checks. This is a scoped library analysis,
not a whole-system static review or target runtime qualification.
Production IPC census and runtime gate remain unchanged.

The public `stdlib.h` now declares the existing context-aware
`qsort_r` and `mergesort_r` interfaces, with the same feature
visibility and callback argument order as the pinned NetBSD 11
header (654655e59c0a07a220db08a3e12954e2dd33b064). The existing
mergesort alignment calculations now use `uintptr_t` instead
of null-pointer subtraction. Ordinary valid x86 behavior and
i386 ABI remain unchanged. Actual optimized qsort and mergesort
objects compile with native target headers, fatal warnings and
prototype checks as ELF32 and ELF64. The public qsort_r declaration
also compiles in POSIX.1-2024 feature mode. Native host smoke links
these actual ELF64 objects, exercises separate context cookies and
ascending/descending order with signed long data beyond 32-bit
limits, and verifies stable equal-key ordering for mergesort.
Ordinary host allocator support is used, not target allocation or
IPC. The scoped GCC analyzer cohort extends to 16 ordinary libc
sources per model; all 32 analyzer compilations pass without
diagnostics on GCC 14. Production IPC census and runtime gate
remain unchanged.

The context-aware userland `heapsort_r` extension now shares the existing
heap sort algorithm, matching the NetBSD 11 public signature. The original
heapsort ABI passes its callback through a typed context object; kernel,
standalone and host-tool variants retain their existing callback signatures.
Strict actual ELF32/ELF64 objects, public prototypes, ordinary host sorting
with signed long keys beyond 32 bits and the legacy comparator are tested.
The scoped analyzer now covers 17 actual ordinary libc sources per model.
This remains a host qualification, not target execution.

## Proposed implementation order

1. **Target and ABI:** keep i386 build/output unchanged; add missing
   x86_64 machine/architecture headers and toolchain target. Define
   fixed-width distinct native IPC payload layouts, maintain the 64-byte
   envelope where possible and use grants for larger data. Preserve exact
   i386 wire layout and endpoint/grant semantics. Audit disk/network wire
   formats separately; never change persistent structures merely because
   the machine word size changes.
2. **Long-mode bootstrap:** native EFI ELF64 loader path, 64-bit linker
   script, GDT/TSS/IDT, interrupt/exception frames, syscall entry/return
   and stack alignment. Start with one CPU and an explicit serial smoke
   marker. Do not reuse the i386 ELF32 checks as evidence of ELF64.
3. **VM and IPC:** implement an architecture-specific four-level page-table
   backend, canonical address checks, page permissions and physical frame
   widths; replace native addresses carried by u32_t in generic VM paths
   with checked address types. Then bring up IPC, grants, VM, PM, VFS and
   RS, preserving recovery and isolation.
4. **Native services and drivers:** port the userland C runtime, system-call
   stubs, signals, context switching, ELF64 exec/debug/linking, DMA
   constraints and driver services. Validate initial native 64-bit services
   including login and shell. Support 32-bit applications *inside* the
   64-bit kernel only later, with an explicit compatibility IPC translation
   layer, if required. The separate i386 system remains supported throughout.
5. **Full releases:** produce explicitly distinct ELF64 HDD/ISO/USB images
   and qualification CI. UEFI first, add BIOS path separately. Require
   readelf validation for kernel and boot modules, native root login and
   process memory above 4 GiB, VM/grants and filesystem tests, installer
   safety, RS restart, ACPI and SMP. Run the existing i386 suite on every
   integration too. Enable the 64-bit build selector only after these gates
   are met.

References: [NetBSD build.sh guide](https://netbsd.org/docs/guide/en/chap-build.html), [AMD64 system programming manual](https://docs.amd.com/v/u/en-US/24593_3.44_APM_Vol2)
and [x86-64 System V ABI](https://gitlab.com/x86-psABIs/x86-64-ABI/-/tree/master).

### Shared production build graph (26 December 2026)

The native nbmake configuration is now checked at the release-graph level,
rather than adding a porting task for each NetBSD utility. Run the same
non-building check used before the host Clang build:

```sh
sh releasetools/test_x86_release_build_graph.sh /path/to/nbmake
```

The check queries the actual production Makefiles for both target pairs,
using distinct object, destination and tools paths. It verifies the
tools → distribution directories → includes → libraries → world order;
the startup object manifest with the correct ELF size; the ordering of
csu, libsys, libmthread, libc and dependent libraries; and the shared
ordered SUBDIR manifests in bin, usr.bin, sbin, usr.sbin and libexec.
It does not build or execute any of those programs.

The initial comparison exposed an inherited NetBSD default: MKZFS=yes
on amd64 pulled six CDDL/ZFS libraries into the unqualified MINIX build.
MINIX now defaults to MKZFS=no for both target pairs, preserving explicit
MKZFS=yes for future qualification and the original non-MINIX amd64 default.
The five explicitly i386-only MINIX library selections (libacpi, libhgfs,
libvassert, libvboxfs and libvirtio) remain excluded on amd64 until they
are qualified. This is a build selection change, not ZFS or driver support.

The full release gate remains unchanged. The next prerequisites are the
missing native MINIX kernel/VM/IPC and libc syscall architecture inputs
listed above, then complete native libc/libsys and startup qualification.
Once that interface is operational, build and test the shared userland
as a whole; fix individual utilities only for demonstrated failures.

### Production startup object build

The real `lib/csu` NBMake `all` target exposed one additional build
blocker: it selects both crt0 and gcrt0 even with MKPROFILE=no; the
AMD64 gcrt0 compile attempted to include missing machine/profile.h.
The shared startup source does not use that header's mcount macros.
The AMD64-only include adjustment therefore leaves the actual profiling
calls and unresolved linker references intact, without copying i386
assembly or supplying stand-ins. The mandatory release file list is
unchanged.

The new check builds all eight objects per architecture through the
unmodified production CSU recipes, including genassym, the relocatable
link, objcopy, and the Minix identification note. It verifies the real
manifest, native ELF class, startup globals, and mandatory unresolved
gcrt0 references to monstartup, _mcleanup, __eprol and __etext. The host GCC
source-model lane passes all sixteen objects; before the include fix
i386 passed and AMD64 failed on missing machine/profile.h. Native target
Clang qualification is separate. This does not qualify profiling, the
final startup executable link or actual execution on MINIX.

### Production public-header staging and next libc prerequisite

Both models now run actual NBMake `includes` recipes for the selected
architecture headers, shared x86 and sys headers, and the recursive
MINIX/public/common include tree in independent disposable DESTDIRs.
The host installation adapter performs real file installs and symlink
queries; it is not the final release installation toolchain. The check
repeats the installation and verifies exact installed files and symlink
targets against the evaluated production manifests.

The host-model runs verified **645 i386 and 589 AMD64 regular headers**
and **17 links per architecture**, then compiled an ordinary typed
consumer using only the staged headers and compiler builtin headers.
The inherited sys/soundcard.h link is recorded but its target is not in
this subset. Other tested links resolve inside the stage. Native target
Clang validation is separate. This does not claim a complete sysroot,
the IPC interface or full libc installation.

The next required library in the real release graph is libmthread
(before libc; alongside libsys). A fresh NBMake archive attempt on
actual tracked sources exposed two blockers: host GCC's strict prototype
diagnostic for the inherited makecontext declaration in ucontext.h
(both models), and explicit unsupported-platform errors in AMD64
mthread_thread_init and mthread_thread_reset. Neither diagnostic was
suppressed. Native thread stack/context support and the system interface
must be completed and independently qualified before attempting a full
library or release build. No i386 thread behavior was changed.

### Joined qualification SDK

The native and host-model archive lanes now build the production CSU
objects and installed public-header subset in the same disposable stage
as the checked component libraries. The integration stage joins eight
start objects, the eight separate qualified component/runtime archives
and the rounding object with the header subset for each architecture,
physically moves it, and compares all files and symbolic links to the
actual inputs. No archive is renamed to libc.a, and no source-tree
include fallback is used by the staged client.

The same ordinary typed client first links without target OS imports
against the demand-loaded component libraries. A second relocatable
link adds the real startup objects in their production order and
verifies the startup entry symbols, Minix identification note and
resolved main. The required unresolved references to _libc_init,
_exit, exit and atexit remain visible. In the host-model lane there
are also linker-provided array/symbol references and optional weak
references; these are not a count of missing native OS services.

The fresh host-model NBMake cycle passes all earlier 32 archive markers
and the six new CSU/header/joined SDK markers, for both models. Native
Clang validation is separate. This proves integration of the staged
components, not a finished libc, full userland link, or native boot.

### Archive build integrity and the libmthread dependency

The next native dependency revealed two separate build defects. The
MINIX libc implementation of makecontext already declares a complete
`void (*)(void)` callback prototype, whereas the inherited public
ucontext.h declaration used an unspecified parameter list. The header
now matches the actual MINIX definition; the declaration on other
systems is unchanged. No context or stack implementation was changed.

After that correction, the production i386 libmthread make target
compiled eleven objects, but an initial host build returned success
with an eight-byte empty archive: lorder was missing and GNU tsort did
not accept the BSD -q flag. The old archive recipe hid these tool
failures in command substitution. The MINIX archive recipe now checks
the lorder producer, verifies the complete ordered object inventory
before archiving, and compares actual archive membership before moving
the result into place. lorder preserves failures from its own tools.
With the production toolchain a nonzero tsort result is fatal; in
the host-tool lane only status 1 with a verified complete object list
is tolerated and reported explicitly (GNU tsort emits a complete
ordering and status 1 for cycles). No missing/duplicate objects or
empty archive with nonempty inputs can pass.

The actual NBMake archive fixture checks a real two-object archive
and rejects seven failed/incomplete ordering or member cases. The
production i386 libmthread archive now contains all eleven verified
ELF32 objects, and a strict public-declaration consumer compiles for
both models. After these changes, the fresh host qualification also
passes the entire earlier component SDK suite. AMD64 libmthread still
reports the explicit unsupported-platform errors in its thread stack
initialization/reset routines. No guard was removed, no context logic
was changed, and no thread execution was attempted. Native whole-release
qualification is separate from these build results.

### Native pathname and mount payload migration (production declarations)

The previous review-only pathname and mount proposals retained every original
value simultaneously. A direct review of all 181 tracked C/header/assembly
files in the libc syscall and VFS directories identified the actual
participants instead of adding a new transport: the pathname sender uses
`_loadname` and the receiver selects inline vs. address using the length,
including its terminating NUL. The LP64 production pathname payload
therefore uses alternative storage for the existing 40 inline bytes or
the full native address, without reducing either capacity. The legacy
i386 fields/offsets and dual storage remain unchanged.

Mount requests have four native addresses and four NUL-terminated lengths.
The existing VFS receiver accepts bounded PATH_MAX, LABEL_MAX and FSTYPE_MAX
inputs; its authorization, checking, error order and copy routines remain
unchanged. Native lengths fit in four 32-bit fields, with lengths above
UINT32_MAX represented as that necessarily invalid sentinel (never
wrapped into a valid length or zero-device request). A production assertion
pins all three VFS bounds below the sentinel. All valid lengths and full
addresses retain their meaning. i386 layout is unchanged.

Both actual production payloads are now 56 bytes under ELF32 and ELF64.
The pure native-layout helpers, 40/41-byte path boundary, short/long
transitions, 65,537 ordinary mount lengths and overflow sentinel are tested
without making any syscall. Actual existing i386 senders and receivers
syntax-compile. The actual complete native message header still rejects
five oversized payloads (legacy 2/3/9, sysctl and filesystem lookup) and
the enclosing message assertion. No target execution, native mount,
filesystem access, privilege change or production AMD64 service operation
was attempted. Mixed-bitness IPC and the full native build remain blocked.

### Compact AMD64 IPC experiment (56-byte payload)

All 256 actual production payloads compile at 56 bytes in both target data
models. The complete header compiles at 64 bytes, and asynchronous entries
remain 80 bytes. This is a separate experiment from the 128-byte AMD64
message (120-byte payload) in PR #458.

- LOOKUP uses checked bounded 32-bit lengths (PATH_MAX + 1 and the exact
  credential structure); grant IDs, flags, inode numbers and credentials
  are unchanged. Only the AMD64 producer adds a range check before a grant
  is created.
- SYSCTL keeps both native address/length pairs. Up to four integer name
  elements remain inline; 5–8 are snapshotted on the synchronous caller's
  stack, and longer names use the existing pointer path. The receiver
  retains its existing bound and authenticated-source copy. This changes
  copy timing for lengths 5–8 and requires native runtime qualification.
- Legacy 2, 3 and 9 explicitly support only the fields that fit: wide
  numeric/pointer values and the full 44-byte inline record are preserved
  where applicable. Legacy 2's generic sigset, legacy 3's generic pointer
  and legacy 9's generic short aliases are intentionally unavailable on
  compact AMD64 (compile-time failure, not silently overlapping fields).
  Complete historical i386 definitions are preserved. A native operation
  requiring an omitted field must use a typed payload; unrestricted legacy
  generic compatibility is not claimed. The 128-byte experiment retains
  these fields together.

Actual installed headers, ELF objects, size census and host mock of the
actual SYSCTL sender are tested. Native VFS/MIB/FS driver compilation
still needs the missing AMD64 machine interrupt and boot-info interfaces.
No full native kernel transport, boot or measured IPC speed is claimed.
A future build selector should bind 56/120-byte payloads to separate
object, staging and image directories, reject mismatched ABI markers, and
keep the i386 payload fixed at 56; never mix the two AMD64 binary sets.

The unified selector experiment keeps both layouts in the same production
declarations, with the installed SDK profile as the source of truth. Only
the formerly compressed five types, pathname and mount change for the
wide profile; the ordinary native-width shared types retain their layout.
The original separate compact/wide experimental branches remain available.

### Native common service prerequisites

The VFS global declarations need the boot-process count, not the
architecture-specific Multiboot information embedded in the historic
`kinfo_t`. The count is now defined once in `boot_proc_count.h`; the
legacy `param.h` still includes it and retains the original kinfo layout.
MIB and libfsdriver use common `service.h`, while hardware drivers retain
mandatory architecture-specific declarations from `drivers.h`. No AMD64
trap, hardware mapping, or Multiboot layout is fabricated.

Real VFS program-start code now calculates argv offsets using native
integer addresses before narrowing after a bound check. The filesystem
local-buffer union uses its existing pointer member for SELF, and block
read/write handlers match the actual int-status dispatch table, reporting
native byte counts in the reply. VFS string parameter declarations match
their pointer contracts and diagnostic formatting preserves full dev_t.
The MIB machine strings reflect the actual amd64/x86_64 build target.

The new compile-only qualification binds to the three real production
source manifests (47 units, including optional VFS coverage) and checks
all 47 i386 objects and 42 AMD64 objects under each IPC profile. The five
remaining native sources depend on actual machine stackframe, ptrace,
partition, archtypes and lock headers; these are explicitly excluded until
the corresponding implementation exists. This is not a service link or
native boot qualification.

The next shared-header step moves the byte-identical MBR partition layout
used by i386 and ARM into one public header and makes the existing
`uvmexp_sysctl` statistics-only type available separately from the UVM
kernel interfaces. MIB no longer needs those unrelated architecture
headers for partition count or VM statistics. The statistics structure's
77 fixed-width fields and MBR entry layout are unchanged; the page-shift
loop is bounded by the unsigned page-size operand width. Both real MIB
sources now compile on AMD64, raising the positive manifest to 44/47.
Only coredump (stackframe), VFS misc (ptrace), and MIB process data
(archtypes/kernel process layout) remain blocked.

The next VFS step removes an unused ptrace include and corrects the
existing device/inode diagnostic argument types. 45/47 AMD64 sources
now compile under both configured IPC profiles. Shared ELF core header
constructors use the actual ELF program-header size type rather than
a 32-bit word; the host ABI test verifies sizes and offsets above 4 GiB.
Full VFS core-dump and MIB process-table compilation are still blocked by
the actual native saved-register frame and kernel process record ABI.
No experimental bootstrap frame or userland mcontext replaces them.

Native service prerequisites now include an actual libsys compile-only
inventory (115 of 117 native, 135 of 135 i386) and both libexec objects.
The remaining libsys failures are the real privilege/process metadata
used by SEF and the existing VMCTL typed-address contract. ELF64 loader
metadata no longer depends on an i386 memory header or on a one-sector
program-header table, while the historical ELF32 bound remains.

The VMCTL native record migration and a narrow SEF privilege state-table
GETINFO request eliminate the final two libsys compile-time blockers.
The kernel implementations and clients share the real typed contracts;
legacy callers retain their old layout. Native VM/kernel activation and
live-update execution still require the native process and trap backend.
All 117 native libsys production units now compile under both profiles.

The native MIB process view now consumes the actual common kernel
accounting snapshot, with a precise record size and copied public fields.
This decouples process reporting from saved-register and segment-frame
layout without narrowing process counters or replacing the kernel.
46 of 47 real native service sources now compile. The remaining VFS
core-dump source still requires the actual native saved-register contract.

The AMD64 general-purpose register record is now concrete: a
160-byte C/assembly frame with 15 explicit GPRs followed by the five
hardware return words. Its software save/restore ordering is exercised
with the actual assembly macros in a normal host ABI fixture. The
user-origin, no-error interrupt boundary is assembled as an independent
object; its real dispatcher and checked-return backend remain unresolved
imports, deliberately NOT replaced or linked into a bootable kernel.
The actual VFS coredump source uses that record and compiles. This
completes the positive 47/47 service and 117/117 libsys native source
inventories, plus 2/2 libexec objects; it is not native execution.
Native TSS/IDT, per-CPU GS, all trap/error entry paths, checked return
and process/VM activation are required before wiring this code into boot.
Long-mode hardware frame reference: [Intel SDM, Vol. 3A](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html).

The next kernel-side step defines real long-mode descriptor shapes,
physical CR3 and 64-bit page-table pointer, FS/GS bases and aligned
FXSAVE64 x87/SSE area with all 16 XMM registers. Shared kernel record
types no longer pull unrelated, unimplemented native interrupt or
Multiboot headers. The actual common `struct proc` now compiles with
native machine types, and the actual genassym tool generates 30 checked
offsets. The 56-byte payload yields process record sizes 784/800 bytes
(UP/SMP), the 120-byte payload 976/992 bytes. Three embedded IPC
messages account for the 192-byte difference, i.e. 50,112 bytes for
261 slots. This is measured storage, not a native performance benchmark.
Actual FXSAVE64 and FXRSTOR64 pass an ordinary host round trip of the
same valid state; they are not yet wired to kernel scheduling or XSAVE.
