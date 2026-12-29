# Experimental amd64 EFI exit and ELF64 payload smoke test

[Czech](AMD64-BOOT-SMOKE.cs.md)

This isolated development test is a deliberately small step toward native
amd64 MINIX boot. It is not a kernel, release or installer. It does not relax
`build.sh`'s amd64 qualification gate or change the i386 build or bootloader.

## Verified development status

An earlier verified experimental checkpoint is [AMD64 CI #119 (2/2 jobs)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51541607260) at `8fd330805b14c88492feeb497d326cec6db046e0`. It includes stable i386 [CI #108 (19/19 jobs)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51468138953) at `a205a772c9cadf370f7eb378e0774d555815cc0f`.

- Standalone bmake checks cover 18 existing machine-independent driver-core sources per target model, deterministic archives and typed archive links.
- Verified library groups cover bit operations, strings/radix64, sorting, extended-precision classification, disklabel checksums, narrow/wide lengths, wide-character searches/comparison and `swab`. They qualify build/link and selected host function checks, not a complete guest.
- QEMU confirmed all 11 ordered serial stages of the known experimental payload. Full native kernel boot, userland, IPC and installer remain unqualified.

The current synchronization candidate is [AMD64 host-toolchain CI #9 (1/1)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51681405349), which tested the combined development tree containing i386 stable [CI #109 (19/19)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606). i386 master/stable are at `490ccdcb0e064fd5860063495665ec00a3d06b6b`. This does not promote AMD64 to master. The separately hosted [CI #21 (1/1)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51753204601) at `9053b4eb8532a5bfec768b30e3e626dde44a5724` verifies the host compiler and native SDK through libasyn; it is not the two-job QEMU EFI smoke workflow. The SDK builds actual libtimers, libz, libm, libbz2, libexpat, libintl and libasyn archives for ELF32/ELF64 with selected host function checks. The next draft ([PR #411](https://github.com/lukascernohorsky/minix3_upgrade/pull/411)) passed 36/36 local checks in normal and simulated distribution SSP/FORTIFY configurations, including complete i386 libmthread and only three portable AMD64 objects. Full AMD64 libmthread, kernel, VM, IPC, target userland, guest boot and installer remain unqualified.

**Historical failed candidate:** [AMD64 CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464381971) tests commit `19ce0427de4ff71fa27df136292631a4cca04a40` on Ubuntu 24.04 including `abs/labs/llabs/imaxabs` and `div/ldiv/lldiv/imaxdiv`. Wide division on i386 is currently compile-only. On Ubuntu 24.04 the EFI job stopped at link time with `payload exceeds one page`; QEMU execution was not reached. The architecture-contract job succeeded; the run finished with 1 of 2 jobs successful. The subsequent #108 and #109 runs both passed on Ubuntu 24.04 with the strict size gate retained. i386 [#107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) is independent. These isolated checks cannot establish a stable native 64-bit release.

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

The original single runtime case remains Q35 with 256 MiB. To run the
expanded matrix used by isolated amd64 CI, use:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu-matrix
```

The matrix runs five cases sequentially: Q35/256 MiB, i440fx
(`pc`)/512 MiB, Q35/2 GiB, Q35/6 GiB and a repeat of Q35/256 MiB.
It builds the same known EFI application only once and copies it into
a separate temporary EFI volume with a fresh OVMF variable store for
each case. The firmware code stays read-only. All cases retain the same
one-vCPU TCG configuration and the original 90-second marker requirement;
failure of any case fails the matrix. The largest case requires host
memory for a 6 GiB guest, so only one VM runs at a time. These checks do
not qualify a real kernel or physical machine.

If the matching firmware pair is not at a standard location, specify it with
`OVMF_CODE` and `OVMF_VARS` (both required). `QEMU` can select an alternate
QEMU executable. The fixture automatically selects TCG and one vCPU; it uses
no real disk or network and cleans up its own temporary volume, copied firmware
variables and QEMU process. Within 90 seconds it must observe these exact
serial lines **in order**:

```text
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES
MINIX AMD64 ELF64 PAYLOAD: NATIVE ENTRY ABI
MINIX AMD64 ELF64 PAYLOAD: FIRMWARE MEMORY INVENTORY
MINIX AMD64 ELF64 PAYLOAD: NORMALIZED MEMORY REGIONS
MINIX AMD64 ELF64 PAYLOAD: OWNED REGION PLAN
MINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP
MINIX AMD64 ELF64 PAYLOAD: NATIVE CPU FEATURES
MINIX AMD64 ELF64 PAYLOAD: PHYSICAL MEMORY ACCOUNTING
MINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE
MINIX AMD64 ELF64 PAYLOAD: GDT IDT AND LOCAL INTERRUPT RETURN
```

Missing dependencies, failed build or missing markers fail the test. The EFI
entry validates the embedded test ELF header and one-page segment. It obtains
separate code and data regions through EFI AllocatePages; the latter includes
a handoff record, bounded 64 KiB memory-map buffer, 16 KiB stack and fixed
32-page table arena and two descriptor-table pages. All
allocations precede GetMemoryMap; ExitBootServices uses that map's key and
retries a rejected key up to three total attempts, without allocating again.
After successful exit there are no firmware calls. Interrupts stay disabled;
the independent ELF64 payload runs on the reserved SysV stack, checks stack
bounds and confirms the map covers its reserved code/data ranges before
printing the ownership marker. It then builds private four-level identity
tables for only the reserved code and data pages (RX code, RW/NX stack,
read-only/NX handoff, map and table pages). The host-only fixture checks the
actual table builder and permissions without activating it. In QEMU only,
after checking the CPU mode, the payload enables NX and supervisor write
protection, selects its own tables, checks CR3 and the code/stack leaves,
and emits the private-table marker. It then installs its own minimal GDT and
IDT, checks GDTR/IDTR and CS/SS, invokes one ring-0 software vector and
checks the value returned via IRETQ before the last marker and halt. The host
fixture validates descriptor bytes without installing tables. CPU descriptor
pages are read-only/NX after the table switch; no hardware interrupts,
TSS, user mode or general exception handlers are enabled. It does not return to firmware. No
firmware memory-protection change is made; arbitrary ELF files are not input.

## Next steps

The test initially uses mappings left by OVMF, then only its own bounded
identity tables. These are not MINIX VM page tables. It proves
only this bounded firmware-exit, memory-map/stack handoff and private
translation switch and one local interrupt return, not
memory allocation or interrupt handling by MINIX. A production loader must
load the actual native ELF64 MINIX kernel, pass its proper boot information
and initialize kernel-owned memory and CPU state. Then bring up VM, interrupts,
context interfaces and native services/IPC. The current i386 EFI loader still
targets the established ELF32 kernel. A successful smoke must not be described
as a successful native MINIX kernel boot. The experiment is for QEMU only.

## Kernel architecture scaffolding

The native descriptor formats and their pure constructors, as well as native
four-level page-table constants, now live under
`minix/kernel/arch/x86_64/include/bootstrap_tables.h` and
`bootstrap_paging.h`. The same headers are compiled by the fixture and
its host tests; the descriptor fixture also verifies a synthetic offset
above 4 GiB without executing or dereferencing it. Storage ownership,
mapping policy, the test handler and CPU activation remain experimental
smoke code. Neither header is wired into the production kernel build yet.

## Experimental architecture build target

The known freestanding native entry and linker script now reside in
`minix/kernel/arch/x86_64/experimental/`. The standalone architecture
builder can produce the test ELF without constructing the EFI image:

```sh
out=$(mktemp -d)
sh minix/kernel/arch/x86_64/experimental/build_bootstrap.sh "$out"
readelf -h "$out/payload.elf"
```

The existing EFI harness calls this same target. It builds only the known
in-tree code, and refuses an existing output file. The linker enforces a
one-page read/execute image, with no writable data or BSS; the build verifies
native ELF64 format, absence of unresolved imports and final relocations, and
the single load segment. This new target is experimental and independent
of the gated production `build.sh` target. It uses no Python or GRUB.

## Native entry ABI

The experimental ELF entry is now the separate architecture assembler
symbol `amd64_bootstrap_start`. It observes the incoming stack pointer and
flags, retains the handoff register, and makes a SysV call into the native
C bootstrap. The C bootstrap confirms stack alignment and ownership and
the expected interrupt and direction flags before printing the new
`NATIVE ENTRY ABI` marker. Pure host tests check the architecture contract
without entering privileged code; the QEMU harness requires the new marker
before the existing ownership and CPU-table markers. The build verifies
that the ELF header points to this exact entry symbol. This is still the known
experimental bootstrap, not the production MINIX kernel entry.

## Native firmware memory inventory

The architecture-specific `bootstrap_memory.c` object now performs the
read-only inventory of the firmware map before the private table switch.
The native descriptor prefix is shared by the loader and the architecture
object. The inventory recognizes the actual descriptor stride, confirms the
owned loader code and data ranges, and accounts for conventional-memory
descriptors and their total page count. The new
`FIRMWARE MEMORY INVENTORY` marker requires both ownership checks and a
nonempty conventional-memory inventory. Host fixtures use 40- and 48-byte
strides and ordinary addresses above 4 GiB. These counts describe the
firmware descriptors; they do not establish which pages MINIX can allocate
or reclaim. No memory is allocated, mapped or reclaimed by this inventory.
The production kernel and VM allocator do not yet use this object.

## Normalized memory-region metadata

The experimental native inventory also produces a bounded list of up to
64 conventional-memory descriptor regions with half-open physical bounds and
unchanged firmware attributes. It sorts by physical base, rejects overlap
between conventional regions or with the known owned code and data, merges
adjacent regions only where attributes match, and checks that the normalized
page count matches the descriptor accounting. A separate
`NORMALIZED MEMORY REGIONS` marker now requires successful normalization
and a nonempty result in QEMU. The host fixtures exercise out-of-order
descriptors, adjacent ranges with equal and different attributes, and gaps,
for both 40- and 48-byte descriptor strides. This is metadata only:
firmware-reported conventional memory is not automatically granted to
MINIX, and no new addresses are dereferenced, mapped or allocated.

## Owned bootstrap region plan

The experimental architecture object `bootstrap_owned_layout.c` provides
one metadata plan for the known EFI-reserved regions. Its shared constants
describe the current allocation: one handoff page, 16 map pages, four stack
pages, two descriptor-table pages, and 32 page-table pages. The loader
shares the page-count constants; the native entry verifies the provided map
and stack addresses against the plan, and the private table builder uses
the same plan for its table arena and stack boundaries. The host fixture
checks actual region offsets and all existing page permissions. QEMU now
requires a separate `OWNED REGION PLAN` marker. This does not allocate new
memory or derive mappings for firmware conventional regions. It only
consolidates the previously reserved experimental layout, not a production
kernel VM layout.

## Native CPU feature discovery

The architecture-specific `bootstrap_cpu_features.c` object now performs
ordinary, read-only CPUID discovery independently of privileged CPU
activation. It confirms long mode and NX support, records physical and
linear address widths, and derives the physical address limit. The native
entry verifies that both already owned allocations fit that limit before
printing the `NATIVE CPU FEATURES` marker. The private page-table
activation retains its existing four-level-mode checks and behavior.
Host fixtures verify normal 48- and 57-bit linear-width descriptions,
unsupported configurations and actual native host CPUID. The test does not
enable additional CPU features or alter the kernel release qualification.

## Physical address accounting

The native `bootstrap_memory_accounting.c` object reconciles the normalized
firmware regions with the physical address limit derived from actual CPUID,
and counts pages below and at/above the 4 GiB boundary, including a region
that crosses it. Both counts must sum to the conventional-memory inventory
before the `PHYSICAL MEMORY ACCOUNTING` marker. Host fixtures cover low-only,
high-only and crossing-boundary descriptions. This is metadata only; no
conventional-memory range is granted, mapped or dereferenced. The isolated
experimental ELF uses size optimization to retain the strict existing
one-page RX linker/loader contract with the new accounting object. This is
not the production kernel's optimization setting.

## Native paging geometry

The shared architecture header `paging_math.h` defines pure four-level
virtual-address calculations: canonicality, per-level table indices,
composition of a canonical address from indices and a page offset, and the
existing lower-half aligned range policy. The native owned-region planner
and actual private identity-table builder/walker use the same common
range and level-index functions rather than repeating shifts and masks.
Host tests verify lower and higher canonical integer addresses,
round-trip address composition and the end of the lower half. They do
not dereference or map the synthetic addresses. The actual QEMU fixture
still maps only its own previously reserved lower-half ranges and requires
the same successful private-table and interrupt-return evidence; supporting
higher-half integer geometry does not enable any new mappings.

## Native table-page footprint planning

The architecture object `paging_budget.c` predicts the exact number of
four-level page-table pages for the known layout: a singleton code page and
a contiguous data range. It counts distinct prefixes at each of the three
non-root levels and includes the root page, without reading any page
tables. The actual private table builder now checks the predicted budget
before constructing its existing reserved tables and requires that the
number consumed equals the prediction. Host fixtures cover shared table
prefixes and ordinary 2 MiB, 1 GiB and 512 GiB boundary crossings as integers.
The existing QEMU private-table activation and interrupt-return markers
now require this exact footprint match. No new table allocation, mappings
or high-address accesses are enabled. The strict one-page experimental
ELF remains in force. Serial markers share their identical prefix and suffix
with unchanged bytes, order and failure checks; duplicate firmware-map
size/stride checks are centralized in the inventory object, which verifies
them before reading the known owned map.

## Native bootstrap page-entry format

The architecture object `paging_entry.c` provides pure constructors for
the existing supervisor-only table links and three fixed leaf access
policies: read/execute code, read-only non-executable metadata, and
read/write non-executable stack. The actual private table builder uses
these constructors instead of assembling the entry bits at each call
site. Frame extraction remains a numerical operation; the existing
owned-table check still restricts every table dereference to its previously
reserved arena. Host tests check exact entry values and the frame-field
round trip for ordinary numerical frames above 4 GiB without accessing them.
The existing host table fixture checks every actual mapped page's unchanged
permissions and exact footprint; the actual QEMU run must retain the
eleven existing markers. This introduces no new mappings, addresses,
allocations or access policies.

## Owned leaf planning and readback

The native `bootstrap_owned_leaf.c` object computes the expected exact leaf
word for a page of the previously reserved code/data layout, and specifies
no leaf outside that layout. The actual table builder consumes the same
plan for every code/data page and immediately reads every constructed leaf
back through the existing owned-table walker before permitting activation.
The builder still rejects replacing an existing leaf and requires the exact
planned table-page footprint; the host table fixture independently checks
every final mapping against its fixed expected access policy. A separate
host metadata fixture exercises all 56 planned pages (one code and 55 data)
at ordinary numerical addresses above 4 GiB, along with the known gap and
end boundaries, without dereferencing any of them. The original one-page
ELF and all eleven QEMU markers remain required. Only the experimental
payload is size-tuned; no new allocation, mapping or access is enabled.

The same native accounting object now reports the largest normalized
conventional-memory region in pages, alongside total pages below and at/above
4 GiB. This is a preliminary fragmentation statistic: a gap or change in
firmware attributes remains a region boundary. The experimental payload
checks that the reported largest region is nonempty and does not exceed the
inventory total before the existing accounting marker. Host fixtures cover
both sides of 4 GiB, crossing it, and adjacent regions with different
attributes. No range is selected for allocation, mapped or reclaimed;
the production kernel and VM allocator do not yet consume this statistic.

The separate native `bootstrap_memory_type.c` diagnostic object provides
stable printable labels for the fifteen memory types defined by the
in-tree EFI header and an explicit unknown label for other values.
The smoke entry point compiles the object as ELF32 and ELF64 and runs a
host fixture against the actual EFI enumeration. This diagnostic object
is not linked into the one-page payload and does not classify regions
as available, map, reserve or reclaim them. The runtime eleven-stage
smoke and release qualification gate are unchanged.

### Standalone bmake diagnostics

The existing portable firmware type and memory accounting objects now
have a separate, explicit bmake target. The shell entry point bootstraps
the repository's own NetBSD make via `tools/make/configure`; no system
bmake or Python build tool is required. From the repository root:

```sh
mkdir -p ../obj.diagnostics
sh minix/kernel/arch/x86_64/experimental/build_diagnostics.sh 32 ../obj.diagnostics
sh minix/kernel/arch/x86_64/experimental/build_diagnostics.sh 64 ../obj.diagnostics
```

Alternatively use `both` once with a fresh external output directory.
Outputs are separate `obj.i386` and `obj.amd64` directories; each
contains two relocatable objects with the matching ELF class and machine.
The build rejects an existing selected directory rather than replacing it.
The compiler must support `-m32` and/or `-m64` freestanding objects and
the host must provide `readelf`. The existing in-tree make bootstrap
requires paths without spaces. A second make with an intentionally failing
compiler verifies the objects are already up to date. The ordinary EFI
smoke invokes the same entry point for both targets before executing its
original host tests and QEMU stages. This builds neither a kernel nor any
new executables for the guest; the full release gate remains unchanged.

### Standalone target-header driver cores

The stable portable driver-core compile check now uses a single bmake
source manifest in `releasetools/Makefile.x86-driver-cores`. To keep
the relocatable artifacts for review rather than the CI temporary copy:

```sh
mkdir -p ../obj.driver-cores
sh releasetools/build_x86_driver_cores.sh 32 ../obj.driver-cores
sh releasetools/build_x86_driver_cores.sh 64 ../obj.driver-cores
```

Use `both` for one run in a fresh external output root. The host
compiler (`HOST_CC`, default cc) builds the in-tree nbmake.
The selected object compiler (`CC`, default cc) uses the MINIX
target header tree for the chosen data model and `-nostdinc`, so
host libc headers cannot satisfy missing MINIX declarations. Each
architecture has its own target-header view, ELF model-suffixed
objects and generated C header dependencies. The build validates
relocatable ELF class/machine, checks the output manifest and repeats
make with a failing compiler to confirm the objects are up to date.
The existing host behavioral fixtures remain distinct checks; this
standalone target compiles only the 18 existing portable cores per
model. It neither links a complete driver service nor runs hardware,
DMA, IRQ or IPC. Native kernel and release qualification are unchanged.

Each model's bmake output also contains a deterministic
`libminix-x86-cores.32.a` or `libminix-x86-cores.64.a` static archive.
A fresh archive is constructed from the one source manifest in
deterministic mode, rather than updating an archive with potentially
stale members. The build compares archive member order and actual member
bytes to the original objects, checks the complete external symbol
index, and makes a relocatable whole-archive link
(`minix-x86-cores.32.rel` or `minix-x86-cores.64.rel`) to verify that
the defined symbol set survives the link. GNU-compatible ar, nm,
ld and readelf are needed. Both compiler and archiver must remain
unused on the second make of unchanged inputs. The relocatable file
is not a MINIX service or executable: no runtime device or system
facility is required or qualified by this check.

The separate link-only consumer fixture now also tests ordinary archive
selection, rather than only linking all members. It compiles two typed
references to the existing public balloon unit-conversion and 9P version
metadata interfaces with the same target headers. An ordinary
`ld -r` with that fixture and the archive (no whole-archive option)
must resolve exactly those requested references and preserve the
definitions from the two selected core members, with no unrelated member
exports. The resulting `consumer/core-consumer.32.rel` and
`consumer/core-consumer.64.rel` contain no entry point. They are never
executed; no function is called, no session or hardware is started, and
remaining target-library dependencies are not qualified.

### Standalone target libc bit routines

A separate bmake archive builds the existing C implementations of
`ffs`, `ffsl`, `ffsll`, `popcount32` and `popcount64` from common
libc without host headers or startup files. It shares the exact
target-header view with the portable driver-core build. From the
repository root:

```sh
mkdir -p ../obj.libc-bits
sh releasetools/build_x86_libc_bits.sh 32 ../obj.libc-bits
sh releasetools/build_x86_libc_bits.sh 64 ../obj.libc-bits
```

The `both` option builds both fresh external model directories in one
run. The five relocatable objects per model are packed into
`libminix-bits.32.a` and `libminix-bits.64.a`. The build verifies
member bytes, complete symbol index and which member supplies the
native-width `popcountl` alias (32-bit or 64-bit). A typed fixture
references all eight public bit-scan and population-count names.
The ordinary archive-only relocatable link must have no remaining
undefined symbols, without linking host libc or a startup object.
The existing host numeric smoke is a distinct check; the new fixture
is not executed and does not qualify a complete native libc or release.

### Standalone target libc string/radix64 routines

The same bmake archive rules also compile the existing `a64l`, `l64a`,
`l64a_r`, `strchrnul`, `mempcpy`, `wmemcpy` and `wmempcpy` APIs.
The common portable C implementation of `memcpy` (not a host symbol or
an architecture-specific assembly substitute) is a seventh source member
of this distinct archive. From the repository root:

```sh
mkdir -p ../obj.libc-strings
sh releasetools/build_x86_libc_strings.sh 32 ../obj.libc-strings
sh releasetools/build_x86_libc_strings.sh 64 ../obj.libc-strings
```

As with the bit-operation cohort, `both` is supported for a fresh
external output root. Each model produces `libminix-strings.32.a` or
`libminix-strings.64.a`, and a separate typed link-only fixture.
It references the seven named APIs but does not directly request
`memcpy`; the copy helper objects must import it and the archive
itself must provide the dependency. The check verifies exact member
bytes, symbol index, all typed public imports and absence of undefined
symbols after the archive-only relocatable link. No host headers or
libraries are used, and the fixture is never executed. This does not
replace the architecture-specific production libc or qualify a
complete native userland.

### Standalone target libc sorting/searching routines

The archive framework also supports a separate allocator-free
`qsort`, `qsort_r` and `bsearch` cohort, built from the existing
`qsort.c` and `bsearch.c` sources. The existing `heapsort` and
`mergesort` implementations require scratch allocations and are
intentionally excluded. From the repository root:

```sh
mkdir -p ../obj.libc-sort
sh releasetools/build_x86_libc_sort.sh 32 ../obj.libc-sort
sh releasetools/build_x86_libc_sort.sh 64 ../obj.libc-sort
```

The `both` option builds both fresh external model directories.
Each `libminix-sort.32.a` or `libminix-sort.64.a` contains two
relocatable target objects; the build verifies member bytes, symbol
index and that neither individual object has an undefined symbol.
A typed consumer checks the three public interfaces, including the
context parameter of `qsort_r` and the model's native `size_t`.
Ordinary archive-only relocatable linking resolves all three symbols
without linking any host library or startup object and without
residual undefined references. The consumer is not executed;
existing numeric/functional host smoke tests remain separate and
this does not qualify a complete native libc or release.

### Standalone target libc floating classification

The shared bmake framework also builds the existing native long-double
classification implementations (`__fpclassifyl`, `__isfinitel`,
`__isinfl`, `__isnanl`, and `__signbitl`). The first four select
the actual i386 or x86_64 C source; the fifth uses the generic
IEEE classifier already checked in the native machine-type fixtures.
From the repository root:

```sh
mkdir -p ../obj.libc-fpclass
sh releasetools/build_x86_libc_fpclass.sh 32 ../obj.libc-fpclass
sh releasetools/build_x86_libc_fpclass.sh 64 ../obj.libc-fpclass
```

The `both` option builds both fresh external model directories.
Each `libminix-fpclass.32.a` or `libminix-fpclass.64.a` contains
five target objects, whose member bytes, symbol index and absence
of external dependencies are checked. The typed link-only fixture
uses the actual target math and machine float headers, checks the
64-bit extended significand and model-specific long-double storage (12
or 16 bytes), and references all five helpers. The ordinary archive-only
relocatable link must have no undefined symbols, without host library
or startup objects. The fixture is never executed, no floating-point
environment is installed, and the original ordinary host numeric
smoke remains separate. This does not qualify a complete native libc.

### Standalone target libutil disk-label data checksum

The shared archive framework now also builds the existing
`lib/libutil/disklabel_dkcksum.c` C data-checksum routine. It is
a libutil subset, not a libc implementation or a disk service.
The signal-set implementation is not part of this independent
archive cohort because it depends on the runtime errno interface.
From the repository root:

```sh
mkdir -p ../obj.libutil-disklabel
sh releasetools/build_x86_libutil_disklabel.sh 32 ../obj.libutil-disklabel
sh releasetools/build_x86_libutil_disklabel.sh 64 ../obj.libutil-disklabel
```

The `both` option builds both fresh external model directories.
Each `libminix-disklabel.32.a` or `libminix-disklabel.64.a`
contains the single target data-checksum object and has no external
dependencies. A typed consumer checks the actual libutil header,
the previously verified 404-byte persistent label layout and
native 404/408-byte structure storage, and the checksum field's
fixed offset. The ordinary archive-only relocatable link resolves
the typed reference without host headers/libraries or startup
objects. The new fixture is not executed; existing host tests on
valid in-memory label data remain separate. No disk I/O, installer,
filesystem or full target libutil runtime is qualified.

### Standalone target narrow and wide string lengths

The shared bmake archive now builds the existing C routines `strnlen`
and `wcsnlen` against the real target headers. The public declaration
of the already implemented `wcsnlen` is exposed under the existing
POSIX.1-2008 visibility guard.

```sh
mkdir -p ../obj.libc-length
sh releasetools/build_x86_libc_length.sh both ../obj.libc-length
sh releasetools/test_x86_libc_length.sh
```

The two model-specific archives each contain two target objects. A typed
consumer link resolves both functions without a host library or unresolved
references. A separate native amd64 host test uses the already linked target
objects for ordinary empty and nonempty string length cases; the host
provides process startup. This does not qualify a guest userspace or full
native libc release. ELF32 compilation and link are verified separately.

### Standalone target wide-character search and comparison

The shared bmake target builds the existing C routines `wcschr`, `wcsrchr`,
`wmemchr`, `wmemcmp`, `wcscmp`, `wcsncmp`, `wcslen`, `wcsspn`, `wcsstr`, `wcscspn` and `wcspbrk`
against actual target headers. The archive includes the portable C `memset`
leaf and five additional existing functions: `wcscpy`, `wcsncpy`, `wcscat`, `wcsncat`, `wmemset`.
It also includes `wcslcpy`, `wcslcat`, `wmemmove` and portable C `memmove`.
It resolves `wcslcat` to `wcslen`, `wmemmove` to `memmove`, and `wcsstr` and `wcscspn` to `wcslen`, and `wcspbrk` to `wcschr`.

```sh
mkdir -p ../obj.libc-wsearch
sh releasetools/build_x86_libc_wsearch.sh both ../obj.libc-wsearch
sh releasetools/test_x86_libc_wsearch.sh
```

The two model-specific archives each contain twenty-one target objects. The typed
consumer validates the target `size_t` and 32-bit `wchar_t` and resolves
all twenty-one public names, including `memset` directly, in an archive-only relocatable link.
The compiler may inline the fixed-size bloom-filter zeroing or reference the
archive's `memset`; unrelated imports remain forbidden. Ordinary wide copying, concatenation, zero
length, padding and overlapping moves are checked as well. A separate amd64-host
functional test checks ordinary wide-string and wide-array searches and comparisons using
the already linked target implementation. ELF32 compilation and link are
verified separately. This does not qualify a guest userspace or full libc.

### Standalone target byte-pair conversion

The existing C routine `swab` is built in a separate archive against
actual target headers. The typed consumer confirms the model's native
`ssize_t` and resolves the public symbol in an archive-only relocatable
link without unresolved imports.

```sh
mkdir -p ../obj.libc-swab
sh releasetools/build_x86_libc_swab.sh both ../obj.libc-swab
sh releasetools/test_x86_libc_swab.sh
```

The native amd64 host test checks ordinary byte-pair conversion of
non-overlapping arrays of even and odd length using the linked target
implementation. The ELF32 model is compiled and linked separately.
This is a user-space library build check, not guest or release qualification.

### Standalone target integer magnitude routines

The archive builds the existing portable C implementations of `abs`,
`labs`, `llabs` and `imaxabs`. Typed references use actual target
headers and validate 32-bit int, model-native long, and 64-bit long long
and intmax_t. The four-member archive resolves all four public names
without external dependencies in each model.

```sh
mkdir -p ../obj.libc-magnitude
sh releasetools/build_x86_libc_magnitude.sh both ../obj.libc-magnitude
sh releasetools/test_x86_libc_magnitude.sh
```

The native amd64 host test invokes the linked target C implementations
on ordinary positive, negative and zero values with representable
magnitudes, including values larger than 32 bits for the wider types.
ELF32 compilation and link are verified separately. These portable C
objects do not replace the existing production architecture-specific
implementations or establish a full native userspace qualification.

### Standalone target integer quotient and remainder

The existing C routines `div`, `ldiv`, `lldiv` and `imaxdiv`
are checked against actual target headers, including all four result
structures and native long. The separate target archive links
`div` and `ldiv` for ELF32, and all four routines for ELF64.

```sh
mkdir -p ../obj.libc-division
sh releasetools/build_x86_libc_division.sh both ../obj.libc-division
sh releasetools/test_x86_libc_division.sh
```

The runtime test also separately compiles the wide division routines
for ELF32 and reports compiler-runtime imports. On the tested GCC
toolchain these include `__divmoddi4`; their ELF32 link is not
qualified and no host compiler-runtime library is substituted.
The native amd64 host test uses linked target C objects for normal
representable integer quotient and remainder cases with nonzero
denominators. It is not a full native libc or guest runtime test.

### Native user-space startup objects

The existing architecture `crt0.S` and common `crt0-common.c` compile
and relocatably link as ELF32 and ELF64 against actual target headers.
Ordinary native MINIX amd64 startup does not require the unported machine
profiling header; the existing include remains for other targets and
profiling. The check verifies entry symbols, native widths of `environ`,
`__progname` and `__ps_strings`, and the remaining libc references. The
existing i386 profiling startup object also compiles.

`sh releasetools/test_x86_crt0.sh`

This qualifies compilation and partial linking only, not a native guest
process, AMD64 profiling or a complete target program link.
The same test now generates the native identification constants using the
in-tree genassym tool and CSU manifest, compiles the existing crti, crtn,
crtbegin, crtbeginS, crtend and sysident objects on both models and partially
links each ordinary startup variant. The init/fini and constructor-list
symbols resolve internally, the DSO handle has target pointer width, and
the real MINIX ELF identification note is present. No guest program or
shared library is executed by these checks.

The test additionally compiles the existing MINIX libc lifecycle sources
`initfini.c`, `atexit.c`, `exit.c` and `getprogname.c` with the
production MINIX `_LIBC` setting and an ordinary C main fixture. ELF32
and ELF64 partial links resolve the entry point, libc initialization,
exit-handler registration and program-name lookup together. The native
width of startup globals and MINIX ELF note are rechecked on the
combined object. Allocation and kernel-mediated process termination
remain external dependencies. No host libc is linked, and no executable,
process initialization or full libc operation is claimed or run.

A second ordinary C main fixture uses `getopt` and `getopt_long` from
the existing libc sources together with the portable C `strchr`,
`strlen` and `strncmp` implementations. The partial link against the
previously checked startup and lifecycle objects resolves both option
parsers, their shared state and the three string functions in ELF32 and
ELF64. The `optarg` pointer follows the target pointer width; the four
integer option-state variables remain 32-bit. The MINIX ELF note is
present. In this intermediate link, environment lookup, diagnostic
output and native process termination remain external references.
This is a compilation/link
check, not a command-line runtime test or complete native process.

The next partial link adds the actual `getenv.c` and `_env.c`
implementation and its common red-black tree and string/memory
dependencies, together with a typed caller of `getenv` and `getenv_r`.
It resolves the environment import from the earlier command-line
program in both ELF32 and ELF64. The native source selection is checked:
`strcspn.c` supplies `strcspn` on ELF32, while the combined `strspn.c`
supplies it on ELF64. The combined object retains the MINIX note and
native-width `environ` and `optarg`. The two existing sources containing
unused callback/context parameters are compiled with that single warning
disabled; all other strict checks remain in effect. In this environment
link, native allocation, errno, diagnostic output and process
termination are still external.
No environment operation is executed by this compile/link check and
no host libc is substituted.

The following partial link adds the actual non-reentrant MINIX libc
errno objects (`_errno.c` and `errno.c`) and the existing
`reallocarr.c` and `reallocarray.c` wrappers, together with a typed
caller of the public array-allocation interfaces and errno. ELF32
and ELF64 both resolve the errno accessor and the array wrapper
import from the environment implementation. The errno object retains
its 32-bit integer size, while the existing `environ` and `optarg`
objects use target pointer width. The MINIX ELF note is rechecked.
In this array-wrapper link, the underlying allocator, diagnostic
output and process termination remain external references. The test only qualifies compilation and
partial linking; it does not allocate memory, exercise errno in a
native process or execute a guest application.

The stdio partial link adds the actual target `printf`, `fprintf`,
`vfprintf`, `fputs`, `fputc`, `puts`, `warnx` and `vwarnx`
implementations, the existing standard-stream table (`findfp.c`)
and the needed portable string/memory routines. It resolves the
ordinary diagnostic-output imports from the previous command-line
program in ELF32 and ELF64. A typed client references these public
output interfaces, and the linked standard-stream table must contain
exactly three target `FILE` objects, as measured from the real target
header. The existing native-width startup globals and MINIX ELF note
are rechecked. In this stdio link, the stream backend, locale and number
formatting dependencies, underlying allocator and process termination
remain external. Neither stdio initialization nor actual output is
executed by this check, and no host libc is linked.

The following step adds the actual stdio stream callbacks, buffer and
flush implementation (`stdio.c`, `fvwrite.c`, `wsetup.c`, `wbuf.c`,
`fflush.c`, `makebuf.c` and `fwalk.c`), together with the existing
`setvbuf`, `setbuf`, `fileno`, `ferror`, `feof` and `clearerr`
functions. The temporary target include view reproduces the installed
`fcntl.h` mapping from `sys/sys/Makefile`. The combined partial link
in each model resolves the earlier stream callback and buffering
imports. A typed client references the actual public functions rather
than the status macros; `off_t` remains 64-bit and `size_t` follows
target pointer width. The three-stream table and MINIX ELF note are
rechecked. File operations requiring native system support,
locale/number formatting, underlying allocation and process termination
remain external. No stream is opened, read, written or flushed by
these compilation and link checks.

The stream stage also verifies the native `snprintf` provider aliases
separately. CI #136 on Ubuntu GCC 13.3 failed the original assertion for
`_snprintf`: under the compiler's default fortify configuration,
`makebuf.c` imports the public `snprintf`, while Debian GCC 14.2
imports the internal namespace alias `_snprintf`. The corrective
check compiles the actual target provider in `vsnprintf.c` and verifies
that these names have the same object-code address and size, with a
strong implementation and weak public alias. Exactly one of the two
imports must exist in the buffer object and remain unresolved in the
stream partial link. This retains the compiler's fortify settings and
the other symbol, size and ELF-note checks, and gives precise
diagnostics if an assertion fails. It does not link the provider, any
host libc or a guest executable.

The subsequent formatting link adds the actual target `vsnprintf.c`
and `vasprintf.c` implementations. It resolves the previously external
snprintf dependency and verifies all eight strong/internal and
weak/public alias pairs for the ordinary and locale-specific
`snprintf`, `vsnprintf`, `asprintf` and `vasprintf` interfaces.
The typed client imports the four ordinary public functions, and the
combined relocatable ELF32/ELF64 objects retain the native-width
startup globals, offset and size types and MINIX ELF note.
Underlying locale, number conversion, allocation, file operations and
process termination remain external; no formatting or allocation is
executed in a native guest by this test.

The locale-data stage now links actual `global_locale.c`, `localeconv.c`
and `nl_langinfo.c` with that program. The global and C locale objects
must have the same size as the target `struct _locale`; its actual C cache
must match `struct _locale_cache_t`. A typed client imports the ordinary
and explicit-locale query interfaces. The native locale handle and
existing startup globals are checked at the target pointer width.
Character conversion/default rune tables, error strings, number
conversion, allocator and file operations are still external.
This is a compile/link qualification, not an executed locale test.

The next partial link adds the actual checked-in `lib/libc/gen/errlist.c`
and a typed caller of the public error table/count. The separate
`sh releasetools/test_minix_errno_table.sh` verifies that the standard
96 positive MINIX errno messages match the target header and that the
historical 99-entry table (including 0, 97 and 98) is unchanged.
Both ELF models verify the exported error-count integer, error-list
pointer and table size, plus the still-external native dependencies
and MINIX note. This qualifies the existing libc data, not a guest
execution or a new interpretation of service-internal statuses.
The historic AWK generator is used by other build paths; regenerating
their outputs and deciding their separate mapping is not part of this
partial-link qualification.

The next partial link adds the actual native `runetable.c` default
rune locale and `__mb_cur_max.c` multibyte-size variables. A typed client
imports the default rune object and standard `MB_CUR_MAX` value. Both
ELF models verify the default object's hidden visibility and size against
the real target `_RuneLocale` declaration, native size_t widths of both
multibyte variables, the historic errno-table dimensions and MINIX note.
The actual citrus conversion provider, C character tables, number
conversion, allocator and file operations are still external.
No character conversion or native guest execution is qualified.

The next partial link adds the actual static C locale classification and
case tables from `ctype_.c`, `tolower_.c` and `toupper_.c`. Ordinary
typed unsigned-byte callers use the target `ctype.h` inlines; their three
data-pointer imports resolve in both ELF32 and ELF64. Each immutable
table contains EOF plus 256 entries of two bytes (514 bytes), while the
exported pointers retain the native width and the MINIX note remains
present. This is static table and ABI/link qualification only. Shared
libc guard-page behavior, citrus conversion, native execution and the
remaining libc/syscall providers are not qualified.

The next static partial link resolves the actual C locale's default
Citrus provider using `citrus_ctype.c` and `citrus_none.c`. The typed
client refers to the native provider's multibyte limit and ordinary
single-byte character conversion interface. Both ELF models compare the
provider record and operations table with their target declarations and
retain the native-width data pointers and MINIX note. This qualifies the
existing non-dynamic backend at compile and partial-link time. Neither
guest character conversion nor dynamically loaded locale modules have
been executed; the remaining libc and syscall providers are external.

The isolated Ubuntu CI reuses QEMU/OVMF only when both packages have
installed status, QEMU reports its version, and both required 4 MiB OVMF
firmware files are present. Otherwise it refreshes the runner's signed
APT sources and downloads the required packages with bounded acquisition
steps before a no-download installation. A failed acquisition or missing
firmware fails the job rather than skipping the smoke matrix. The
prerequisite control-flow test uses local command fixtures; it does not
install packages or run QEMU. The actual firmware and smoke matrix are
still qualified by the separate QEMU job.

## Native release prerequisite: MINIX machine libc helpers

The source-controlled release gate still rejects native amd64 tools/release,
but the first missing machine-specific libc build manifest now contains
actual native code: `minix/lib/libc/arch/x86_64/Makefile.inc`. The
`cpu_helpers.c` unit implements ordinary userland CPUID, the legacy processor
class and feature queries, and the 32-bit halves of the cycle-counter result.
The frame-pointer helper uses the native pointer width. The shared clock
helper can compile without importing filesystem declarations. No native
IPC entry selection, signal context, kernel invocation or device operation
is enabled. The historical i386 entry selectors are not advertised by this
native amd64 implementation. VMware's nonstandard host-time extension is
not qualified here.

Run `sh releasetools/test_amd64_machine_libc.sh`: it builds or reuses a native
NetBSD host make, evaluates the real architecture/source manifest, compiles
the actual ELF64 sources, archives and relocatably links all six symbols,
checks the new shared header and clock/debug sources in i386 ELF32, and
runs ordinary CPU-observation fixtures on the host. This is not a guest
execution, complete libc, or full target toolchain build.

Remaining tracked entry prerequisites include the native kernel make
manifest and linker script, native VM page-table header, MINIX IPC
constants and the native libc syscall manifest. The libsys architecture
manifest now starts with the shared clock module below. Presence alone does not qualify them; the full gate stays in
place until the actual kernel, VM, IPC and userland are qualified.

## Native release prerequisite: shared x86 libsys clock module

The real amd64 libsys architecture manifest now selects the same
counter arithmetic source as i386. Native counter observation and
unsigned elapsed ticks link with the already built libc machine helpers.
Conversion of ticks to microseconds takes an explicitly known frequency;
the existing i386 calibrated wrapper delegates its numeric conversion
to this common code. No amd64 kernel calibration, delay service, idle
query, driver activation or native IPC path is enabled. Shared 64-bit
split/join helpers now preserve their historically 32-bit halves under
both LP64 and ILP32 without changing the existing public signatures.

The combined machine test evaluates the actual libsys source list with
nbmake, compiles both data models, links the existing i386 calibrated
wrapper relocatably, and links a native ELF64 libsys clock archive with
the actual libc archive. Independent ordinary host fixtures check
split/join, elapsed ticks and known-frequency conversion. Only clock
helpers are present in the new native libsys manifest; the other
native libsys services and the full release gate remain unqualified.

## Native release prerequisite: separate x86 cross binutils

The native build configuration distinguishes `x86_64-elf64-minix`
from the existing `i586-elf32-minix` (and ARM ELF32) namespace.
Unqualified amd64-specific device options have explicit disabled defaults
so that make can evaluate the architecture without selecting unported
features. This does not open the full `build.sh` gate.

The extra Binutils 2.23.2 patch adds a native ELF64 BFD target and the
`elf_x86_64_minix` linker emulation using the ordinary x86-64 ELF format
and existing MINIX linker conventions. The source also accepts the new
MINIX target in the Clang x86-64 target-info/driver code and requests
the 64-bit assembler and linker emulation; the Clang rebuild and its
new driver/preprocessor tests remain a separate qualification.

For an explicit separately built cross Binutils component (not a full
release), supply the GNU release archive from your local verified cache:

```sh
JOBS=4 sh releasetools/build_x86_minix_binutils.sh 64 /path/binutils-2.23.2.tar.bz2 ../binutils-amd64
JOBS=4 sh releasetools/build_x86_minix_binutils.sh 32 /path/binutils-2.23.2.tar.bz2 ../binutils-i386
```

The script pins the signed archive's SHA-256, applies the repository
patches in order and builds GAS, LD and binutils (not Gold). The test
uses the resulting tools, not host substitutes, to assemble actual
ELF objects, perform relocatable and static links and inspect the
MINIX note from in-tree startup declarations. The trivial executable
is **not executed**. This is cross-binutils qualification only, not a
native Clang, dynamic runtime linker, kernel or full native release.

The LLVM-specific platform selection now uses the same
`MACHINE_GNU_PLATFORM` as the target-prefixed tools. Previously its separate
configuration still supplied `x86_64-elf32-minix` to LLVM configure. Native
nbmake evaluation checks all three target names and the actual `--host`
argument. For these Clang-only host tests the optional Gold plugin is
explicitly disabled (normal build defaults unchanged). With
host-built nbmake, no Binutils archive or plugin header is needed:

```sh
sh releasetools/test_x86_minix_llvm_config.sh /path/to/nbmake
JOBS=4 sh releasetools/test_x86_minix_clang_host.sh /path/to/nbmake ../clang-host-check
```

The first test invokes the real LLVM configure recipe for amd64, i386
and ARM, checks the generated host/default target macros and Clang config.
The second builds the actual host LLVM Support, TableGen, Option and MC
libraries, both TableGen executables, generated headers and the Clang Basic
and Driver libraries with native nbmake. It links and runs a host-only
probe of the real target/driver implementation: MINIX identity, pointer and
long widths, and ordinary assembler/linker command plans for both x86
architectures. The output directory must be new. No planned compiler job
is executed by this library-only probe. The native target runtime and
full MINIX release still require qualification.

To attempt the full native host cross-compiler (not a MINIX release), add
`full` to the same shell command with a new output directory. This builds
all libraries required by the in-tree `tools/llvm-clang` manifest and the
actual Clang executable, then checks ordinary ELF32 and ELF64 object
output with that executable. A dedicated CI workflow on `tests/minix-amd64-clang-*`
keeps this longer build separate from the short port checks; it does not
execute target programs, or enable the native release gate. The
[full host compiler CI #2](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51640039175)
passed at `d572de77858bfac118742a69b9b3aee0335ec911`: the actual compiler
produced ELF32 and ELF64 objects. This is not a native guest build.

The native startup link now also includes both real libc locale conversion
sources (`multibyte_c90.c` and `multibyte_amd1.c`) from the libc manifest.
A typed target-header client references `mbrtowc`, `mbsinit` and `wcrtomb`;
ELF32 and ELF64 relocatable links resolve the public C90 and AMD1 conversion
interfaces (including locale variants), retain the MINIX note, and verify
128-byte `mbstate_t` and four-byte `wchar_t`. This is a link/ABI qualification
of the existing static Citrus path, not execution of a native guest or
qualification of dynamic locales or complete libc.

The full host compiler lane now additionally invokes the complete native
startup/partial-link test using the newly built Clang executable with
explicit MINIX target triples and its own builtin header source directory.
The ordinary host compiler retains its role for host-executed fixtures;
all target compilation warnings, symbols, ABI sizes and MINIX notes are
checked as before. [CI #3](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51646611752)
passed on `dc8e59177385a399e8c1479c03d1246cd49c9563` (39 startup checks).

The next qualification uses the two separately built MINIX Binutils
2.23.2 trees. Set both `X86_BINUTILS32` and `X86_BINUTILS64` to their
respective build directories; supplying only one is rejected. The startup
test uses each actual MINIX linker emulation, target archive tools and
independent ELF readers. Native gdtoa objects are extracted from a real
archive on demand by the linker. The dedicated workflow obtains the same
verified archive bytes, whose SHA-256 is checked before either build.
The combined Clang + Binutils qualification is not a guest execution.
The native release gate is unchanged.

## Native release prerequisite: MINIX thread library

The normal library build order requires `minix/lib/libmthread` before
libc. The native SDK qualification uses the production nbmake Makefile
and checks its installed public header. It builds and installs the
complete i386 archive (eleven members). The initial AMD64 qualification built three objects. It now builds ten
production object targets: `attribute.o`, `condition.o`, `event.o`, `key.o`,
`mutex.o`, `pthread_compat.o`, `queue.o`, `rwlock.o`, `misc.o` and `scheduler.o`, independently
relocatably linking the actual group without installing a partial archive.
The last two are compile/link only; native context imports remain unresolved. Key lifecycle
is not executed through the host pthread ABI.
The test checks ELF class and machine, links the ordinary mutex
compatibility wrapper with its library implementation, and links an
attribute client. The AMD64 attribute client runs through the host's
ordinary C allocation ABI; it does not switch a target thread context.

Run this isolated qualification with host-built nbmake:

```sh
sh releasetools/test_native_host_compat.sh /path/to/nbmake
```

The AMD64 public `machine/vmparam.h` page-unit contract is now installed
(see below). The remaining native thread library prerequisite is native stack setup/reset support in
`allocate.c`, followed by qualification of the native context interfaces
used by the scheduler. These depend on the target VM and libc context
implementation, not a Linux host replacement. Preserve the existing
unsupported-platform checks until that work can be verified; validate
the complete library with actual native ordinary thread lifecycle tests
before qualifying it for full release. The full AMD64 release and guest
boot remain outside this test.

## Native release prerequisite: portable libutil formatting

The native SDK test also builds the production `lib/libutil` make targets
`strpct.o`, `snprintb.o` and generated `parsedate.o` for each native ELF class. It checks the
installed public header and METALOG entry, and relocatably links an
ordinary formatting and typed date client against the actual objects. The host
compatibility archive independently exercises the same snprintb source.
The real make dependency graph now generates the date parser using the
production in-tree NetBSD BYACC built through tools/yacc; an independent
ordinary generated parser produces the expected arithmetic result. The SDK
test compiles and relocatably links the production date object but leaves native
time imports unresolved; it does not execute the target date parser on the host
or install an incomplete libutil
archive. This stage does not qualify the remaining library or execute a
native MINIX guest.

## Native release prerequisite: Flex runtime

The regular target library list includes the Flex runtime. The SDK
qualification builds the complete production `libl.a` for both x86
targets and installs its `libfl.a` alias via the original nbmake
rules. It verifies both ELF archive members and the METALOG records.
A real host Flex generates an ordinary word/number scanner, which
is compiled with the installed target headers and relocatably linked
to the installed library; the independent host build runs the same
source through the library's main loop and EOF wrapper. Host
`flex` is required; yacc is built from the source tree. This is library qualification,
not execution of an AMD64 MINIX guest.

## Native release prerequisite: public AMD64 page units

The production AMD64 header manifest installs `machine/vmparam.h`
with public userland page units derived from the existing machine
parameter contract (4096-byte pages). The native SDK fixture verifies
the installed file and METALOG, ordinary round/truncate arithmetic
in actual ELF32 and ELF64 objects, and a wide AMD64 arithmetic example
through the host ABI. Kernel and standalone inclusion remain explicitly
unsupported. This is not a VM address layout, page-table or thread
context implementation, and does not open the native release gate.

## Native release prerequisite: in-tree M4 and libelf

The SDK test now builds the original NetBSD host M4 through `tools/m4`
and executes an ordinary macro expansion. It uses that real generator
for the three production libelf C generation targets in both data models,
installs `libelf.h` and `gelf.h`, compiles the actual lexical
`elf_hash.o` with strict target headers and links a typed client.
The small AMD64 symbol-name hash client runs with the host C ABI;
no target parser or complete libelf is executed.

A full production libelf archive build was attempted but remains blocked
by legacy compiler diagnostics in the inherited library. No warnings
were disabled and no partial libelf archive was installed. This is
a measured build prerequisite, not a complete native system release.

Host SDK checks require successful tool invocation before checking its output.
An empty undefined-symbol list is valid only when the symbol reader succeeds;
a failed reader or partial output cannot qualify the object. The standalone
capture regression exercises successful empty and nonempty output and failure.
This is a test-integrity check, not a native AMD64 operating-system release.

The static compiler-rt arithmetic probe selects 15 providers per data model from
the actual libc manifest (including native i386 assembly where selected).
It checks ELF class and machine, compiles a typed client, verifies compiler-generated
division imports and explicitly referenced shift, multiply, compare, count and
quotient/remainder providers, and requires a link with no undefined symbols.
On a compatible x86-64 build host the host-ABI probe additionally executes
expected-value arithmetic cases; this is not boot or execution of MINIX.

The next arithmetic qualification expands the selected non-trapping family to
28 ELF32 and 32 ELF64 manifest-selected objects. It compares exact archive
members, links the **whole** archive (not merely referenced objects), checks all
expected symbols and requires zero undefined symbols before host execution.
The host AMD64 expected-value cases include the ordinary 32-, 64- and 128-bit
integer functions. The production libc archive, target Clang lane and native
guest are separate qualifications.

The host-cross-compiler qualification now additionally builds the selected
non-trapping component archive through the real native NBMake and
production bsd.lib.mk, filtering the real compiler-rt source manifest and
retaining its per-source options. Both independent ELF32 and ELF64 archive
builds must contain precisely the qualified members, with the correct ELF
class and machine on every object. The subsequent whole-archive link and
host arithmetic execution use this NBMake-built archive. This is a genuine
component build prerequisite, not the complete production libc archive,
MINIX-target Clang qualification, or a runnable AMD64 system.

The production stdlib manifest now lists imaxdiv.c once and no longer
incorrectly suppresses it in the x86-64 architecture fragment (ldiv.S
provides ldiv, not imaxdiv). Native NBMake verification originally found
two imaxdiv.c entries: duplicate selection defeated the intended exclusion.
The corrected manifest builds thirteen ELF32 and twelve ELF64 ordinary stdlib
objects using production bsd.lib.mk, with native assembler-selected
abs/div/labs/ldiv and i386 llabs providers. It also includes the portable BSD
quad arithmetic and queue operations (`qabs`, `qdiv`, `insque`, `remque`).
It verifies all fifteen public symbols and whole-component link closure against
the qualified compiler-rt archive. AMD64 host ABI executes normal signed
division, magnitude, qsort/qsort_r, bsearch and queue insertion/removal examples.
This does not claim
a complete libc or target Clang/native guest build.

The separate **MINIX production x86 host archives** workflow uses the
host compiler and native NBMake without target-Clang/Binutils overrides.
It requires exactly eight output markers: both production compiler-rt
archives, both production stdlib component links, both production string
component links and the two ELF64 host execution checks. It retains the actual log and checkout/tree. This avoids
mistaking the independent target-Clang lane for production NBMake
qualification. A successful host workflow is still not an AMD64 guest.

A new production string component uses the real common source search paths,
libc string manifest, architecture fragments and duplicate C/assembler
selection rule in NBMake/bsd.lib.mk. Each data model builds 23 objects
(12 actual architecture-selected assembly and 11 portable C), verifies exact
manifest/member lists and actual compile inputs, all 23 public symbols, ELF class/machine and a closed
whole-archive link. AMD64 host ABI executes ten groups of ordinary string
comparison, search, tokenization and copy operations. Together the three
component families qualify 131 objects, not the complete libc or native MINIX. Host CI #3 exposed
NBMake choosing architecture `memcmp.S` for the declared `memcmp.c` and
Ubuntu GCC injecting a fortified `__strcat_chk` reference in the bare client.
The gate now verifies the actual compile input for every member; only the
ordinary test client explicitly undefines the host fortification macro,
leaving all archive build options unchanged. Fortified libc wrappers require
separate qualification.

The next build extends that same production string archive, rather than
adding separate synthetic libraries: 58 actual objects per architecture
(13 assembler and 45 portable C), including 24 non-allocating wide-character
functions and eleven further ordinary narrow-string functions. It verifies
each actual resolved compile input, 58 exported public symbols, exact
archive members, native 32-bit `wchar_t` in both data models and a complete
whole-archive link. The AMD64 host client runs 29 groups of expected ordinary
operations including Unicode text, tokenization, comparisons, copies, search,
byte swapping and display-mode formatting. This is 201 total production
objects for the three component families (99 ELF32 and 102 ELF64), with
allocation-dependent wide duplication and locale-specific case folding still
outside this component. The combined eight-marker CI gate is retained and
now requires 58 members in each string archive. This is not a full libc or
native guest.

The next production archive is stdio in the inherited `AUDIT` source
profile (102 objects for each architecture; the five explicitly excluded
legacy entries remain outside this qualification, without changing
normal release selection). Real NBMake/bsd.lib.mk compiles every selected
source with strict diagnostics, checks every actual input, archive member,
ELF class/machine and 26 ordinary API/internal stream providers. A typed
client uses target headers and links the whole archive relocatably; actual
`FILE` sizes are 88 bytes (i386) and 152 bytes (amd64), with three stream
objects at that stride. The client is not executed against host stdio.
Three inherited compilation issues were addressed without disabling
warnings: wide input uses the API's `wint_t` type, and EOF callbacks
explicitly mark unused arguments. No scanner runtime test is claimed.
The real previously qualified string archive is retained and linked with
stdio, resolving exactly eight ordinary string imports with no new imports;
68 external target imports remain in the local baseline, or 69 with the
host's fortification macro enabled. They are reported explicitly and not
replaced with host stubs. The combined twelve-marker gate now covers 405
actual production objects across four component families (201 ELF32 and
204 ELF64). This is an archive/build prerequisite, not a closed full libc,
functionally tested native stdio or bootable AMD64 release.

The next numeric conversion dependency stage builds 62 objects per data
model through actual NBMake/bsd.lib.mk and the real gdtoa, locale, stdlib
and generation manifests. It includes the complete 19-object gdtoa
selection for MINIX, 24 ordinary narrow/wide numeric conversion objects
and 19 floating-point classification/constant providers. Production
`Honor_FLT_ROUNDS`, native arithmetic headers and every actual compile
input are checked, along with exact members, ELF class/machine, selected
public/private symbols and a typed target client. The wide unsigned
conversion template now compares its integer result with an integer
sentinel, matching the signed template and removing a compiler diagnostic;
no algorithmic or release selection change and no conversion runtime test.
The real stdio, string, numeric and compiler-rt archives are linked together
relocatably, without host stubs. The numeric archive resolves exactly 16
former stdio/string imports; genuine 32-bit arithmetic imports introduced
by the numeric code are resolved by the already-built compiler-rt archive.
The only new remaining transitive imports are `fegetround` and `wcstombs_l`.
The local ordinary ABI link now has 54 remaining imports per model (55
with the host's default fortification macro); 14 fewer than before.
The sixteen-marker host workflow covers 529 actual component objects
(263 ELF32 and 266 ELF64). This is a material libc link prerequisite,
not a complete native libc, implemented native locale runtime, or a full
MINIX AMD64 release.

The next production locale component builds 68 objects per data model
through NBMake/bsd.lib.mk: the 27 non-numeric entries of the locale manifest
(the nine numeric entries already belong to the numeric archive), all 23
Citrus entries, seven general character/error-table providers and eleven
ordinary string/collation/duplication/error-message providers. The inherited
MINIX static encoding-module configuration remains in effect; no dynamic
module loading or locale data parsing is executed or newly enabled. The
build checks real compile inputs, every archive member and its ELF class
and machine, production `WITH_RUNE`, public conversion/classification
symbols and a typed target client. Strict compilation found an inherited
signed/unsigned rune-table comparison and explicit unused callback
arguments; portable type comparison and unused-argument annotations fix
these without warning suppression or changing module behavior. Linking
the actual locale archive with the retained numeric, stdio, string and
compiler-rt archives resolves exactly 26 former imports and closes the
internal Citrus dependency set. Eight new real transitive imports remain;
there are 36 unresolved imports per model locally, or 37 with host
fortification enabled (18 fewer than the previous stage). No host stubs
or execution of the target locale subsystem are used. The twenty-marker
host workflow covers 665 real objects across six component families
(331 ELF32 and 334 ELF64). Native locale runtime, the complete libc and
bootable native AMD64 MINIX remain separately unqualified.

The following integrated stage retains all six earlier production archives
(including the previously separate stdlib archive), builds all six
entries in the real libc time manifest via NBMake/bsd.lib.mk, and selects
and compiles the architecture-specific fenv provider from the actual
libm manifest. It also builds 18 ordinary utility objects selected from
the production gen and stdlib manifests: option parsing, base conversion,
sorting, path-name components, human-readable quantities, program-name
queries and diagnostic wrappers, and the existing reallocarr/reallocarray
API wrappers (not an allocator implementation). The no-op setprogname
explicitly consumes its unused argument without changing its behavior.
Each target archive is checked against its exact manifest and actual
source paths, every member's ELF class and machine, and ordinary typed
client imports and provider symbols. Both linked models resolve three
prior imports (`_strftime_l`, `fegetround`, `_reallocarr`) and expose three
new ones (`__time50`, `access`, `__progname`). The remaining dependency
count is unchanged at 36 in the unfortified build. With the host compiler's fortify
macro, two further ordinary checked-library imports (`__memmove_chk`,
`__strcpy_chk`) remain, for 39 rather than the previous 37. An independent
host-ABI ELF64 test executes only the actual
difftime and fenv providers, checking positive/negative/zero time
differences, a date after the 32-bit timestamp boundary, and two
floating-point rounding modes with restoration. The combined target
archive and its locale/timezone and OS backends are not executed. The
twenty-five required markers now cover 715 real compiled objects
(356 ELF32 and 359 ELF64); this remains component qualification, not a
complete native libc or a bootable AMD64 release.

A subsequent SDK integration step preserves the same 715 compiled
objects, rather than counting a second build as new coverage. It assembles
the seven checked libc component archives into a qualification-only
`libc-components-sdk.a` (327 ELF32 / 326 ELF64 members), keeping the
actual compiler-rt (28 / 32 members) and the single architecture-selected
libm rounding object in separate archives. It rejects duplicate or
unexpected archive members, verifies every libc member's ELF class and
machine, compares every aggregate member byte-for-byte against its
original archive and assembles the same objects twice in deterministic
order. It physically moves the library directory, checks the relocated
archives, and compares actual whole-archive link symbol names, kinds,
sizes and unresolved imports against the separate components. The
ordinary typed client then links these three relocated static archives
on demand through the library search path, checking that the linker
selects the installed archives, that no OS imports or unrelated whole-
archive providers are pulled into the client and that omitting either
libc or the math archive leaves the expected unresolved functions.
Its ELF64 host-ABI execution checks ordinary arithmetic, sorting,
searching, string operations, time difference and rounding restoration.
The same client is linked (not executed) for ELF32. All 32 markers are
required by the existing host workflow. This is a staged, relocatable
**component** library qualification, not a complete libc installation,
system sysroot, target runtime or native MINIX release.

The production `build.sh` target gate is unchanged: at this stage five of its
eight named source prerequisites are still absent from the tracked tree
(native kernel build and linker inputs, VM and IPC architecture headers, and
the native libc system-call makefile fragment). The inherited NetBSD AMD64
include directory and the MINIX libc/libsys architecture makefiles are present.
Even adding these files would not establish working native behavior: the gate
must stay closed until the complete port is actually qualified.

### Production archive recipes with the native target compiler

The full native Clang host workflow additionally selects the actual
MINIX-target Clang and matching GNU MINIX linker, archiver and ranlib for
the production NBMake compiler-rt, stdlib and narrow/wide string component
recipes. Both target identities and pointer widths are checked from
compiler-generated macros, not injected into the target fixture.
The candidate covers the existing 28/32 arithmetic, 13/12 stdlib and
58/58 string archive members (201 objects across the two data models).
It checks the actual manifests, ELF classes/machines, and closed
relocatable links, without replacing the independent host checks.
Four distinct native markers are required; the generated target objects
are not executed. The native lane must succeed in hosted CI before
claiming qualification. This does not open the full AMD64 release gate.

The next native qualification stage builds the production stdio AUDIT
(102 members per model), numeric/gdtoa (62) and locale/Citrus (68)
components using the same actual compiler and matching MINIX binutils.
Together with the previously qualified runtime, stdlib and string
components this is 665 compiled objects (331 ELF32 and 334 ELF64).
Each archive is built in a new directory; native dependencies must carry
the same toolchain identity, and the original exact source/member,
ELF data-model, typed client and dependency delta checks remain required.
The hosted native workflow requires sixteen distinct component and
dependency-link markers. The independent host-GCC qualification stays
unchanged. The actual [native Clang CI #24](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51861693798)
passed all sixteen markers on the exact candidate tree. Native Clang
produced 665 objects and closed the expected locale and arithmetic
dependencies; 36 external imports remained per model after the locale
stage. This is component-build qualification, not an execution test,
a complete target libc, or an open release gate.

The next stage uses the same native tools and verified input provenance
for the six production time objects, the rounding provider selected by
the actual libm manifest and 18 ordinary utility objects per model.
The libm manifest's GCC-only rounding flag is not passed to Clang.
It then builds the three physically relocated qualification SDK archives
with the target archiver and linker. Both ELF models must match the
original member bytes and symbol inventories and close the typed
demand-linked client with no external target imports, including the
two independent missing-library controls. The native lane now requires
30 markers across 715 real compiled objects (356 ELF32 and 359 ELF64).
No native time or SDK client is executed; the separate host tests remain.
The actual [native Clang CI #25](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51867917089)
passed all 30 distinct markers on the exact candidate tree, including
the two relocated SDK consumers and missing-library controls.
The full component archive still has 36 external imports per model.

The next stage builds the entire production static `libm.a` through its
own Makefile and bsd.lib.mk with the same target Clang and matching
MINIX binutils. It requires the complete 317-member manifest for each
data model, actual compile commands, ELF class and machine, and
byte-identical archive members. An ordinary typed math client demand
links through the new libm and the previously checked numeric and
compiler-rt archives, checks expected providers and zero remaining
imports; omission of libm must retain the eight math imports.
The two math archives overlap in component coverage with the existing
SDK (for example fenv), so their 634 members are not 634 new unique
sources. Local manifest-only checks passed; the actual native build
awaits hosted CI. Native objects are not executed, and the full OS
release gate stays closed.

[Native Clang CI #26](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51875053589)
passed all 34 markers, including both actual complete libm archives,
both closed math clients and missing-library controls.

The next native stage adds the real production static compression
libraries, libz (15 members) and libbz2 (7 members) for each x86
model. It requires the complete unique manifests, matching target
compiler commands, ELF class and machine, and member byte equality.
Ordinary compression clients demand-link against the actual target
archives and previously qualified string archive. The expected
remaining libc imports are explicitly checked, and omitting either
compression archive must leave its public client imports unresolved.
Local manifest checks passed; actual native compilation, linking and
target runtime are not yet qualified. This is not a full release build.

[Native Clang CI #27](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51881006364)
failed compiling zlib's gzip component because the source-only include
view omitted the public fcntl.h alias defined by sys/sys/Makefile.
The compression stage now queries that actual NBMake alias manifest
and checks the exact target header before compilation. Both local GCC
host-model production NBMake archives (15 zlib and 7 bzip2 members
per x86 model), and their exact residual client imports, passed with
the corrected header view. A new native Clang run is required; no
target code or native execution claim has changed.

[Native Clang CI #28](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51887879726)
passed all 42 required markers including both full libm archives and all
four production compression archives and demand-linked clients.

The next stage uses the existing production Expat (three members) and
libintl (seven members) NBMake recipes for each x86 model. It checks the
unique manifests, native compiler provenance, every archive member's
ELF class/machine and byte identity, and real typed ordinary XML
incremental callback and text-domain clients. Links use the previously
qualified string and compiler-rt archives; the arithmetic dependency of
32-bit Expat closes, while the actual residual libc imports remain
explicitly checked, including the missing-library controls. The eight
host-model GCC checks passed using the actual production archive recipes.
The native Clang run and target execution remain separate; this is not
a complete native runtime or release.

[Native Clang CI #29](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51894535697)
passed all 50 markers, with all four real Expat/libintl archives and
typed demand-linked clients including missing-library controls.

The next stage uses the actual production bsd.prog.mk Makefiles for
echo, basename, dirname and yes in both x86 models. It builds their
eight ELF relocatable objects, checks the exact source and object
manifest, direct imports, resolved public component providers and
remaining mandatory/weak imports, and repeats the link without those
components as a negative control. The ordinary basename source uses
a NULL pointer comparison and size_t string lengths rather than a
character constant comparison and narrowing to int. The eight GCC
host-model production object/link checks and seven ordinary basename
host-libc suffix/argument cases passed. This is not a complete target
executable, native execution or full release.

[Native Clang CI #30](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51899866764)
passed the preceding library stages but rejected echo's main with
-Wmissing-prototypes. The new ordinary-program probe incorrectly
requested freestanding C, unlike the production userland build.
The corrected recipe retains strict diagnostics and -fno-builtin but
uses hosted C and checks __STDC_HOSTED__ and the evaluated NBMake flags.
All eight GCC host-model object/link checks and seven basename host
cases still pass; native Clang qualification is pending.

### Complete production libc build graph

The release-graph qualification now asks the real production `lib/libc`
Makefile for `OBJS`, using the same isolated `USETOOLS=yes` release
configuration, rather than assembling another component archive. The
initial i386 query returned 1,018 entries, with `daemon.o` and
`nsap_addr.o` each listed twice. The shared MINIX `gen` and `net` source
fragments now declare each source once. The sorted set of 1,016 distinct
object targets is unchanged; this is a build manifest correction, not a
change to either function. The non-MINIX source selection is preserved.
The real `RUMPRUN=no` and `RUMPRUN=yes` selections retain one `daemon.o`
and one `nsap_addr.o`, and select `_errno.o` only in the former.

The AMD64 query reaches `minix/lib/libc/sys/Makefile.inc` but cannot
complete because the native `arch/x86_64/sys/Makefile.inc` is absent.
The release-graph test reports the complete AMD64 libc manifest as
**not qualified**, and will query it if that native fragment is added.
No partial object list or synthetic syscall fragment is used. This is
not a build of libc.a or a boot test; the full native release gate is
unchanged.

The full i386 release attempt [CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051)
confirmed the actual native production build and installation of `libsys.a`,
`libmthread.a`, `libc.a`, `libc_pic.a` and `libc.so.12.224`. The newly
strengthened archive recipe and the complete object manifest checks passed.
The release stopped later at the existing DDEKit `makecontext` callback:
Clang correctly rejected a typed callback against the now-complete public
prototype. The source change is limited to the explicit callback cast at
that call, preserving the existing callback, argument count and argument.
The exact old and amended i386 call sequence has identical `.text` and
relocations in a compile-only comparison. Both x86 declaration models
are checked with the actual source expression; no target context is
executed and no AMD64 context functionality is inferred. Full i386
qualification is being repeated as [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161).

### Portable libsys utilities from the actual production Makefile

The stable i386 [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161)
passed all 19 jobs and was merged into the AMD64 development branch.

The production `libsys` Makefile selects 132 distinct i386 object targets
and 96 AMD64 targets with the default release flags in the inspected
source tree. This is a manifest, not an archive build. Actual NBMake
host-model compilation exposed an unnecessary dependency on the
unimplemented AMD64 `machine/ipcconst.h` in the ordinary environment
parser and integer square-root source. `minix/utility_helpers.h` now
provides the same public environment and arithmetic declarations
without including IPC; `sysutil.h` continues to expose those declarations.
No environment provider, panic behavior, parser arithmetic or IPC
implementation is replaced. The `u32_t` alias is `uint32_t`.

Both ELF models now build `env_parse.o`, `sqrt_approx.o`, `optset.o`
and `clock_core.o` through the real production Makefile using actual
staged headers. An ordinary typed client links relocatably with all
four objects and retains the required `env_get_param`, `env_panic`
and `read_tsc_64` service imports. The original and revised i386
objects have identical machine code and relocation records in the
local compile-only comparison. The host-model pure integer square root
passes every square boundary through 65535, including zero and
UINT32_MAX. The native Clang qualification is separate; this is neither
a full libsys archive nor a target execution or boot test.
### Native terminal libraries and shell closure

[Native CI #38](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51955818812)
built the complete production terminfo (9 objects), curses (92),
lex (2) and edit (25) archives for each ELF model using the actual
MINIX Clang and Binutils. The following
[CI #40](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51961703966)
also compiled all 31 production shell objects per architecture and
the complete form (14) and menu (7) archives. It checked the nine
generated shell source/header files, terminal library dependencies,
and private object-directory generation of the curses version header.
The shell dependency link is relocatable, not a runnable shell.

The latest fully qualified i386 master is
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
(19/19), commit `d09b02788905222dfb03b734664ea35222aa2b03`.
It has been merged into the AMD64 development candidate at
`a6ed1d269211c349737e84b3731e6514c340fe42`; the MINIX master remains
the qualified i386 release. #40 itself tested the preceding AMD64 tree.

### Complete production libtimers archive

The ordinary MINIX timer-queue library is a common system-build
dependency selected by the real `minix/lib/Makefile` for both
architectures. The regression invokes its production NBMake target,
compiles all three objects against the installed target headers,
checks the exact archive member inventory, byte identity and ELF
class/machine, and demand-links a typed client. Omitting the library
must retain exactly its three imports; providing it resolves them.
This is compile/link evidence only, not a timer-runtime test.
[Native CI #41](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51965661698)
passed both ELF models with the actual MINIX Clang and Binutils.

At #41 the complete `libminc` build was blocked by the missing native AMD64
architecture fragment and required native assembly inputs.
No substitute implementations are introduced; the full-system AMD64
release and runtime boot remain unqualified.

[Isolated boot CI #149](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51969623173)
passed both jobs on the synchronized candidate `bd62d2f3b16a714d9b8b35fcb8a88db2d8efb292`
(same source tree as #41). The five independent QEMU EFI cases each emitted
all eleven ordered markers. This requalifies the experimental bootstrap,
not the complete production kernel, runtime IPC, VM or system services.
[Isolated CI #150](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51971270434)
also passed both jobs after the target-check and service build changes.

### Common path and pattern component

The production libc gen and regex manifests select 17 existing C objects:
five regular-expression objects, fnmatch, glob and ten directory/getcwd
objects (including initdir, the internal dependency of opendir). The test
uses the inherited POSIX_MISTAKE flag and the production unused-parameter
warning policy; other enabled warnings are fatal. It checks every archive
member and ELF model, links a staged-header client, and requires exactly 16
public imports without the archive and all 16 resolved with it. Ordinary
OS and allocator imports remain unresolved. Both host GCC models passed;
native MINIX Clang qualification is pending. No source algorithm, target
execution, FTS guard or kernel/VM/IPC implementation is changed by this test.

### Production kernel and service build readiness

Use the real production entry point `sh build.sh -m amd64 -a x86_64 target-check`.
It now works even with an unavailable temporary directory, reports missing
production kernel/VM architecture fragments, linker script, machine ELF,
memory and IPC headers, libc syscall fragment and (if absent) libminc architecture
fragment, and still rejects the unqualified target before allocating build
scratch space. The native release gate is unchanged in intent.

The production kernel link dependencies now include libtimers, libexec
and its linker script; VFS includes libmthread in the prerequisites of
its real link target. Link order and runtime code are unchanged. Actual
NBMake dependency-manifest checks passed for the i386 kernel and all 11
i386 services, and 10 AMD64 service manifests. At that checkpoint AMD64
kernel and VM manifests were absent and reported as not qualified.
The staged SDK now installs the actual libexec.h header using its production
Makefile and verifies its release-set entry and pointer-width fields for both
models. The actual libexec archive still requires native machine headers
and IPC; header qualification alone does not qualify the executable loader.

### Shared production libminc x86 architecture fragment

The original i386 architecture selection is now shared with AMD64, without
changing any selected implementation. The actual `libminc` parent Makefile
now evaluates for x86_64: 138 ordered native objects and 269 entries in the
bitcode graph, all unique. The original i386 graph remains byte-identical
(141 native objects, 272 bitcode graph entries). The shared fragment selects
17 existing target-specific and portable C/assembly providers. The actual
NBMake component archives contain all 17 exact ELF32/ELF64 objects and
match their compiled bytes; host GCC passed both models. Native MINIX
Clang qualification is pending. This supplies one of the previously absent
production files, reducing the readiness diagnostic from nine to eight
missing paths. Full libminc still requires the native syscall/context
inputs; no substitute or runtime ABI change is introduced.

### Native machine ELF format header

AMD64 now has the actual MINIX machine/elf.h architecture header selecting
ELFCLASS64, EM_X86_64, little-endian data and the current ELF version. The
production includes target installs it together with archconst.h; their
exact MINIX-specific entries are recorded in the partial AMD64 minix-comp
set list. A client compiled against the installed target headers verifies
these constants against NetBSD's existing elf_machdep definitions and
the unchanged i386 ELF32 contract. The SDK inventory is 692/637 files and
18 links per model. The isolated header check does not change or activate
the loader, page-table or IPC implementations. This supplies a second
of the nine previously reported missing paths.

### Native VM production source path

The original i386 VM architecture Makefile is entirely a common x86
source-directory selection rule. Both x86 targets now use that same
production rule, with MACHINE_ARCH selecting their own directories.
Actual NBMake evaluates the unchanged common 26-source/26-object VM graph
for both targets; default MKPAE and link options are unchanged, and the
architecture include directory is checked explicitly. All 11 service
link dependency manifests now evaluate for AMD64 as well as i386.
This supplies a third missing production input. Six paths still remain
in the current readiness diagnostic, including the actual AMD64 VM
page-table header and kernel architecture build inputs. Neither the VM
nor the kernel has been linked or executed by this check.

[Native CI #43](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51973959658)
passed with the actual MINIX Clang and Binutils, including the two 17-object
libminc architecture archives, installed ELF format headers and both
26-object VM source/11-service build graphs. This is native compile and
manifest qualification, not a linked AMD64 kernel or a running VM service.

### Production kernel diagnostic build prerequisites

The three real kernel-generated headers now depend on their actual source
inputs: sys/sys/errno.h, both callnr.h and com.h, and the recursive C source
inventory (including directory additions/removals) in libc/sys and libsys.
The checked generators publish nonempty output atomically from the object
directory. A failed producer leaves the previous complete header intact.
On the exact current 271-source tree the generated outputs were unchanged
(114 errno, 374 message-type, 39 field identifiers). The production NBMake
regression exercises actual first/repeat builds, changed inputs, nested
source additions/removals, missing input failure and failed publication
using disposable source copies, without executing the kernel.

The existing panic and stacktrace declarations are now in an IPC-independent
diagnostic_helpers.h included by sysutil.h. The actual assert and stacktrace
objects no longer require a target IPC envelope just to compile. Both
host ELF32/ELF64 models compile all four production libsys diagnostic
objects (assert, stacktrace, kputs, kprintf) against installed headers,
with actual panic/printf/get_bp and other provider references retained.
The i386 assert/stacktrace .text and exact relocation records were unchanged
in the local before/after comparison. No runtime code was modified or
executed. The staged SDK now has 693/638 files and 18 links per model.
Native MINIX Clang qualification of this new step is pending; this does not
change the six missing native architecture readiness paths or qualify boot.

### Native descriptor activation experiment (separate EFI payload)

The new opt-in fixture uses the actual native AMD64 GDT/TSS and interrupt
gate constructors and the privileged activation/readback assembly rather
than the original three-entry bootstrap GDT. The machine descriptor
layouts are now in the installed architecture-specific descriptor.h
(AMD64 657 staged files and 18 links; i386 is unchanged). The test keeps
the same single RX ELF64 page, no writable ELF segment, no relocations
or unresolved symbols, and the same supervisor-only private page map.
It uses GCC fat LTO to meet the unchanged one-page limit and builds
without SIMD registers; the ordinary legacy payload remains separate.

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-native-tss
sh releasetools/test_amd64_efi_smoke.sh --qemu-native-tss
```

The first command is compile and host-fixture evidence only, not a boot.
The second requires QEMU/OVMF and boots a disposable one-vCPU guest
without network or physical disks. Its eleven ordered markers require
firmware exit, validated owned memory, CPU features, active private
paging, hardware GDTR/IDTR/CS/SS/TR readback (busy TSS at selector 0x28,
RSP0 and disabled I/O bitmap), then the actual local ring-0 interrupt
return. The marker parser rejects missing, duplicated and reordered
markers. The original eleven-marker matrix remains in the same CI job.
Physical accounting is still verified by the legacy matrix and host
fixtures; the separate TSS runtime payload does not claim that marker.
Neither payload enables user pages, executes ring 3, starts native
MINIX services or qualifies a production AMD64 boot. Local build-only
results are not guest runtime results; hosted guest proof is pending.

Each payload also links the identical actual inputs at 0x1000 and at
0x100001000 (4 GiB higher), verifies the entry-point difference and
absence of remaining relocations/unresolved symbols, and compares
the complete extracted RX .text bytes. An ordinary non-executed
absolute-address negative control has no remaining relocation in either
ELF but must produce differing bytes. This detects a resolved absolute
address that would escape a relocation-only check. Both ordinary local
build-only profiles passed this gate; this is not execution above 4 GiB.

Isolated CI #158 passed the original five-case EFI matrix and the
architecture-contract job. The native-TSS guest reached private paging
but did not emit TSS ACTIVE. No activation/interrupt-return success is
claimed. The diagnostic fixture now records separate preparation,
activation-return, task-register readback and descriptor-register
readback markers, and on failure retains the final virtual CPU
exception/reset trace (QEMU diagnostic output, not host execution).
These four additional required markers do not replace TSS ACTIVE or
the actual interrupt-return marker.

Diagnostic CI #159 exposed a real supervisor write page fault (error
0x0003) at the second CPU page, the IDT, immediately after switching
CR3. The old payload created GDT/IDT before that switch and kept both
CPU pages read-only. The native payload had instead attempted to zero
its IDT afterwards. Initialize actual GDT/TSS and IDT before the private
switch. In the native profile only the first CPU page (GDT/TSS) is
supervisor RW/NX because LTR writes the GDT busy bit; IDT, firmware map
and page tables remain supervisor RO/NX, code remains RX, and only the
existing stack pages are RW/NX. The default legacy profile retains its
original permissions. Both profiles' actual page walker host fixtures
check every page and the native payload verifies the two CPU leaf
permissions after CR3. Compact seven-marker native sequence now combines
owned memory and CPU feature evidence, shows TSS PREPARED before the
private switch and still requires TSS ACTIVE (all register/TSS readback
checks) and TSS INTERRUPT RETURN. QEMU exception trace remains enabled
on failure. This does not disable write protection or relax the one-page
limit; local build-only proof is not guest execution.

CI #160 stopped earlier: Ubuntu's legacy payload exceeded the unchanged
one-page linker limit. Keep the legacy compiler path entirely separate
from the new profile's permission/leaf helpers (the host-only walker
fixture still compiles both). With the local GCC comparison, the complete
legacy RX bytes are identical to the already qualified #159 legacy payload
(3912 bytes, SHA-256 88998b2d9477b064ccc3991c6a3f3bf7740c7f4d5133b195f2fdbf780d26e3b9).
The native payload remains 4024 bytes locally; both build-only profiles
passed 21 checks each. Actual guest qualification still required.

CI #161 restored all five legacy guest passes, but the native RX payload
still exceeded one page with the runner's compiler. The native payload
now folds its validated memory/CPU/descriptor preparation into one marker;
the exact table walker verifies all CPU-page permissions **before** the
CR3 switch, the payload reads CR3 back and checks code/stack leaves, then
the actual TSS/IDT activation verifies busy bit, tables and interrupt
return. This avoids repeating the already checked CPU leaves after CR3.
Six native markers remain required, including OWNED MEMORY CPU TSS
PREPARED, PRIVATE PAGE TABLES ACTIVE, TSS ACTIVE and TSS INTERRUPT RETURN.
Actual local native ELF is now 3928 bytes and legacy remains byte-identical.
Both complete build-only profiles passed 21 checks; runtime still pending.

### Isolated native CPL3 profile

The separate `--build-native-user` / `--qemu-native-user` profile
allocates two supervisor RX pages for its independent kernel fixture and
three additional owned pages after the page-table allocation: immutable
user RX code, a user RW/NX stack, and a dedicated supervisor RW/NX
interrupt stack. The original one-page legacy and native-TSS payloads
remain unchanged. The new profile verifies exact owned ranges, bounded
four-level page budget and every leaf; only the two user leaves have
U/S permission, with the necessary parent entries. The host fixture
also removes an ancestor U/S bit as a negative control and checks code
ranges spanning 2 MiB, 1 GiB and 512 GiB boundaries.

It installs two DPL3 software interrupt gates, copies only a bounded
position-independent immutable test body, and enters CPL3 with IRETQ.
The test writes/reads its own stack, validates the saved CPL3 selectors,
RIP, RSP and flags on the dedicated TSS RSP0 stack, returns to CPL3
through IRETQ, then returns to the original CPL0 test call frame through
the second checked vector. Only the exact ordered final marker
`CPL3 TSS STACK AND IRETQ RETURN` counts as real guest success.
The local build and host checks do not prove this runtime transition;
the QEMU workflow must succeed. This is neither a general syscall
entry nor a complete native MINIX kernel/VM/IPC or userland boot.

The exact #480 candidate (`c8fec765f410fee5c08290b298f946313f3a296e`)
passed [isolated CI #163](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52035481274),
2/2 jobs. The actual QEMU log contains five legacy boots, the native
TSS interrupt return, and the complete ordered CPL3/TSS/RSP0/IRETQ
marker sequence. This qualifies the isolated transition, not the native
production kernel or a real system process.

### Native physical boot memory handoff

The AMD64 kernel-side boot memory planner converts the validated conventional
firmware inventory and explicitly supplied occupied ranges into the same
native `kinfo_t` records consumed by VM. It reserves page zero and all pages
intersecting occupied intervals and modules. It excludes write/read protected,
read-only and runtime memory, rejects malformed or over-capacity input without
altering the destination, and accounts for memory at or above 4 GiB separately.
The 4 GiB restriction is the existing physical allocator bitmap limit, not a
limit of AMD64. Modules must still fit below it. The caller must describe every
occupied range and provide validated firmware ownership; no boot-services RAM
is automatically reclaimed. The `mem_high_phys` value is the exclusive end
of the highest admitted low-memory interval.

The `--qemu-native-user` profile now requires the ordered
`NATIVE BOOT MEMORY PLAN` serial marker, produced by the actual planner
using the firmware inventory and owned diagnostic code/data. The standalone
kernel-side publisher and VM consumer are additionally compiled and tested
against the installed SDK. This is a metadata handoff and an isolated boot
diagnostic, not an active physical allocator or native VM/service launch.

### Native ELF64 load preflight

The real libexec loader now validates native load/stack intervals before any
destructive callback. It checks canonical lower-half addresses for four-level
paging, file bounds, executable entry within file-backed bytes, the bounded
256-header table, overflow, alignment, stack collisions, overlapping mapped
pages and W+X segments. Images sharing a page between segments are presently
rejected because the existing callbacks map and clear them independently.
The file-backed mmap callback receives `PROT_EXEC` for executable segments.
Pure BSS does not call mmap or copy with zero file bytes; failed clear and
remainder allocation return errors and attempt cleanup where available.
This does not yet activate native VM mappings or enforce W^X in the real
address space; the anonymous allocation/permission transition and native
VMCTL binding/TLB path remain necessary. The ELF32 code path is unchanged
apart from updated assertion source line numbers.

### Native local CR3 root lifecycle

The kernel-side native CR3 selection object validates a trusted allocator
arena, CPUID physical-width bounds, the expected previous physical root,
and existing four-level long-mode state (PAE, NXE, supervisor write
protection; interrupts disabled, without PCID, LA57 or global translations).
A successful local CR3 reload selects the requested root and flushes local
translations. Ownership and preservation of all live supervisor mappings
remain the responsibility of the synchronized kernel caller. This is not
an SMP TLB protocol or a VMCTL process binding.

The isolated native-user payload copies a second PML4 root into a reserved
table page before activating its private tables. It then uses the actual
kernel selection object to switch to the alternate root and back, checking
the hardware CR3 readback both times before continuing to the CPL3/TSS
test. Both roots deliberately share immutable lower-level mappings in the
diagnostic; this is not yet a distinct process address space. The serial
gate requires `NATIVE CR3 ROOT SWITCH RETURN`.
The host test checks the pure request validator, never executes privileged
instructions on the host. Native target object compilation and QEMU
execution are separate qualification steps.

The native VM range adapter additionally checks the initial service's four
required mapping roles (supervisor RX/RW-NX and user RX/RW-NX), optional
read-only spans, exact physical frames, bounded sizes and nonoverlapping
virtual and physical ranges. An expected writable page must actually be
writable here; unlike normal WMF_VERIFY, temporary COW is not accepted.
Only complete validated owned paths seal the inactive tree and publish the
physical root; a failed check leaves state and output unchanged. Callers
must supply all required live mappings and control other aliases. VMCTL
binding to a process and the active allocator/TLB lifecycle remain pending.

### Native eager boot-service image construction

The production `libexec_native_prepare_image` uses the real ELF64 preflight
and emits a bounded, fully validated segment and stack plan. The native
loader rejects an unaligned ELF header and a relocation offset that breaks
a segment's declared alignment. The plan includes the actual file interval,
not an aligned-down offset. The ELF32 optimized loader text, excluding source
line assertions, remains byte-identical.

The AMD64 VM source graph selects `pt64_vm_boot_image.c`. Its eager loader
consumes the libexec plan, preflights page count and every destination leaf
in the existing inactive root, and constructs owned user pages without
replacing supervisor mappings. It zeroes each new page including leading
and trailing padding and BSS, reads only the file-backed intersection,
ends the temporary supervisor RW/NX alias, then installs exact final
user RX, read-only NX or RW/NX permissions. The zeroed initial stack is
RW/NX. The caller supplies distinct trusted table and payload allocators,
immutable boot-module bytes, bounded scratch storage (up to 16384 pages),
and removal of the writable mapping before execution. Errors in image data,
allocation or table insertion detach previously installed leaves and return
owned frames; the caller must discard an inactive tree if allocator invariants
break during rollback. No partially loaded metadata is published.

The actual host fixture runs the production ELF parser, eager VM loader and
four-level table core with high addresses, independent text/RO/BSS and stack,
existing supervisor mappings, alias lifetime and exact page bytes. It checks
conflicts, capacity, malformed ELF, data-read failure, payload and table
allocation failure, complete rollback and sealed-tree refusal. Both IPC
profiles exercise the same implementation. Full native allocator integration,
VMCTL binding and service activation remain necessary;
this isolated inactive loader is not a native boot or complete VM service.

### Initial native service stack

The native VM also selects the ordinary static startup frame through
`pt64_vm_load_boot_service`: libc's shared stack filler takes an explicit
new-process stack top instead of deriving it from the caller's address
space. The checked entry point bounds the frame against scratch capacity
and the actual mapped stack range, aligns it to 16 bytes, retains native
pointer-width argc, argv/envp and ps_strings, and zeroes the unused
auxiliary/name slots for static startup. It reports positive libc errno;
VM translates this to its negative system-service errno convention.
No changes to the historical i386 stack layout or optimized code.

The loader copies precisely the frame/page intersections before removing
each temporary writable alias and installing user RW/NX stack pages. PC,
SP and ps_strings addresses are published together with the image metadata
only after successful loading. The previous zero-stack entry remains
available for isolated image construction. The host fixture exercises a
frame crossing two pages at a virtual address above 4 GiB, independently
decodes argv/envp and ps_strings from mapped bytes, checks exact zero
padding and no use of the caller's stack top, and verifies scratch bounds
and late allocation rollback. A full native VM/kernel process binding,
actual service entry, and complete AMD64 release still require qualification.

### Early startup script syntax

The qualification root contains the original `etc/rc`, `rc.subr`, `rc.conf`,
`rc.minix`, `defaults/rc.conf` and `rc.d/minixrc`. The first had an empty
conditional body where early clock output was commented out; keep the
intended silence with a shell no-op. The ramdisk builder now checks the six
exact staged scripts with `sh -n` before building the image. This is a
syntax-only check, not execution of startup commands, proof of a successful
`/etc/rc` read, or login qualification. The minimal 512 KiB image has no
startup scripts and remains unchanged.
