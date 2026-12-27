# MINIX i386 build integrity

[Česky](BUILD-INTEGRITY.cs.md)

These shared build corrections are taken from the AMD64 development
branch and applied independently to the i386 tree. They do not change
the kernel, IPC, virtual memory, context implementation or runtime ABI.

## What changes

- The public MINIX `makecontext` callback declaration matches the native
  libc definition (explicit `void` parameter list). The inherited
  non-MINIX declaration is retained.
- The MINIX static archive rule validates the complete ordered object
  list, the actual archive member inventory and all relevant tool
  exit statuses before publishing the archive. Failed builds leave
  no success-looking archive. The existing host-only tsort status-1
  allowance requires a complete object inventory; target tools are
  still required to succeed.
- The native `lorder` script preserves its failing tool's status
  rather than replacing it with a successful cleanup status.
- The actual libc source manifests list daemon.c, nsap_addr.c and
  imaxdiv.c once rather than selecting the same object from two shared
  source lists. No implementation or target assembly is changed.

## Focused regression

Using the native host nbmake from the normal MINIX toolchain bootstrap,
run on the reference Linux x86_64 build host:

```sh
sh releasetools/test_i386_shared_build_integrity.sh /path/to/nbmake
```

This compiles against the checked-in i386 MINIX public headers without
host OS header fallback, using strict-prototype diagnostics. It builds
real ELF32 i386 objects and a two-member static archive through the
production `bsd.lib.mk` recipe. It checks dependency ordering and
actual member bytes, seven failed ordering/tool/member cases, direct
`lorder` exit propagation, the complete-inventory host tsort status-1
case, and duplicate source dependencies. The duplicate fixture confirms
that NBMake's `.ALLSRC` deduplicates the actual dependency list even
when `OBJS` repeats an entry.

The regression executes no MINIX target binary and needs no multilib
runtime. It passed under sh, dash and Bash POSIX mode on a Linux host.
Before the corrections, the same header check failed on the old
prototype and the original archive rule incorrectly accepted an
ordering command that failed. Full i386 release CI, native FreeBSD
15.2-RELEASE and boot/installation qualification remain separate.

The same regression queries the production i386 libc `OBJS` manifest
without compiling libc, in both existing RUMPRUN configurations. On
the checked source view the ordinary configuration changed from
1019 entries (1016 unique) to 1016 unique entries; the RUMPRUN
configuration changed from 1016 entries (1014 unique) to 1014 unique
entries. The sorted unique object sets are byte-identical before and
after in both configurations. Their existing difference, `_errno.o`
and `malloc.o` in the ordinary configuration, remains unchanged.

The existing i386 CI build job runs the focused regression immediately
after validating the cross-toolchain on non-reused image builds; its log
is retained with the other build diagnostics. No new runner is required.

## Qualification on 26 December 2026

[CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051)
exposed an incompatible callback type in the existing DDEKit
`makecontext` call after libc, libsys and libmthread built and installed.
An explicit callback cast preserves the existing callback, argument
count and argument. The focused regression now also compiles the actual
DDEKit call expression against the strict public header. The original
and amended i386 expressions produced identical machine code and
relocation records in the compile-only comparison.

[CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161)
passed the five focused checks and all 19 full i386 jobs, including
boot, installation and final image packaging, at
`0f8d55b358e64dcc2550aaccd35cf1c3f949c4c5`.
Native FreeBSD 15.2-RELEASE and physical Eee PC qualification remain separate.

## Portable libsys declarations

The environment parser and integer square-root declarations now also
reside in an IPC-independent public header. Existing i386 callers
including `minix/sysutil.h` retain the same interface, and the header
is listed in the actual production install manifest. Against the exact
stable #115 source, host-model production NBMake compilation confirmed
identical i386 machine code and relocation records before and after the
change for both `env_parse.o` and `sqrt_approx.o`.

`sh releasetools/test_i386_libsys_helpers.sh /path/to/nbmake` compiles
the actual two i386 production objects, checks the real header/object
manifest and legacy typed function references, and requires the original
environment-provider imports. No target execution is claimed for the focused check; the full release
was subsequently qualified by CI #117.


Full i386 CI #116 compiled and installed the release but checkflist
correctly rejected the newly installed `minix/utility_helpers.h`, which
was absent from the minix-comp release list. The header now appears in
the actual release-set inventory, and the early libsys helper regression
checks every declared MINIX public header against that set exactly once.
No release check is disabled and no header is removed.

## Terminal-library production prerequisites

`test_x86_native_terminal_generators.sh NBMAKE STAGED_HEADERS` builds the
actual host compatibility archive (111 unique members), host nbperf
(six objects), nbtic (three objects) and the production host installer
using checked-out NetBSD tool recipes in private object directories.
It generates `hash.c`, `termcap_hash.c` and `compiled_terms.c` via the
real terminfo Makefile with the actual built host generators (not a
system ncurses tic), and compares byte-identical generated tables
between both architecture paths. The terminfo database includes ansi,
dumb, minix and xterm. Host text utilities are explicitly selected.
The current host-model stage includes the full production terminfo (9),
curses (92) and lex (2) archives for each architecture, with actual
staged headers, exact object inventory and member bytes, target ELF
class and typed relocatable demand links. Libedit's 25-object manifest
and six real generated headers are checked in both models; the full
archive is required by the actual MINIX Clang CI lane. Its GCC warning
profile still reports inherited signed-conversion diagnostics, not
silently disabled here. No target execution is claimed.

Native Clang CI #37 confirmed the ELF32 terminfo and curses archives but
failed compiling the lex library entry point `main` because the test
selected freestanding C. The lex test now selects the hosted compiler
mode used by ordinary userland, checks `__STDC_HOSTED__ == 1` and the real
compile flags, and retains strict prototype diagnostics. Production
lex source is unchanged; native requalification is required.

The install-header stage now covers the actual device and terminal
library public header manifests (666 ELF32 and 610 ELF64 files, 18
relative links each), including the readline history alias. The MINIX
public header manifest is checked against the actual minix-comp set,
including utility_helpers.h, addr_types.h, clock_helpers.h and
cpu_helpers.h. CI #116 identified the same missing set entry on i386.
The strict setupterm build initially failed on duplicate DIOCEJECT and
FIONREAD definitions. The umbrella header now conditionally undefines
only a prior value being replaced by a following, not-yet-included
header. Sixteen actual before/after MINIX include-order models and six
POSIX-feature-restricted non-MINIX header models had identical complete
macro inventories and compiled constant bytes. The new strict test
checks eight MINIX include orders per architecture. Direct headers,
numeric request values and device behavior are unchanged. No native
terminal access, shell startup or complete AMD64 OS is qualified.

## Native shell production integration

Native Clang CI #38 confirmed all four terminal archives for both x86
targets (terminfo 9, curses 92, lex 2, edit 25 members per architecture).
The next common-system build stage uses the checked-out NetBSD host
recipes to build and install nbyacc (14 objects) and nblex (21 objects)
with the already qualified host compatibility library and actual m4.
The original `bin/sh/Makefile` then produces five C files and four
headers, with byte-identical generated files and 31-object inventory
on both architecture paths. The actual native compiler lane requires
all 31 object files per architecture, hosted C mode, matching ELF
headers, and a relocatable link using the real lex, edit and terminfo
archives; omission of each library must leave its real import
unresolved. OS and libc imports remain. The host GCC model reports
inherited unused-comma-value diagnostics in the builtin output macro;
these are not suppressed and this host lane qualifies the generation
stage, not all shell objects. Neither target shell nor OS is executed.

## Common terminal form and menu facilities

The subsequent source stage includes the full production libform (14
members) and libmenu (7 members) for both x86 paths. Actual NBMake
header installation adds form.h, menu.h and eti.h, for a staged total
of 669 ELF32 and 613 ELF64 files, 18 relative links each. The typed
ordinary client is compiled against the staged headers alone, then
relocatably linked with the real form, menu, curses and terminfo archives.
Each of the four independent omission controls retains an expected
unresolved import. The final linked object retains real libc and OS
imports; no terminal access, program execution or full release is
claimed.

The old tracked generated curses fileio.h identified version 7.0 while
the actual shlib_version is 9.2; NBMake could overwrite that source
file during an out-of-tree build. Remove the stale generated artifact,
not its generator. Both target builds must create the exact generated
header in the private object directory and leave the source tree clean.
The stored curses file format uses the existing current library version.

Native CI #39 built the actual parser tools and ELF32 shell objects
through error.o, but eval.o exposed a missing transitive public header
from sys/sysctl.h, namely uvm/uvm_param.h. The partial sysroot now uses
the complete actual 22-file sys/uvm public installation manifest and
includes sys/sysctl.h in its typed client, without implementing VM.
The full staged inventory is now 691 ELF32 and 635 ELF64 files, with
18 links each. Strict local GCC builds 28 of 31 shell objects per
architecture including eval.o; the three inherited unused-comma-value
diagnostics (echo, kill, printf) remain visible and are not suppressed.
The native MINIX Clang lane still requires all 31 objects.

Full i386 [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) passed all 19 jobs including the release header-set check. Master and stable/ci-2026-12-26-117 both point to the exact qualified commit `d09b02788905222dfb03b734664ea35222aa2b03`. AMD64 is not a fully qualified system.

### Shared diagnostic output build rules

The existing i386 and ARM kernel recipes now use the same five
diagnostic input rules (assert, stacktrace, atoi, printf and subr_prf)
and share the existing standalone printf options with libminc. The
architecture-specific ordered unpaged object lists, symbol-prefix
rules, assembly and linker scripts are unchanged. Actual NBMake
queries compare the ordered kernel graphs against the pre-change
graphs in both native and bitcode modes and inspect the five source
commands without compiling the kernel. The two actual libminc
production builds compile atoi.o, printf.o and subr_prf.o for ELF32
and ELF64; all six local pre/post objects were byte-for-byte identical.
The check retains the real kputc import and does not execute output
or stack-walking code. Native compiler qualification is separate; this
does not satisfy the remaining AMD64 kernel or runtime prerequisites.

### Shared CPU accounting and service timers

The production CPU-usage accounting object is needed by the kernel
and MIB process-information service. Its existing declarations now
live in a public IPC-independent header. The ordinary service-timer
wrapper also uses a separate header containing the existing getticks
and sys_setalarm2 declarations and sys_setalarm macro. Existing
sysutil/syslib callers retain their declarations through includes.
The existing CPU accounting functions and the service
timer implementation are unchanged: the two original and amended
i386 object files compare byte-for-byte locally. Actual NBMake builds
both production objects for each x86 model from staged headers. The
accounting client resolves the four actual CPU-average functions; the
service-timer client resolves the three real libtimers queue functions
while retaining getticks, sys_setalarm2 and panic as real unresolved
OS providers. No replacements are manufactured. Pure host-ABI ELF64
accounting tests validate initialization, read-only snapshot, full
utilization and idle decay. The staged header inventory now includes
695 ELF32 and 640 ELF64 regular files, with 18 links per architecture.
This is component qualification, not native IPC, kernel boot or
service-startup qualification.

### Shared libc context-offset build recipe

The existing i386 and ARM syscall build fragments now share their identical
six-source manifest and the existing architecture-specific offset generator.
The common rule consumes the actual `ucontextoffsets.cf` directly, checks the
generator exit status and nonempty output, and publishes only a completed
header. Explicit prerequisites include the source generator, errno/type
headers, and machine mcontext headers (including the ARM wrapper's base
architecture). The local i386 production tool generates 18 byte-identical
offset definitions with actual staged headers; NBMake confirms the original
source list and header inventory for both architectures. Empty, malformed,
missing input and failed tools leave the previous generated header intact.
The native Clang check is required separately. No context layout, assembly,
IPC behavior or AMD64 implementation is changed.

Native component CI #47 first exposed a test-harness mismatch: it passed
an empty `GENASSYM_CPPFLAGS` while selecting the integrated assembler.
For genassym's compile-to-text phase, the existing production
`bsd.own.mk` selects `-no-integrated-as` with Clang. The test now obtains
that setting from actual NBMake, checks both GCC and Clang selections,
and applies the selected flags to both original and revised commands.
This does not change the production compiler or the generator's format.

### Shared kernel process-offset build recipe

The existing i386 and ARM kernel source fragments now share their
identical process-offset generator, retaining the architecture-specific
`procoffsets.cf`, consumers `klib.o`, `mpx.o`, `head.o`, and original
bitcode exclusion from LTO. The generated header tracks the actual
generator, shared kernel and machine declarations. Direct input,
nonempty output, and atomic publication prevent a missing or empty
generator input from producing a misleadingly successful header.
Actual production i386 kernel inputs and staged target headers generate
15 definitions in each of the uniprocessor and four-CPU SMP
configurations, with byte-identical old/new output for each and distinct
real layouts across configurations. The production NBMake flags are
queried (including the Clang generator exception); the failure tests
preserve the previous valid header and remove temporary output. Both
existing architecture source graphs remain unchanged. The native
Clang check is required separately; these are compile-to-text checks,
not a new AMD64 process layout, kernel execution, or ARM compilation.

### Actual shared IPC wire declarations and payload headers

MINIX's architecture-independent operations, envelope and status
macros now reside in the installed `minix/ipc_wire.h`; the original
four fixed-width 56-byte payload definitions reside in
`minix/ipc_payload.h`. The legacy `ipcconst.h` wrapper retains the
existing machine-specific declarations and common definitions.
The production `ipc.h` preserves historical i386/ARM transitive
trap declarations, while native LP64 x86 C message declarations
can consume the actual shared headers without inventing a trap ABI.
The installed subset is now 697 ELF32 and 642 ELF64 regular files,
with 18 links per architecture. The original common operation values,
status semantics, payload sizes and production message assertions are
unchanged. Actual target-layout compilation with GCC passes the
complete production i386 header and both fixed-width payload sets.
For AMD64, the real complete production header now reaches exactly
the seven known oversized payload assertions and the encompassing
message-size assertion instead of stopping at a missing machine
trap header. None of these assertions is disabled or replaced.
This advances production IPC separation, not native IPC transport,
oversized payload migration, service launch or kernel boot.

The next candidate replaces two oversized native production structures,
pathname and mount, with the representations described in ARCHITECTURE.md.
Actual headers are 699 ELF32/644 ELF64 files, 18 links each. Both
production payloads now pass their unchanged 56-byte size assertion.
The real full i386 header compiles, and the real full AMD64 header fails
at exactly five remaining oversized payloads and the total message-size
assertion. Native Clang and whole-system tests are separate pending
qualification; no runtime is claimed.

The separate compact experiment replaces the five previous layout failures:
the 256/256 size census and complete production headers compile in both
32/64-bit models. The actual SYSCTL wrapper is compiled in both and its
host synchronous mock tests name lengths 0–9, full-width addresses/lengths
and returned length on error. Actual i386 VFS lookup/MIB sources compile.
The generic aliases intentionally omitted in compact AMD64 must compile-fail
rather than silently overlap. Native service/runtime tests remain pending.

### Selecting an experimental AMD64 IPC profile

The same source tree can select the compact or wide native IPC declaration
set using the normal build.sh make-variable interface:

```sh
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=56 ipc-profile
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=120 ipc-profile
```

The profiles use 64/128-byte complete messages and 80/144-byte asynchronous
entries respectively. The legacy i386/ARM profile accepts only 56. This
read-only query does not bootstrap tools or make the native release ready.
An actual AMD64 release still requires the separate native readiness gate.

For future qualified native builds, use independent object, destination and
release roots; for example, an explicit read-only configuration check:

```sh
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=120 \
    -O /build/minix/obj.ipc120 -D /build/minix/dest.ipc120 \
    -R /build/minix/release.ipc120 ipc-profile
```

The root check rejects overlapping, nonempty unmarked, and mismatched marked
directories. A qualified native build will claim each root before building;
the profile query creates nothing. Do not copy objects or installed
binaries between the profiles. The make wrapper has a profile-specific
build ID and propagates the requested configuration; the installed SDK
receives exactly one selected, source-controlled `ipc_abi_config.h`.
An incompatible configured payload or architecture fails preprocessing
rather than silently using the wrong SDK. Existing incompatible SDK
identity also blocks header installation. The existing native release
readiness gate is unchanged.

Host and native archive suites exercise the ordinary compact lane and a
separate wide SDK using the same actual compiler. The focused selector test
checks profile validation, isolated roots, byte-identical selected SDK
configuration, real complete headers, actual eleven libc/libsys client
objects for wide, and rejects deliberately cross-selected SDKs. These are
layout and build identity checks, not native IPC performance measurements.

The actual native service component test is now required in the two
production archive lanes. The installed header counts are 702 ELF32 and
647 ELF64 plus 18 symlinks. It verifies all source manifest members of
VFS/libfsdriver/MIB, 47/47 legacy and 42/47 native, with five explicitly
named unresolved architecture prerequisites; the same native compiler is
used for both configured IPC profiles. Host-only representation checks
exercise the real VFS argument-offset helper and filesystem local data
type without target service execution.

The following shared MBR and UVM statistics header extraction preserves the
exact original declarations, raises the installed SDK counts to 704
ELF32/650 ELF64 plus 18 aliases and the AMD64 positive source inventory
to 44/47. Both statistics and MBR record sizes are asserted in both
profiles; the three remaining native dependencies are explicitly named.

VFS misc now compiles for both classes without an unused ptrace header.
The actual source inventory requires 47/47 ELF32 and 45/47 ELF64
objects; the remaining two exclusions name the native register and
process-table prerequisites. The shared ELF metadata constructor is
compiled against both SDKs; its host ELF64 execution checks segment sizes
and offsets greater than 4 GiB, not creation of a native core file.

The actual libsys production NBMake graph, with PCI, coverage,
live-update and system-debug options enabled, now compiles 135/135
ELF32 and 115/117 ELF64 objects in both IPC profiles. Shared boot
parameters preserve the existing 1024-byte producer/consumer buffer;
the remaining two named failures are actual kernel privilege/process
layout (sef_st) and the old VMCTL native-address message contract.
The installed SDK has 705 ELF32 and 651 ELF64 headers, plus 18 links.

Both actual libexec production objects also compile. The ELF64 loader
validates the real supplied program-header bounds independently of the
legacy ELF32 first-sector rule, checks class and machine, validates file
intervals without a narrow or overflowing addition, and retains the
mapped remainder length in the native address type. The host ABI
fixture exercises a header table beyond 512 bytes, a segment remainder
above 4 GiB, and ordinary callback ordering without mapping memory or
executing a target program. No native service runtime or boot is implied.

VMCTL now has three typed native payload records (each 56 bytes even
inside the 128-byte message experiment). The common kernel VMPTYPE_CHECK
producer uses the exact shared encoder; the real libsys caller retains
full address/length and an integer endpoint. Native page-root query/set
and map records retain physical widths. Legacy aliases, signed status
and the i386/ARM PDBR signature remain unchanged. The new native SEF
GETINFO selector obtains the actual privilege state-table address using
the existing privilege lookup and copy path instead of copying a
machine-dependent structure. The opaque state-transfer address follows
the native word size. Both actual libsys source manifests now compile
completely: i386 135/135, AMD64 117/117 in both IPC profiles. Host
fixtures exercise the production callers and shared VMCTL encoder
with recorded values above 4 GiB and error paths, not real system calls,
VM activation, live update or native kernel execution.

MIB native process accounting now uses a real narrow GETINFO snapshot.
The common exporter copies only actual process status, accounting,
endpoint and name fields, including the actual blocked-on calculation;
no saved registers, page tables, private kernel pointers or padding.
The kernel source provides the new native GET_PROC_SNAPSHOT request
with an exact output-size check and the existing VM-aware copy path.
Historical i386 GET_PROCTAB and its ABI remain unchanged. The actual
legacy kernel-type exporter compiles, and the native client fixture
checks full-width counters, signed endpoints, records and error paths.
The target service manifest is now 47/47 ELF32 and 46/47 ELF64 in both
IPC configurations. The only remaining translation unit is VFS coredump,
dependent on the authentic native saved-register frame. The staged
SDK inventory is 707/653 headers plus 18 links; no native kernel
execution, trap, process snapshot runtime or full boot is claimed.

The final native source blocker, VFS coredump, now compiles against the
actual saved-register frame. The core writer checks register retrieval
before writing, initializes note bytes, checks ELF file/virtual
intervals without overflow and writes zero-filled holes instead of
silently omitting them. The real C metadata constructors are tested above
4 GiB; the saved-frame test assembles the privileged entry object but
links and executes ONLY the ordinary host fixture using the same real
push/pop macros. ELF64 GPRs and all five hardware-frame words survive
the 160-byte host round trip. Complete real native compile-only graph:
47/47 VFS/fsdriver/MIB, 117/117 libsys, 2/2 libexec (166 sources)
in both IPC profiles, legacy i386 47/47 + 135/135 + 2/2. The SDK
inventory is 707/654 +18 aliases. Actual native core creation, privilege
transition, dispatch, checked IRET and native boot are not qualified.

Actual native common kernel process layout and snapshot helper compile
with real AMD64 register, segment/address-space and FPU types. The
existing genassym program emits 30 checked offsets for each UP/SMP
configuration and selected IPC SDK, without a target executable.
The native baseline FXSAVE64/FXRSTOR64 source assembles and the ordinary
host test round-trips valid state plus actual process snapshot status
and endpoint precedence. The SDK inventory is 707/656 +18 aliases.
Native kernel linking, TSS/IDT initialization, XSAVE, scheduler activation,
page table switching, IPC dispatch and full boot remain unqualified.

Native Clang #56 exposed the original clock_time.c comparison of a
32-bit clock rate with a 64-bit LONG_MAX-derived constant. Native
clock_t and rate can both remain 32-bit; the earlier multiplication
could wrap. LP64 now widens before multiplying, retains the historical
25-microsecond rounding and handles the whole uint32_t rate range.
The legacy expression and fallback are unchanged. The actual function
is tested with normal and maximum rates. Ahead of the costly MINIX
toolchain build, the workflow additionally checks the actual libsys
graph using installed SDKs and system Clang 19 with focused format,
tautological and pointer-width error diagnostics. Clang #57 exposed
the intentional LLVM 3.x-only version guard in llvm_gcov.c. Only that
source is explicitly excluded from the modern compiler preflight
(134/135 ELF32, 116/117 ELF64); its production guard is untouched.
The real MINIX-target Clang gate remains mandatory: 135/135 and 117/117
objects including llvm_gcov.c, with its strict warnings.


The next native CPU-table stage builds the actual seven-slot GDT with
kernel/user code and data selectors and a 16-byte available TSS
descriptor, a 104-byte long-mode TSS with RSP0 and optional IST stacks,
and 16-byte interrupt/trap gates. The I/O bitmap is beyond the TSS
limit. Canonical four-level addresses, stack alignment, privilege/type
fields and descriptor ranges are checked before changing the outputs.
Both IPC profiles compile these declarations and run exact byte and
invalid-input preservation tests on the host. This is separate from
the existing ring-0 bootstrap GDT/IDT smoke. No new table is loaded,
no ring-3 interrupt is dispatched, and no native MINIX boot is claimed.


The native 64-bit CPU-table activation/readback primitive now assembles
real LGDT, CS/DS/SS reload, LTR, LIDT, SGDT, SIDT and STR instructions.
It rejects a non-ring-0 or interrupt-enabled activation call. The
native frame-shape gate uses the real struct proc and stackframe:
kernel-owned record address, process slot and generation-aware endpoint,
runnable state, native user CS/SS, required and permitted RFLAGS, lower
canonical RIP/RSP/FS/GS and baseline four-level CR3 address encoding.
Both IPC profiles compile and exercise the unprivileged frame checks;
the privileged object is disassembled but never linked into the host
client. Actual allocation, mapped stack/table ownership, CPU-local
scheduler locking, exact CPUID physical width, user page permissions,
GS protocol and IRET fault handling still belong to the native kernel
integration. No dispatch or guest ring-3 execution is implied.


Native Clang #58 passed the modern compiler preflight but rejected the
FXSAVE64/FXRSTOR64 mnemonic spellings in its old integrated assembler.
Use the exact REX.W-prefixed instruction encodings for the existing RDI
memory operand, preserving the 64-bit FPU pointer format. The host and
native gates independently extract and compare all ten machine-code
bytes (including the two RETs); the ordinary host FPU round trip remains
mandatory. This does not replace the target compiler or enable the FPU
scheduler prematurely.


Native Clang #59 compiled the exact FPU instruction bytes but rejected
the nested packed descriptor aggregate `{0}` initializers under its
strict missing-field/missing-braces warnings. Initialize every byte of
the local candidate GDT, TSS and gate with ordinary kernel memset after
parameter validation instead. This preserves reserved zero fields and
the no-output-change-on-error contract, without disabling a warning.

### Production VM region index

The real VM source graph already contains regionavl.c. This translation
unit now includes the ordinary VM configuration and region storage,
instead of unnecessarily taking the unported architecture-dependent
page-table declarations through proto.h. The existing optional
MEMPROTECT path still includes proto.h for slab lock/unlock declarations.
The shared AVL algorithm, vir_bytes key and region_t storage are unchanged;
the ordinary i386 before/after compiler assembly was byte-identical.
The actual ELF32/ELF64 objects expose the same 16 region functions with
no undefined dependencies in both IPC configurations.

A host LP64 fixture uses the actual VM region objects and links the
production regionavl.o. It checks insertion, duplicate keys, nearest
search, substitution, bidirectional iteration and removal, including
addresses above 4 GiB which share identical low 32 bits. A disposable
copy with only the comparator deliberately truncated to uint32_t must
fail the same fixture. Both compiler profiles are built in the native
qualification lane; only the unprivileged host-model client is executed.
The real VM server remains unlinked: the native four-level page table
implementation, VM startup and kernel service mappings are still needed.
Current staged SDK inventory is 707/657 files and 18 links per model
after the standalone AMD64 descriptor header.

### Explicit architecture-selected VM page-table backend

The existing 1519-line pagetable.c body is now stored verbatim (same
Git blob) under arch/legacy and selected only by i386 and earm.
The existing 32-bit pt_t storage declaration is retained there, selected
through each architecture's pt_storage.h. AMD64 selects only its own
arch/x86_64/pagetable.c and pt_storage.h and cannot accidentally fall
back to the legacy source. The build.sh readiness gate explicitly lists
both missing native paths and the machine VM header in addition to the
page-table header.

Actual NBMake queries for i386, earm and AMD64 preserve the complete
ordered SRCS, OBJS, CPPFLAGS, library/dependency and linker flag graphs.
The dry-run compile selects the real legacy source on i386/earm;
the same target on AMD64 fails with the exact missing native source.
The real i386 pagetable.c before/after compiler assembly is identical
after normalizing only the source path in diagnostic __FILE__ strings.
The original legacy source and storage semantics are unchanged.
The native four-level backend is **not implemented** by this split.

### Native four-level VM inactive mapping core

The actual AMD64 VM server source graph now selects
`arch/x86_64/pt64_core.c` (the i386 and ARM graphs retain their
selected legacy backend without this object). The new core consumes an
already owned empty root and explicit allocator/resolve/release callbacks
for owned table pages. It supports canonical 4 KiB map, lookup, protect
and unmap at full native address width, including physical frames above
4 GiB. Allocation is transactional: any missing tables are staged
before modifying an existing entry; failure releases freshly allocated
tables without changing the existing mapping. Unmap detaches and
reclaims empty intermediate pages; protection changes preserve frame
and accessed/dirty bits. User leaves are lower-half only; no user global
or W+X mapping, no table frames as payload. Parent U/S may remain set
when a leaf becomes supervisor-only; the leaf itself denies user access.

There is an actual host regression of the same compiled source with
address/undefined-behavior sanitizers, including every allocation
failure depth, shared-prefix rollback, high canonical/physical
boundaries, malformed entries, cycles, foreign frames and a
deterministic 1024-operation reference model (all 64 slots checked after
each operation). Two disposable source mutations (32-bit narrowing and
omitted rollback) are required to fail the actual fixture. The staged
ELF64 host-model object exposes exactly five functions with no undefined
symbols; the native toolchain qualification includes the same object
in both IPC payload configurations.

The core is restricted to inactive, externally serialized tables. The
caller must supply authorized data frames, honest unique table
allocations and the actual active-TLB/CR3 lifetime discipline. Missing
`pagetable.c`, `pt_storage.h`, machine VM interface, kernel VMCTL and
SMP shootdown integration remain explicit production blockers.
No live VM, physical-device, SMP or full AMD64 boot is implied by these
object or host tests.

### Native common VM service compilation

The AMD64 machine VM geometry, logical mapping flags and four-level root
storage are now explicit. The native kernel/VM handoff uses normalized
64-bit module and free-memory records, not a cast of a Multiboot wire
structure. The native VM rejects overlapping, zero-length or >4 GiB
free-memory ranges and excessive counts before the legacy bitmap allocator
can see them; the high-memory allocator is still pending. Native module
bounds are half-open. The boot stack offset uses full-width addresses.
The 25 actual common VM sources compile as both ELF32 and ELF64 with
both 56- and 120-byte experimental IPC profiles in the host-model lane.
The native-toolchain lane runs the same object checks. The host validator
covers valid adjacent and boundary intervals and malformed inputs.
The active AMD64 pagetable backend, kernel population of normalized boot
records, TLB lifecycle, executable mapping semantics and full service link
and launch are not yet qualified. The full AMD64 target remains gated.

### Native inactive VM range backend

Exact #482 candidate `28af1b02f264b070201f6c955d7cb694b908c9ee`
passed native Clang [CI #63](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52044400490):
all 25 common production VM objects on ELF32 and ELF64 in both IPC
profiles, and both relocated staged SDKs. The exact AMD64 header count
is now 659; the preceding failure was the stale expectation of 657.

The native-only four-level core now offers contiguous range operations:
insert or explicitly replace, protect, clear, and check. Insert/replace
uses caller-owned undo/table-allocation storage (maximum four entry
records and three new table records per leaf), preflights the entire
range, and restores every original table word and owned allocation if
an intermediate allocation fails. Same-frame replacement retains A/D
bits; replacing the frame resets them. Protection and clear preflight
the entire inactive serialized range before mutation. Payload frames
remain owned by the caller.

The actual VM build graph also selects a native logical mapping adapter.
It prepares an empty owned root, translates common writable/user/cache
and explicit executable flags, verifies mappings with the legacy
read-only COW allowance, updates permissions and clears existing or
absent ranges. Sealing the root makes this interface refuse further
operations; it does not bind or activate CR3. Payload release
(`WMF_FREE`), physical allocator integration, real executable-region
producers, kernel VMCTL, active TLB lifetime/SMP and the full pagetable.c
service integration remain separate required work. No full VM link,
production process boot or AMD64 release is implied.

Local strict ASan/UBSan tests cover 13 groups and four independent
disposable mutations (frame narrowing and three rollback failures).
These include 2 MiB, 1 GiB and 512 GiB crossings, exact multi-subtree
rollback and permissions. Both IPC-profile host-model staged builds
compile and link the actual adapter with no unresolved imports and
exercise prepare, map, COW verification, protection, clear and sealing.

### Native boot-module source adapter

The actual VM boot-process path now validates the complete immutable
physical module extent and each file interval before calling `sys_physcopy`.
Previously the first header copy always read 4 KiB even for a shorter
module, and offset arithmetic used an assertion that could wrap. Both
i386 and amd64 now read only the available header bytes, validate that
the module fits libexec's signed file size, and refuse out-of-range
copies or physical overflow. The native `pt64_vm_load_boot_module`
adapter feeds those exact bounded physical reads into the production
inactive ELF64 loader and shared startup frame builder, with argv0 from
the kernel boot record and independent RX/RO/RW/NX owned payload frames.

The host fixtures compile both target widths with strict warnings and
exercise exact-end, truncated, negative/large offset, physical overflow,
file-size overflow and a module source above 4 GiB. Real eager loader
fixtures verify short/invalid first headers, missing/nonterminated names,
reader failures before allocation and during payload copy, rollback,
startup stack argv0, and a sealed tree. Both 56- and 120-byte native IPC
profiles compile the 25 actual common VM objects per target, including
`main.c`. These are host-model staged-header checks. The native module
adapter does not bind CR3 or start a service; full native page-table
allocation/lifecycle, trusted activation and VM/RS startup remain pending.

### Native initial user stack

The original common stack builder stored the new stack address in
`int` and budgeted `sizeof(int)` for the first argument-count slot
even though the actual frame writes a pointer-sized word. On AMD64
this truncated high stack addresses and placed the argv/aux area
four bytes too early. The native interface now uses `vir_bytes`,
pointer-width argc, correct argv/envp addresses in ps_strings and
16-byte frame alignment. i386 retains its historical int ABI and
four-byte layout; the actual optimized ELF32 stack_utils .text is
byte-identical to the previous source in the local compiler model.

The installed-header fixture compiles the production stack builder
and execve on both target models. The ELF64 host client executes the
actual builder at an address above 4 GiB, verifies argv/envp strings,
zeroed aux/name space, ps_strings and bounds, with independent
narrow-address and wrong-argc-slot negative controls. The ELF32
fixture links without unresolved imports; execution is not assumed
on hosts lacking 32-bit process support. Actual native target CI
and full service boot remain pending.
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
passed all 19 jobs at `d09b02788905222dfb03b734664ea35222aa2b03`.
The actual build log confirms both focused libsys helper regression
checks and all five shared build-integrity checks before the release.
Final acceptance and packaging passed. This is the current i386
stable/master checkpoint; native FreeBSD and physical hardware remain
separate qualifications.

## Shared public ioctl header compile check

Native x86 CI #38 confirmed all eight inherited header inclusion orders
for both target architectures. i386 now uses the same case generator
with its existing source-header compile check. The umbrella header
conditionally undefines an earlier macro only when the following
not-yet-included header would replace it anyway. The old i386 header
failed strict compilation on DIOCEJECT and FIONREAD redefinitions;
all eight include orders pass after the shared correction, preserving
the historical final request values. No device operation is performed.

## Candidate: kernel/service link inputs and generated curses version

The production i386 kernel link dependencies now include libtimers, libexec
and the actual linker script; VFS includes libmthread in the prerequisites of
its link target. Previously an incremental link could reuse stale output after
one of those inputs changed. Link order and executable source are unchanged.
NBMake evaluated the actual i386 kernel and all eleven production service
manifests, using the exact master build rules and architecture fragments.
The original VFS graph was rejected; the corrected graphs passed.

The tracked historical `lib/libcurses/fileio.h` declared serialization
version 7.0 even though the actual `shlib_version` and generator produce 9.2.
Delete the stale generated file, and genfileioh.awk now generates the header
in the private object directory from the real version. The focused test
compares the production NBMake target to the independent generator output
on first and repeated builds. It does not execute curses. **Compatibility:**
serialized windows written with the old 7.0 header may be rejected by the
corrected getwin implementation; do not treat these artifacts as portable
between the versions. Recreate serialized windows as needed.

The two focused tests passed with sh, dash and bash on the exact build
inputs. Complete i386 CI and real hardware qualification are still pending
for this candidate. Master remains the previously qualified stable release.

## Prior combined i386 qualification candidate

The three draft changes for ioctl include order, current #117
documentation, service/kernel relinking and curses generation are
combined against the exact #117 stable tree. In addition, the
shared kernel diagnostic header generation rules qualified on the
AMD64 development candidate have been ported without its runtime
or public ABI changes. The old and new generator outputs on the
actual 270 i386 C inputs are byte-identical (114 errno, 374 message
types and 39 message fields). The production NBMake fixture
checks recursive addition/removal and preservation of old output
on producer failure, passing under sh, dash and bash. The combined
actual libsys helper/header test, all eight ioctl orders and kernel/
11-service link graph and curses generation checks pass locally.
Full i386 release CI is pending; master remains #117.

### VirtIO early build coverage

The early preflight now reads the actual production libvirtio Makefile
core manifest and requires the complete reviewed set of 11 providers.
It rejects missing manifest entries, missing or unexpected source files,
and failed ELF inspection even if the output looks valid. Native i386
compilation uses only checked-in target headers and compiler-private
headers, without a host libc fallback. Each output must be relocatable
ELF32 Intel 80386 or host-model ELF64 x86-64, respectively. All 22 actual
objects compiled locally; the host-model lane is not native AMD64 driver
qualification. The existing preflight job is reused.

### Native AMD64 owned table reservation

The native VM source graph now includes `pt64_vm_arena.c`, a concrete
single-root allocator over a caller-reserved contiguous physical table
region and its allocator-private RW/NX mapping. Root and child frames
are zeroed on allocation and detach. The full reservation, including
not-yet-allocated table frames, is excluded from all payload mappings.
The root can be released only when inactive and empty; a sealed root is
retained. The real ELF64 boot module loader is exercised with this
allocator and complete payload detach/release, not a second loader.

Both 56-byte and 120-byte IPC payload SDK profiles qualify the staged
ELF64 objects and host-executed production source fixtures. The native
VM/legacy i386 source split is checked through NBMake. The physical
allocator must still supply the reserved range and its private mapping;
live kernel supervisor mappings, active CR3/VMCTL binding and TLB
lifetime synchronization are not established by this test. No native
service launch or full AMD64 system boot is claimed.

### Native table reservation backed by the VM physical allocator

The native VM source graph includes `pt64_vm_reservation.c`, which
acquires and releases real contiguous physical frames with
`alloc_mem()` and `free_mem()`. A private alias provider must remove
all cached translations before release. If mapping creation fails,
the reservation is returned; failed alias removal retains the
reservation for retry. A nonempty or sealed root cannot be released.

Testing the actual allocator exposed an LP64 migration defect:
the fallback bitmap scan returned the unsigned `NO_MEM` sentinel
through a signed `int`, which sign-extended it to the wrong 64-bit
value. The full fallback scan then failed even with sufficient free
memory. Both scan results and page-index storage now use
`phys_clicks`. A freestanding allocator fixture proves the old
failure at the third allocation and the corrected fallback. The
ELF32 and ELF64 fixtures both link; local ELF32 execution is explicitly
skipped if the independent emulator/host capability probe fails.

The real physical bitmap and reservation regression runs with both
56-byte and 120-byte IPC payload SDK profiles. The active VM backend
must still supply the private RW/NX mapping and its TLB lifetime.
The test mapper is isolated host storage only, not a live MMU driver,
and neither kernel VMCTL activation nor full AMD64 boot is implied.

### Native kernel address-space admission and fork IPC

The actual AMD64 kernel object graph now selects the native root
translator, architecture VMCTL implementation, CR3 primitive and
existing native process/platform sources. It rejects a full kernel link
unless the explicit object-only graph check is selected; native entry,
linker layout and active MMU remain missing.

A kernel-owned, pinned contiguous table reservation can now be admitted
to a stopped initial service. Admission walks actual four-level tables
with a bounded seen bitmap: every table is unique and owned, every leaf
matches the complete trusted manifest, physical and virtual spans do
not overlap, and supervisor/user RX and RW mappings are present.
The process remains boot- and VM-inhibited. The actual kernel
`vm_lookup`, `vm_lookup_range` and `umap_virtual` use the admitted
root, 64-bit physical addresses and effective user/W/NX bits; invalid
canonical ranges and noncontiguous physical ranges fail closed.
Native-only root metadata is retained through exec and cleared when
resetting the slot or creating a fork child. Legacy i386/ARM storage
and PTE width are unchanged.

Native VMCTL can report the full physical root and construct a local
UP flush request only for the currently loaded admitted root. The
existing native CR3 implementation checks actual CPU mode and current
root before reloading. The host test wraps only the privileged reload;
no live CR3 switch is performed. `VMCTL_SETADDRSPACE` rejects VM-private
aliases until the kernel has a real ownership transfer and active
mapping lifecycle. No SMP claim is made.

The actual SYS_FORK regression also exposed an AMD64 IPC migration
error: request flags at payload offset 8 were read after writing the
64-bit reply address at the same offset. This could lose a requested
VM inhibit or create an unrequested one. The kernel now snapshots all
request fields before reply writes and validates the child slot. The
original condition is rejected in both inhibit directions. ELF32
reply address remains at offset 4 and its wire ABI is unchanged.
Both payload profiles compile the real kernel root and common
fork/exec code; host execution verifies admission, translation,
permission/range failures, root lifetime and the exact fork overlap.
The active kernel alias provider for VM-owned table reservations,
active CR3/dispatcher switch, process launch, and the complete native
kernel/VM/release remain unqualified.
The common native VMCTL entry additionally rejects callers other than
VM, and refuses boot inhibit, VM inhibit and mapcache release until
the active backend is implemented. Its real dispatch is exercised
with the actual stopped-process kernel fixture; legacy branches are
compiled without these native-only gates.

### Initial native VM service from kernel bootstrap memory

The native kernel graph now selects `boot_vm.c` and the same production
`pt64_core`, `pt64_vm_range`, `pt64_vm_arena` and
`pt64_vm_boot_image` sources as VM, plus the same bounded explicit
stack builder as libc. No second ELF64 loader was introduced.
The real `arch_boot_proc` hook for VM is connected to this path,
but requires a trusted, one-shot kernel bootstrap context (not a VM
message or arbitrary process pointer).

The context supplies a live kernel-owned bootstrap table root, a
candidate contiguous low-memory physical reservation and its existing
kernel-private alias, the immutable VM module alias, the complete
live supervisor span manifest, and disjoint workspace. The current CR3
and CPU mode are checked before walking the tables. The actual
four-level page graph is scanned to prove each candidate frame has
exactly one supervisor RW/NX alias. Declared supervisor spans are
checked against actual current-root frames and effective permissions.
The exact reserved extent is removed transactionally from the normalized
`kinfo.memmap`, preserving remaining ranges and accounting, without
reclaiming module or protected memory.

Each native ELF64 payload page is copied through that temporary alias.
Retirement clears the actual bootstrap PTE and requires a guarded local
same-root CR3 reload before allowing a target leaf. A post-retirement
reload failure restores the original PTE, propagates an error, detaches
previously populated target leaves, and retains the complete reservation
for safety. The boot image loader never maps or releases a page whose
alias retirement failed. Successfully retired payload pages and
unused reserved frames remain owned, not recycled into the VM allocator.

The actual initial VM path builds the native root and real PC, SP and
`ps_strings`, checks the complete manifest via kernel admission, and
leaves boot/VM inhibit flags set. Both IPC profile host fixtures execute
this path, wrapping only privileged CR3 reload and using an isolated
simulated current mapping. They do not execute the VM image. A real
pre-entry provider of the trusted context and a persistent kernel-private
table alias across root switches, native kernel entry/linker, active
dispatcher/VMCTL ownership transfer and safe release still remain
required; the full kernel link and service activation stay gated.

### Native AMD64 pre-entry boundary (development)

The native object graph now includes `amd64_native_kernel_entry` and
`amd64_kernel_pre_entry`. The private versioned native handoff contains the
normalized firmware inventory, exact ordered service module extents, owned
active table arena and supervisor mapping manifest, and an initial-VM
reservation/alias proposal. It is not a Multiboot wire structure and is not
accepted from user space. A future native firmware loader must supply these
trusted, already mapped objects after exiting firmware services; the existing
standalone QEMU monitoring payload is not that loader.

The actual entry verifies SysV stack alignment and interrupts/direction flag,
then calls the pre-entry producer. The producer validates bounded records,
physical ownership exclusions, current CR3, exact supervisor mappings, a pinned
64 KiB minimum stack and persistent state, module identity from the real VM
service ordinal, and the initial VM alias. It normalizes the actual `kinfo`
free map, sets AMD64 boot parameters without duplicate keys, and calls the
one-shot kernel VM configuration before invoking the real `kmain`. State remains
resident and read-only handoff records cannot overlap mutable kernel state.
The normalized memory planner excludes all declared occupied spans and active
root frames; only then does `arch_boot_proc` reserve and load the native VM image.

`test_x86_initial_vm_boot.sh` checks both IPC profiles, including malformed
handoff versions, invalid entry stack/flags, wrong permissions/physical module
alias, ambiguous parameters, occupied allocation and repeated entry. The
ordinary host fixture wraps only the privileged CR3 primitive; it executes the
actual pre-entry, normalized memory planner, native ELF64 loader and
`arch_boot_proc`, retaining all scheduling inhibits. `test_amd64_kernel_core.sh`
relocatable-links the real `kmain` and entry symbols. The architecture graph still
refuses a full link. Firmware loader production of this ABI, a native kernel
linker layout, persistent table mappings across root switches and active
scheduler/VMCTL integration remain required. No native physical boot or first
user-mode service execution is claimed.

### Native AMD64 firmware loader and kernel layout (development)

The AMD64 kernel linker script now defines the high-half kernel window at
`0xffffffff80000000`, with page-aligned separate RX, R and RW PT_LOAD
segments and the real native kernel entry symbol. The architecture graph
uses the kernel memory model, no red zone, no PIC/PIE or SIMD in kernel
code, and a 4 KiB segment alignment. Full kernel linking is still gated.

The native loader producer is separate from the historical i386 EFI
Multiboot route and the diagnostic EFI smoke payload. `native_loader.c`
validates the linked ELF64 executable (segment bounds/permissions/entry,
no overlapping pages, no writable executable segment), copies its actual
file bytes to an owned allocation and zeroes BSS and page padding. It
constructs a private four-level bootstrap root with only declared
supervisor mappings, including its own RW/NX table alias, read-only module
and handoff aliases and a unique owned initial VM allocation selected
from the normalized conventional memory map. All EFI descriptors are
checked for bounds and physical overlaps; kernel, modules, tables,
stack, state and transition code must be in the correct loader-owned
memory types. The initial VM proposal is intentionally conventional
memory, not reclaimed firmware allocations, and is carved only by the
kernel after firmware services exit. The producer emits the actual
versioned handoff consumed by `amd64_kernel_pre_entry`.

`native_efi_finish.c` implements the real bounded final GetMemoryMap /
ExitBootServices sequence for a caller that has already read all files and
allocated page buffers. No new firmware allocation or protocol call is
permitted between snapshot and exit; invalid map keys get a bounded
retry, and after the first exit attempt an unrecoverable failure halts.
`native_transfer.S` switches the validated four-level root with NX and
supervisor write protection, installs the permanent stack and calls the
native kernel entry. The transition code must be identity mapped in both
roots. These assembly/firmware boundaries are compiled and relocatable
linked, **not executed in the host qualification model**.

The new `test_x86_native_loader.sh` is run from native service qualification
for both IPC payload profiles. It links a separate ordinary ELF64 test
image using the actual kernel linker script, checks its three PT_LOAD
segments and verifies copied bytes/BSS, malformed ELF and EFI memory
ownership/overlap/alias cases. A mock EFI interface proves errors return
before calling ExitBootServices. The ordinary host fixture uses the real
loader-produced tables and handoff, the actual native pre-entry and
`arch_boot_proc` to build the first VM image with scheduling inhibits
retained. Only the privileged same-root CR3 primitive is wrapped in this
host model. This does not constitute execution of the native firmware
transfer, complete MINIX kernel, or user-mode service.

The remaining complete EFI application work includes native file/module
reading, EFI page allocations and packaging of the actual fully linked
kernel. The current relocatable kernel-core qualification has 62 unresolved
providers: 18 common libc/timers/accounting, 12 VM/IPC/mapping/copy and
32 CPU/context/platform/diagnostic providers. Active native address-space
ownership and permanent table aliases across root switches, complete trap
and scheduler integration, core provider linking, and native QEMU/physical
boot remain explicit gates.
