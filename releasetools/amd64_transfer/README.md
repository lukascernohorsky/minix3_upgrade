# Native AMD64 firmware transfer

Run `sh releasetools/amd64_transfer/test.sh "$sdk"` on Ubuntu 24.04 with the
staged MINIX headers under `$sdk/ELF32` and `$sdk/ELF64`, GCC, binutils, QEMU and OVMF.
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

## What the six boots prove

1. At 512 and 6144 MiB a small probe checks the new stack, CR3, initialized
   data, BSS and VM file alias. All service files are separate probe copies.
2. At both memory sizes the kernel ELF starts at amd64_native_kernel_entry.
   The real pre-entry, kmain, cstart, proc_init and arch_boot_proc reserve
   memory, load an ELF64 fixture in the VM slot and build its initial stack.
   The kernel installs its BSP descriptors, reads back GDTR, IDTR and
   TR, and validates every inhibited slot in arch_post_init. The test-only
   MINIX_AMD64_VM_BOOT_TEST hook observes the normal bsp_finish_booting
   initialization, after the common start_boot_processes, timer and FPU
   setup; it no longer replaces those steps. Initially
   only the admitted VM loses both memory inhibits. The original boot root
   must be active during mapping checks. The test requires pick_proc to
   select VM, validates the user frame, and checks that every other
   service remains inhibited.
3. The VM fixture loads a second ELF in the RS slot. The ten remaining
   slots use the same test entry, with 1 MiB extra BSS for init. The test
   calls the same vm_start_boot_services loop as init_vm. All twelve roots must differ.
   Only VM and RS have privileges and a quantum. VM blocks in RECEIVE,
   RS issues SENDREC and blocks, VM checks the source, type and status,
   and replies with SENDNB. A test trap stops VM so the scheduler can
   select RS to verify the reply. Both user programs check argc, argv,
   ps_strings, data and BSS. Each returns through a DPL3 interrupt gate
   onto the TSS stack. The final marker is
   `NATIVE: RS FIXTURE CPL3 AND KERNEL RETURN OK`.
4. A zero ELF entry passes the firmware file checks but must fail in the
   kernel before VM publication. A missing VM file must fail in firmware
   before ExitBootServices.

The test provides serial diagnostics, a minimal C runtime and a final
trap gate at vector 0xf4. The regular kernel object has no such user gate.
The kernel owns the initial user return, DPL3 IPC and kernel-call gates,
RSP0 and separate IST stacks for double fault, NMI and machine check.
The BSP programs the 8259 PIC and periodic PIT. IRQ0 uses a kernel-only
gate and the common irq_handle and timer_int_handler path. The VM fixture
requires two advancing SYS_TIMES ticks and CPU accounting before IPC.
Other vectors use a fatal early handler. Only VM and RS fixtures run in userspace. The production VM server, normal
scheduler loop, full system call table, other services, root filesystem and login remain
outside this test. The full native link guard stays enabled. The separate
--qemu-core target exercises the low-address monitor.

## Address-space ownership

Only use amd64_kernel_boot_switch_vm during serialized single-CPU startup
with interrupts masked in the kernel, unchanged pinned tables and supervisor mappings.
Both pools have independent bounds. The kernel checks the active root on
each transition. The service root deliberately lacks its own writable page
table alias. Return to the boot root before using vm_lookup or p_cr3_v.
Run sh releasetools/test_x86_native_cr3.sh "$sdk" and
sh releasetools/test_x86_initial_vm_boot.sh "$sdk" for host-side checks.

## VM and kernel integration

The high-half kernel test uses the real kernel_call, kernel call permission
mask and handlers for SYS_GETINFO, SYS_PHYSCOPY, SYS_TIMES and SYS_VMCTL. The early
UP path uses interrupt 0xf0 with the message in RDI. Interrupt 0xf1
carries the IPC operation in RAX, arguments in RDI and RSI, and a secondary
result in RBX. Early IPC supports MINIX_KERNINFO, SENDNB and a bounded
RECEIVE/SENDREC exchange between the two privileged boot endpoints.
A blocking call saves the complete user frame before reusing the TSS
stack. IRET enables interrupts in userspace. No timer preemption, idle
loop, signal delivery or general blocking scheduler is exercised.

The VM-slot image links libc's IPC vector initialization, libsys and the
server's vm_init_boot_tables. It initializes the slot table, ACLs, region
state, physical allocator and kernel-owned first root. The test checks
read-only code, writable data, a guard hole, invalid copy destinations,
nonblocking IPC to the inhibited RS (ENOTSUP), and a bad endpoint (EINVAL).
After admitting the RS root but before the request/reply exchange, it
checks that the common IPC path returns ENOTREADY. It maps two RW/NX
pages, rejects duplicate and page-table frames, unmaps them and verifies
allocator accounting. Kernel table edits run on the original boot root
with the service inactive. The VM owns allocation policy within the boot
free map. This model assumes one CPU, no PCID, no global TLB entries and
no simultaneous table edits. It does not expose a writable kernel root.

The VM also creates a private inactive root, maps across a 2 MiB boundary,
checks rollback and permissions, and loads a separate ELF from the RS file
slot. The kernel permits bounded reads from an inhibited service module
through a supervisor-only read-only alias. VM removes each temporary writable
alias before installing the corresponding ELF leaf. The test detaches
the image and returns its frames, then stages it again for admission.

VMCTL_AMD64_BIND_BOOT accepts a bounded snapshot of up to 1024 user pages.
The kernel checks free-map membership, unique frames, permissions and
entry and stack mappings, builds independent tables in its reserved pool,
and admits the root while both memory inhibits remain set. Each service
uses 32 kernel table pages. A separate admission workspace accommodates one span
per user page in addition to the 64 firmware spans. The kernel refuses to release
an unbound service, an entry on the stack, a second release or a new VM
alias for a pinned frame. Source modules stay reserved while bootstrap
aliases exist. This path does not implement dynamic remapping or teardown.
Larger service ELFs require a larger or streamed manifest.

The additional relocatable link checks all 25 common VM objects and six
native units for duplicate symbols and unresolved initial table operations.
It permits imports from libraries and outstanding VM operations. It is
not an executable server link. The normal VM main loop, live address
space replacement, timer-driven scheduling, filesystem and login remain
outside the qualification image.

## Production VM dependency link gate

`releasetools/test_amd64_vm_production_support_link.sh NBMAKE STAGED_HEADERS`
queries the actual NBMake VM, libsys and libexec source graphs. It compiles
31 ELF64 VM objects, the 114 selected libsys production units (PCI, live
update and debug enabled, coverage disabled) and both libexec objects,
then performs an ELF64 relocatable link in the real service library order
`-lsys -lexec -lsys`, stopping explicitly before libminc. All direct
imports supplied by these archives must be resolved. Both 56 and 120-byte
IPC payloads are staged independently. The host-model result is 35 direct
imports resolved and 35 remaining strong imports, including the five
native page-table operations and libminc/runtime symbols. This is not a
production VM executable or proof that those unresolved operations work.

The native machine fragment supplies `_ipc.S` (including
`ipc_minix_kerninfo`) and `_do_kernel_call_intr.S` already. The former
libminc legacy list duplicated these objects and pointed at nonexistent
AMD64 paths. Native initial-break storage is an eight-byte `_brksize`
relocation to `_end`, not the legacy four-byte object. The real libminc
ordered manifest now has 137 native and 264 bitcode graph members for
AMD64 with no duplicates; i386 remains byte-identical (141/272). Native
ucontext remains an explicit prerequisite. Do not remove the production
kernel link guard or substitute test-only service executables.

### Production VM archive closure (host-model ELF64)

The production VM sources and the real selected support archives can be
checked with:

    sh releasetools/test_amd64_vm_production_support_link.sh NBMAKE SDK --minc-partial-host

For the alternate profile, stage headers with `X86_IPC_PAYLOAD=120` and
set the same environment variable for the test. The default is 56.
The exact ordered libminc graph contains 139 objects. The qualification
builds 136 using NBMake (not replacements); native context support
(`_ucontext.o`, `ucontext.o`) and `localtime.o` are explicitly excluded.
The ordered relocatable VM link resolves 28 of the 33 remaining strong
imports. The remaining imports are `_end` and `_etext` (final link
symbols), plus `pt_bind`, `pt_map_in_range`,
and `pt_ptmap`. The latter operations require
native dynamic address-space support beyond the boot-only interface.
This check is not a full native libminc archive, VM executable, or runtime
qualification. A host conversion check exercises the actual selected
strtol/strtoul implementations. The real NetBSD checked strcat wrapper
and MINIX termination provider are selected for AMD64 without changing
the original protection; the existing i386 standalone flags remain
unchanged.

Two production VM operations now also have providers. The native
`pt_clearmapcache` path requests the existing checked current-root UP
flush from the kernel; foreign roots and SMP remain rejected.
`pt_ptalloc_in_range` reserves/validates owned inactive table paths without
installing payload mappings, rolls back failed allocation, and releases
a validated empty hierarchy during `pt_free`. It does not enable active
live update or grant new mappings. Both operations are compiled into the
production link inventory. The other three operations still require a
coordinated native active-root lifetime and cross-root transfer interface.
The kernel authorization/ownership guards and full production-link guard
remain in force.

### Private root manifest for future dynamic admission

The inactive VM backend now inventories the actual complete user-only
hierarchy using its existing owned-table allocator. It emits a canonical
virtual-address-ordered list of ordinary payload mappings, verifies the
complete table count and caller capacity, and excludes supervisor mappings.
Empty reserved tables are counted as tables, not payload. The current
production boot-bind request uses this manifest and still checks the
declared image page list before asking the kernel to admit a separate
kernel-owned root. No active table editing, new VMCTL, frame ownership
transfer, or scheduler release is introduced. This is a prerequisite for
dynamic `pt_bind`; the previous three unresolved operations and final
link guard remain.

### Inactive sparse mapping transaction

The AMD64 mapping core can now insert a sorted sparse manifest into a
separate, inactive, reserved table arena as one transaction. This preserves
holes and exact logical permissions, verifies all entries before allocation,
and restores existing table words and owned table counts on failure. The
caller must authorize and retain each payload frame independently; this
operation neither grants nor transfers frame ownership. The native VM
adapter does not yet invoke it for live update. The boot service kernel now
uses it after its existing checked supervisor construction; a failed
unpublished admission returns only its private table reservation, never
its payload frames. The host
fixture exercises the actual core through ordinary isolated memory; no
active page-table changes or production VM link are implied. This is a
prerequisite for `pt_map_in_range`, not a substitute for kernel-managed
root lifetime and cross-process transfer. `pt_bind`, `pt_map_in_range`,
`pt_ptmap`, `_end` and `_etext` remain outstanding in the production link.

### Private range transfer provider

The production AMD64 `pt_map_in_range` now has an implementation for two
separate, inactive, VM-owned roots. It derives a canonical manifest from
the entire source hierarchy, filters the requested aligned user range,
and atomically inserts or replaces the listed destination mappings, leaving
unlisted leaves and source mappings unchanged. The caller retains payload
references; table reservations of any private root are excluded. The
operation uses the native exclusive user-address limit (legacy inclusive
end for addresses below that limit). Active/sealed/kernel-owned roots
are still explicitly rejected; live update cannot yet use this provider.
The host core regression verifies replacement and rollback, including a
pre-existing mapping and an unlisted mapping. The real production support
link inventory therefore removes `pt_map_in_range`, but `pt_bind`,
`pt_ptmap`, `_end` and `_etext` remain. This is not a full VM link and does
not enable live update or dynamic root activation.

The host qualification now also attempts the actual strict static ELF64
final link with the in-tree AMD64 CSU start/common, init/fini and constructor
objects and the normal ordered VM support archives. On both IPC profiles
56 and 120 the linker reports exactly `pt_bind` and `pt_ptmap`; the final
linker symbols and startup imports do not appear in its error list. The
gate requires this precise unresolved inventory and will not produce or
execute a partial executable, ignore undefined symbols, or declare the
native release qualified.

### Production initial binding provider

The existing boot bind now passes its checked canonical request through
`pt_bind`, which performs the real kernel admission and records the
separate kernel-owned root identity and exact endpoint after success.
An unchanged initial or admitted boot-service binding is revalidated by
querying the actual kernel root; a private root without a prepared boot
request, a changed endpoint, or an unsupported lifecycle is not reported
as bound. The QEMU service fixture exercises initial and repeated admitted
bindings as well as a private unprepared root. Dynamic fork/exec, root
replacement, active live update and table-ownership migration still need
implementation. The actual strict host ELF64 final link is expected to
have only `pt_ptmap` unresolved, but the general dynamic `pt_bind`
semantics and a full native VM executable are still pending.

### Kernel-owned logical snapshot for native VM handoff

The kernel can now derive an ordered user-leaf manifest from its own
trusted inactive root, including when that root also has supervisor
mappings. The common bounded tree walker validates the complete table
hierarchy and effective permissions before emitting ordinary user leaves;
no raw table alias, supervisor mapping, or new external VMCTL is exposed.
Boot-service construction compares this independent kernel snapshot with
the VM's declared canonical user list before admission. The actual first
VM host fixture checks every emitted leaf against the built tree and
verifies bounded-capacity failure. This is a prerequisite for replacing
legacy `pt_ptmap`, not implementation of active VM live-update handoff;
that still requires a generation-bound ownership/transfer protocol.

### Actual linked VM boot-bring-up profile (not native release)

The complete default VM link continues to require `pt_ptmap`, and its
strict diagnostic continues to expose that missing operation. Separately,
`MINIX_AMD64_BOOTSTRAP_VM` explicitly refuses the optional creation of a
second VM instance before any pinning or state change. It is defined only
for a second compilation of the real `rs.c` in the boot qualification
script. The other 30 real VM objects, the actual ordered support archives
and in-tree CSU startup objects are unchanged. No unresolved-symbol
suppression or replacement implementation is used. This yields a static
host-linked ELF64 VM executable with no strong undefined references.
The real native libexec preflight accepts both profiles: locally 668/689
pages including the stack, plus 352 kernel-owned boot-service table pages.
The 1024-page former EFI reservation was insufficient for the larger
profile; the bounded explicit AMD64 boot pool is now 2048 payload pages.
The target toolchain, normal dynamic fork/exec, active VM live update,
production RS/PM/VFS, and login remain unqualified.

The dedicated `tests/amd64-efi-transfer-real-vm-*` CI branch first builds
the boot-only ELF, then independently runs the existing fixture boots and
an additional trial with the actual linked VM in place of the VM fixture.
The trial observes the real validated CPL3 gate and requires the actual
kernel to observe all initial service roots admitted with distinct roots
and both inhibits removed. It does not claim that the fixture peers are
production services, and failure to reach the checkpoint fails the run.

### Production RS image and actual RS execution trial

The production Reincarnation Server's eight NBMake-selected sources now
compile using the real staged headers for both native IPC profiles.
The unused `sys/ptrace.h` umbrella include was removed from RS (no RS
source uses ptrace), and the actual `minix_stack_ptr_t` API type replaced
the fixed 32-bit stack-pointer output. The legacy i386 type remains `int`;
all eight RS sources also compiled against the staged ELF32 SDK.

The real ordered RS support libraries and actual CSU link a static
host-model ELF64 RS image with no strong imports, without the VM-specific
boot-only live-update flag. The actual native ELF loader preflight accepted
125 and 133 payload pages respectively in the local 56/120 builds. No
service executable was run on the host. A new distinct real-RS QEMU trial
loads actual VM and actual RS images, verifies the initial RS entry in the
kernel after actual VM service admission, and continues execution until the
actual RS issues a validated CPL3 kernel gate. The other services are still
fixtures; neither successful image construction nor this checkpoint is a
full boot, RS main-loop qualification, PM/VFS initialization or login.

The first hosted real-RS trial caught a GCC 13 fortified build failure
in the existing detached-service label formatting. The native-width
counter can be longer than the 16-byte label. The corrected shared helper
formats the numeric prefix separately, rejects exhaustion instead of
publishing a shortened numeric identifier, and copies a bounded label
suffix. An actual staged-header host regression checks ordinary and
maximum-width prefix cases; no warning suppression is used.

The next hosted compiler pass exposed another old format-size assumption
in the RS verbose service description. Its diagnostic pool now allows the
actual command, script, label and process-name field capacities plus the
numeric and fixed text, and each fixed-array string is independently
bounded in the format. This retains full valid descriptions instead of
suppressing GCC's truncation check or allowing a missing terminator to
extend past a field.

GCC 13 subsequently emitted the fortified string-copy wrapper in the
production RS objects. AMD64 libminc now selects the existing NetBSD
checked-copy implementation alongside checked concatenation and its
termination dependency. The ordered native/bitcode object manifests
and the forced checked-wrapper link check cover both providers even on
compilers that optimize the call away.

Firmware CI #38 reached actual VM and actual RS image admission but
timed out before the actual RS issued its first gate. The production VM
main loop uses SEF RECEIVE(ANY); the restricted boot dispatcher formerly
accepted only the specific peer selector. The boot lane accepts ANY only
for RECEIVE, through the common IPC validation, and recognizes a peer
waiting with ANY when issuing SENDREC. Root, privilege, ready-state and
complete message-buffer checks remain in place. The normal QEMU fixture
also uses RECEIVE(ANY) and requires the actual RS source and status.
The next firmware trial must demonstrate whether this resolves the stall.
Firmware CI #39 completed successfully with the genuine VM and RS
images, including the VM admission checkpoint followed by the first real
RS CPL3 gate. The test stops at gate entry, before executing the RS
request or initializing the complete service set.

### Production PM executable

Process Manager uses the architecture-independent boot parameter buffer
size, a native header for the generic MINIX ptrace ABI (no advertised
machine-specific register requests), and the amd64 machine/x86_64
architecture names. Alarm conversion now rounds up with 64-bit arithmetic
and saturates at the actual timer queue's wrap-safe `TMRDIFF_MAX`, not
LP64 `LONG_MAX`; legacy i386 width and timer semantics remain intact.
All 15 production PM units compile for both data models. The host-model
link uses the real ordered system library and three-object libtimers
archive plus actual CSU/libminc; the ELF is accepted by the native
image preflight without execution. Full PM runtime, dynamic fork and
signal/context/trace handling remain separate native qualification steps.

### Production VFS dependency link

All 32 VFS and 11 libmthread objects now compile for both AMD64 IPC
profiles. AMD64 uses the same downward-growing stack and low guard page
layout as i386 for allocation and release; the i386 branch is unchanged.
The actual ordered VFS library prefix links relocatably with only the
final linker markers and three native context imports: getcontext,
makecontext, swapcontext. This is not a full executable, and no
substitute for the context primitives is used. Native thread switching
and VFS startup are still required.

Hosted firmware CI #40 linked and preflight-validated the real PM and
its timer check, but stopped before boot on the strict VFS dependency
inventory. Compiling all actual VFS/thread units locally with explicit
FORTIFY_SOURCE=2 produced the checked memmove import from VFS exec.c.
Select the existing NetBSD checked memmove implementation in AMD64
libminc, with its real checked-termination dependency. The forced
wrapper closure check includes it even on compilers that optimize it
away. The VFS gate now explicitly checks the fortified objects and
prints the actual inventory and comparison on disagreement. Both
local IPC profiles again link the full VFS support prefix with exactly
the three remaining native context imports and final linker markers.
Hosted confirmation is still required.

Firmware CI #41 completed successfully after the checked memmove
provider was included, confirming the actual fortified VFS dependency
prefix and real VM/RS gate again. The new AMD64 libmthread cooperative
context backend removes the three public context imports from VFS
without claiming a general MINIX signal-context ABI. It keeps the common
thread scheduler and allocator, provides private architecture-specific
stack preparation and SysV callee-saved GPR, stack/return and FP control
switching; signal/TLS state is untouched, FP data registers are
caller-saved. The legacy i386/ARM path is unchanged. The actual
native units pass normal host cooperative stack roundtrips, preserved
local/register state, FP rounding control and invalid stack rejection.
Actual ELF32 legacy allocator and scheduler compilation also passed.

The real NBMake-selected 32 VFS and 13 libmthread units and ordered
support libraries now link fully with actual CSU, no strong imports.
The native ELF image preflight passed at 389/406 pages for both IPC
profiles. This is a real host-linked static ELF64 VFS image, not
yet actual VFS execution in MINIX.

The next QEMU trial uses the actual VM, RS, PM and VFS images and
requires all four distinct admitted roots, with the expected initial
RS/PM/VFS entry points. The serialized boot lane now permits only the
real RS self-identity kernel request (SYS_GETINFO/GET_WHOAMI) in
addition to existing VM calls; common kernel authorization and complete
buffer checks remain. Test checkpoint verifies the actual returned
identity and flags in the process's own message, then observes the
next real RS trap after return to user mode. This is not a full RS
initialization or general service scheduler. PM/VFS execution,
full native signal/FPU integration and login remain to be qualified.

Firmware CI #42 completed successfully with the four actual linked
images, the RS WHOAMI response and the subsequent real RS trap. The
next serialized boot stage advances actual RS fresh-start metadata:
own IPC-filter reset through the normal statectl handler, own grant
table registration through setgrant after validating the complete
mapped table, and the normal kernel GET_HZ, GET_MONPARAMS and
GET_IMAGE queries. No other RS kernel calls, generic cross-process
memory copying, or grant consumption is enabled. The pre-existing
kernel-call privilege mask and common call handlers remain authoritative;
kernel-to-RS copies are confined to its own validated user mappings.
The legacy GET_IMAGE length-zero convention still requires the complete
known table destination to be writable. The QEMU test requires the
actual identity, private filter/grant state, copied clock frequency,
and byte-identical actual boot table, and then a subsequent real user
trap. Both complete firmware-test kernels linked locally with the
actual state and grant handlers under both IPC models; hosted
execution is still pending. This is not yet the full RS startup.

Firmware CI #43 completed successfully, including actual fresh RS
identity, IPC-filter reset, own grant-table registration, actual clock
frequency and boot image contents, and return to user mode. This is
before full service privilege/scheduling initialization.

The next image cohort adds actual Data Store, Scheduler and MIB (2,
3 and 8 NBMake-selected production units), using the actual ordered
system and minc libraries. MIB formats a signed wait-channel endpoint
in a sufficiently large temporary buffer before the intentionally
short output is truncated; the actual fortified helper passed bounded
size/endpoint cases, and the historical ELF32 proc.c also compiles.

Both native IPC profiles strictly linked all three static ELF64
images with real CSU and no strong imports. Actual native preflight
pages: DS 67/75, SCHED 43/51, MIB 89/101. For the seven real images
and five remaining fixture peers, actual native loader plans include
four 19-page peers and one 275-page init fixture, plus 352 service
table pages. The measured aggregate is 2290/2376 pages. The former
2048-page boot reservation is insufficient; increase the bounded
AMD64 EFI pool to 3072 pages (12 MiB) and explicitly assert the
measured whole test image plan fits. No i386 reservation changes.

The next QEMU trial loads seven real service ELF images and verifies
each actual initial entry point and independent admitted roots before
requiring the same real RS metadata milestone. Memory, TTY, PFS,
MFS and init are still fixture images; PM/VFS/DS/SCHED/MIB execution
and complete service startup are not yet qualified.

Firmware CI #44 passed with all seven real service image entry points,
the measured 2289-page hosted plan inside the 3072-page pool, and the
real RS boot metadata return.

The next cohort builds actual PFS and MFS (1 and 17 production units)
plus the real fsdriver, minixfs and bdev archives (6, 2 and 5 units).
These are ordinary filesystem/protocol clients, not hardware drivers:
use the common service header rather than importing a fictitious
AMD64 interrupt header. MFS diagnostics use arguments matching the
existing long-long format; unlink's read-only name is a pointer, not
a fixed-size writable array. The superblock's signed 32-bit file-size
limit is capped at INT32_MAX on both architectures, not LP64 LONG_MAX.
The existing _SYSTEM definition is guarded. All sixteen modified
filesystem/library sources also compiled against the actual ELF32 SDK.

The only remaining MFS strong import after the real library prefix was
micro_delay. The native AMD64 libsys now implements a conservative
kernel tick-alarm delay instead of assuming TSC calibration. It
queries actual kernel HZ, rounds up and includes a tick for the unknown
initial tick fraction, rejects unrepresentable wrap-safe timer lengths
and propagates errors from the real kernel procedures. This is a coarse
fallback; native calibrated microsecond timing and timer runtime remain
to be qualified. Ordinary host tests execute the actual provider with
controlled kernel/timer dependency fixtures, checking rounding, zero,
overflow and error propagation. Production library graphs compile all
118/118 native and unchanged 135/135 legacy units for both IPC models.

Actual static ELF64 PFS and MFS links succeeded with no strong imports;
native loader preflight pages 56/64 and 81/89 respectively. Actual
aggregate nine real images plus three remaining fixture plans need
2389/2491 pages, including service tables, within the 3072-page bound.
The QEMU trial loads the actual PFS/MFS images and verifies both initial
entry points, all admitted roots and the established real RS metadata
return. This is not actual filesystem I/O, complete service startup,
or login. Memory disk, TTY and init are still fixtures.

Firmware CI #45 passed with the real PFS/MFS images, all nine actual
service entry points, the measured hosted 2388-page aggregate and
the real RS metadata milestone. Memory, TTY and init remain fixtures.

The next fresh-start RS stage uses the existing real privilege-control
handler to assign the static privilege structures of already admitted
and still inhibited boot slots. The serialized dispatcher only accepts
this operation from the root RS, only SYS_PRIV_SET_SYS for a real boot
peer (not RS/VM), with validated own privilege argument, matching
static ID and no new root/dynamic privilege. The temporary, exact
caller-owned input copy is authorized only during that dispatch;
kernel call-mask checks and the common do_privctl handler remain
authoritative. VM cannot invoke the newly mapped privilege operation
in this serialized lane. RS may read the actual assigned privilege
structure for a boot endpoint, and read its own/clock accounting
through SYS_TIMES; no other privilege changes or generic memory
copy are enabled. All ten bootstrap peers must be assigned and
read back with matching actual privilege identity, and remain
inhibited until the next real scheduling phase. The next gate
observes a subsequent real RS trap after the full table is returned.

Both actual full firmware-test kernels link locally with the real
privctl and timer-clear provider, IPC56 and IPC120. Hosted execution
of this new stage remains required. This is not permission or
schedule release of the services, nor a complete native boot.

Firmware CI #46 reached all nine admitted actual images and the real RS
metadata return, then stopped at the next rejected early RS kernel call.
The new QEMU-only diagnostic reports its operation number, status and
relevant request selector/endpoint. It does not expose addresses or
privilege contents, and does not change the authorization decision.

## MEMORY as a tenth actual image

The real storage MEMORY service and its NBMake-selected seven
blockdriver and one chardriver translation units compile and link
with actual ordered support archives and CSU in both 56- and 120-byte
payload profiles. Shared driver protocol code uses the common service
header. The memory transfer callback and in-image addresses use the
actual target widths; reclamation of the embedded ramdisk leaves
partially occupied pages alone. Six changed existing sources compiled
against the actual i386 ELF32 headers too. Driver registration rejects
a label that cannot fit in full rather than publishing a truncated DS
key; ordinary host tests verify exact-fit and unavailable cases.

The native block trace uses coarse elapsed kernel ticks until calibrated
TSC timing is qualified. Starting the optional trace reads actual
GET_HZ and SYS_TIMES and propagates errors before enabling tracing.
Subsequent unavailable or unrepresentable timestamps retain the existing
NO_TIME sentinel. It does not claim microsecond clock resolution.
The legacy i386 TSC path is retained. The pure elapsed-time conversion
passes zero, rounding, rollover and unavailable-result checks.

For this explicitly limited image, the real checked-out host mkfs.mfs
and host compatibility library create a deterministic 512 KiB MFS
filesystem containing the actual matching MFS executable and a marker.
A separate read-only checker verifies the directory and exact direct
and indirect file data, including rejection of a different expected
marker. This is not the full production ramdisk (no shell, mount tools
or other required startup utilities), nor a test of native filesystem
execution. Host objcopy produces the ELF64 imgrd symbol pair; the real
MEMORY service and not a placeholder executable is linked against it.

Actual local GCC-model static ELF64 MEMORY links have no strong
imports and pass native loader preflight with 176/187 pages. The
ten actual images plus two remaining fixture plans use 2546/2659
pages including 352 service-table pages, within the 3072-page pool.
The next QEMU trial requires the actual MEMORY entry in its distinct
boot root, in addition to the prior nine. The previously failed RS
privilege stage is still mandatory and will report rejected operation
details if it fails. TTY and INIT remain fixtures; successful image
admission does not establish IPC scheduling, actual MEMORY I/O or login.

Firmware CI #47 passed the actual MEMORY static link, deterministic
host MFS creation and content checks, and QEMU admission of all ten
real images (hosted aggregate 2545 pages). It failed later, at
`SYS_DIAGCTL` (0x62c) from the real RS after metadata return.
That call is the existing service diagnostic interface, not a
privilege-table operation. The serialized boot path previously had
no diagnostic mapping.

The next isolated stage maps the real common do_diagctl handler in
the firmware-test kernel for the ordinary caller-owned diagnostic
byte stream only. It accepts only the root RS DIAGCTL_CODE_DIAG
operation with bounded mapped input; the one exact source/length is
authorized for that dispatch and cleared immediately afterwards.
Stacktrace and diagnostic signal registration remain unsupported
in this serialized RS path, VM cannot use the newly mapped call, and
kernel call-mask checks still apply. The actual message length is
already a signed int in the wire structure; the common handler uses
that type. The test terminal labels actual diagnostic lines and
verifies the real reply, not a synthesized successful return.
Both full firmware-test kernels link locally, and the changed
common diagnostic handler also compiles against the ELF32 headers.
The earlier mandatory full RS privilege-return checkpoint remains
unchanged; no services are released by this change.

### Native kernel-information page

The real RS diagnostic in firmware CI #48 reported that
`get_minix_kerninfo()` received a null pointer. The common `MINIX_KERNINFO`
handler correctly returns an error while the kernel has not published an
address; the native boot path must still provide the mapping. Do not remove
the libc assertion or substitute a dummy clock.

The historical AMD64 linker layout placed the public information records
alongside the boot map and kernel diagnostics across four pages. The native
link now retains only `minix_kerninfo`, `kuserinfo` and `kclockinfo` in the
dedicated, page-aligned section; the remaining kernel objects stay private.
The native linker bounds this section to one page and rejects global
user-mapped code. The firmware test inspects every actual kernel link for
the three exact records and for isolation from the private objects and
other sections. The i386 and ARM object declarations retain their historical
section layout.

This is a prerequisite, not a working shared mapping. The existing native
root admission rejects overlapping physical spans; adding a general alias
exception would violate its contract. Publication requires a separately
validated, kernel-owned read-only and non-executable user mapping for the
dedicated page, with correct ownership, distinct kernel/user address
handling and no collision with the ELF image or stack. The boot-time
information fields must be initialized before the address is returned.
For the native ABI, clock and stack data must reflect the actual kernel
records, not fixture values. The native mapping, RS initialization and
full boot remain unqualified until real runtime tests pass.

### Real init dependency prefix

The first ordinary userland service still needs a complete target libc,
not the minimal libc used by the privileged boot services. The default
`sbin/init` source now avoids the unavailable, unused machine CPU header
on native AMD64 only, and the chroot tty configuration pathname buffer
can hold the entire configured root plus the tty filename.

The separate host-model gate `releasetools/test_x86_init_link_prefix.sh`
queries the real NBMake init flags and library order, builds the full
default seven-source libcrypt graph and five actual libutil providers,
then compiles the necessary common NetBSD/MINIX libc source subset and
the real architecture-selected string assembly. It supplements the
compact SDK with explicitly named in-tree network headers rather
than host headers. It never executes the target program or fills
unresolved references with dummy implementations.

Run the gate with the corresponding staged profile and actual NBMake:

```sh
sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-56 32
X86_IPC_PAYLOAD=56 sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-56 64
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-120 64
```

Local GCC 14 host-model results: the ELF32 lane compiled 190 libc
source/assembly objects, and each ELF64 lane compiled 189, in addition
to init and its twelve libutil/libcrypt providers. All 86 direct strong
imports of the initial relocatable prefix were proven defined in the
next real linked object. The remaining transitive strong imports were
77 for ELF32 and 76 for each ELF64 profile. They remain printed and
must not be suppressed. The full AMD64 libc graph is still blocked by
its missing architecture-specific syscall/ucontext source manifest;
startup, context/signal ABI, complete executable link, and runtime
init execution remain unqualified. This does not resolve the shared
kernel information page or change boot-service admission.

The second archive in the same gate adds 75 real providers for calendar
and timezone APIs, decimal floating-point conversion, stdio and wide
characters, Citrus C locale data, SHA-256, red-black tree operations,
and ordinary filesystem wrappers. It checks the NBMake time, gdtoa
and architecture manifests, includes the actual architecture-selected
rounding and alloca assembly, and repeats archive selection so newly
introduced references to the original archive are not lost. The
LP64 implementation of strcspn is in strspn.c, not the conditional
ILP32 implementation in strcspn.c.

| Host-model profile | First-stage unresolved | Resolved in second stage | New unresolved | Remaining |
|---|---:|---:|---:|---:|
| ELF32, 56-byte payload | 77 | 54 | 2 | 25 |
| ELF64, 56-byte payload | 76 | 55 | 0 | 21 |
| ELF64, 120-byte payload | 76 | 55 | 0 | 21 |

Each resolved name must be actually defined by the linked object.
The remaining imports are printed, including native startup, signal,
IPC and memory interfaces. The full static executable, correct native
libc manifest, shared kernel information publication, RS initialization,
and full boot are still outstanding. These results are not a native
release or hardware qualification.

### Production provider correction and static final-link boundary

The previous counts describe the earlier selected-source gate; NBMake now
proves that MINIX's `getpass.c` and `raise.c` override the inherited
NetBSD files through the real gen manifest's search order. In particular,
the inherited raise was incorrectly dragging unsupported LWP calls into
the qualification link. The existing MINIX provider uses its normal
process-signal API without changing production signal semantics.

Two actual portability corrections are also included. MINIX sysconf
consumes the existing public UVM sysctl constants and statistics type
instead of including NetBSD's kernel VM headers and architecture lock
types. The allocator no longer requests the optional NetBSD utrace
transport on MINIX, where the syscall is explicitly listed as missing.
It retains the existing unsupported-option warning and does not provide
a pretend trace function; non-MINIX tracing remains unchanged.

To include the third dependency stage, supply the existing NetBSD host
tools as the fourth and fifth arguments:

```sh
sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-56 32 /path/to/nbyacc /path/to/nblex
X86_IPC_PAYLOAD=56 sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-56 64 /path/to/nbyacc /path/to/nblex
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_init_link_prefix.sh /path/to/nbmake /path/to/sdk-120 64 /path/to/nbyacc /path/to/nblex
```

This stage verifies the production NSS manifest and generates the real
parser/lexer with its actual prefix and scanner buffer rule. It compiles
ordinary NSS, sysconf and stdio providers, the inherited real *static*
dynamic-loading fallback (not a functioning dynamic linker), original
stack-protector and libc initialization, the existing MINIX IPC assembly
and kernel-information client, actual architecture atomic assembly, and
the real i386 signal return and compiler-rt arithmetic providers.
No kernel mapping, permission, signal frame or clock value is fabricated.

| Corrected host-model profile | Stage 1 unresolved | Stage 2 unresolved | Stage 3 added objects | Stage 3 unresolved | Actual static final link |
|---|---:|---:|---:|---:|---|
| ELF32 / 56 | 72 | 22 | 37 | 1 | successful ET_EXEC, no undefined symbols or interpreter |
| ELF64 / 56 | 71 | 18 | 28 | 2 | fails on `__sigreturn` only |
| ELF64 / 120 | 71 | 18 | 28 | 2 | fails on `__sigreturn` only |

The actual production CSU NBMake all target builds eight objects per
model. Linking the normal startup/termination objects with the prefix
then attempting a real host static link resolves the legitimate linker
symbols (*including* `_end` and the constructor array starts).
The only remaining real unresolved AMD64 function in this selected
graph is its missing native signal-return trampoline. The gate requires
this exact diagnostic and does not ignore undefined references or
borrow the i386 trampoline.

The ELF32 result is a static host-model link, **never executed**, not a
MINIX target image or a new release. Full native libc and signal ABI
qualification, actual read-only kernel-information publication, RS
initialization, and full native boot to login still remain open.

### Terminal login bootstrap: actual getty link boundary

To qualify the inherited `getty` alongside `init`, add
`X86_INIT_GETTY=yes` to each command above. The host tool directory
containing `nbyacc` and `nblex` must also contain the actual
`nbperf` and `nbtic` produced by the NetBSD tools build. An explicitly
requested getty test without the required tools fails, rather than
silently stopping at an earlier init stage.

The qualification uses all three unchanged production getty sources,
the nine-object NBMake-built terminfo archive, four actual libutil
providers, and the same selected libc and CSU objects already used
by init. It adds the architecture-selected inherited sigsetjmp/siglongjmp
implementation, which references the existing MINIX sigprocmask
provider, plus real terminal, directory, database, formatting and
other ordinary libc dependencies. Omission of either libutil or
libterminfo is checked separately. Neither target executable is run.

An LP64 portability issue was found in the MINIX getdents provider:
the public header declares an `int` return, matching the actual
`_syscall` return type, but the definition used `ssize_t`. The latter
is only equivalent on i386. The definition now matches the existing
public API, with unchanged request logic. An independent typed
consumer and the real provider are compiled; the old and corrected
i386 objects were byte-identical in the host qualification.

| Host-model getty profile | Extra libc source objects | Final strict static link |
|---|---:|---|
| ELF32 / 56 | 38 | Successful ET_EXEC, no undefined symbols or interpreter |
| ELF64 / 56 | 37 | Fails solely on `__sigreturn` |
| ELF64 / 120 | 37 | Fails solely on `__sigreturn` |

This establishes the same real remaining signal-return dependency
for both initial programs. It does not establish a native MINIX
signal ABI, a working TTY backend, user-mode kernel-information
publication, a running getty or login prompt. Full AMD64 boot and
the real kernel/service runtime remain unqualified.

### Ordinary native VM link (after CI 68)

The older link diagnostics above describe earlier commits. The ordinary
AMD64 VM object set now links without a replacement RS object; optional
native VM replica creation remains explicitly unsupported, before any
pinning or state mutation. There is no native writable page-table alias
implementation and no claim of VM live update. The strict host-link
gate accepts only the final linker-generated _end and _etext in the
relocatable aggregate and requires no unresolved strong symbols in the
actual ELF executable. The normal qualification image must use a
byte-identical VM executable. Explicit fork/exec experiments remain
separate. Release readiness and all device authorization gates remain
unchanged.
