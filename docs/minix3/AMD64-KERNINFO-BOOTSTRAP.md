# AMD64 kernel information and VM/RS bootstrap (2026-12-28)

Continuation of draft PR #552 and [the TTY checkpoint](AMD64-PRODUCTION-TTY.md).
This is a native UP bootstrap increment, not a release or a completed boot.
The next increment is documented in [native bootstrap scheduling and SEF](AMD64-BOOT-SCHEDULING.md).

## Production changes

- The actual kernel linker isolates `.usermapped` in one page. Initial
  VM and each admitted boot service now have a read-only, non-executable
  user alias one page above the exclusive `kinfo.user_end` boundary,
  outside the range VM may allocate, preserving the unmapped guard page. The kernel derives the frame from its own
  verified supervisor RW/NX mapping, not a VM-provided address.
- Root admission permits exactly this one page alias, while requiring
  the complete manifest, exact effective protections, owned table
  frames and no other physical or virtual overlaps. Private kernel
  records remain private. `MINIX_KERNINFO` publishes actual ABI
  magic, public stack metadata and the live clock record; no fabricated
  pointer, executable IPC vector page or disabled libc assertion.
  Service root snapshots also require the exact public leaf.
- Native libc SENDA marshals the C arguments (table, count) to the
  common kernel ABI (count, table) before the interrupt.
- The serialized VM/RS dispatcher can now invoke real common
  SENDA and pending receive handling on bounded, checked tables.
  Immediate receive delivery and deferred delivery both copy the
  actual kernel message. A scoped cross-root copy does not schedule
  or release the blocked peer. The actual safecopy handler verifies
  VM's read grant from RS, including the grant table and endpoints;
  the bootstrap provider supports bounded copying of the RS public
  process table across the pinned roots. Other cross-root copies
  remain refused. This is not a general grant or IPC implementation.
- Repair the inherited VMCTL host test link with real boot VM, copy,
  process, clock, and native platform providers. Host test fatal paths
  trap, and privileged CR3 switching is wrapped; no production
  placeholder was added.

## Reproducible local checks

Using separately staged 56- and 120-byte SDKs and real NBMake, run
from the repository root:

```sh
SDK56=/path/to/sdk56
SDK120=/path/to/sdk120
for payload in 56 120; do
    case "$payload" in 56) sdk="$SDK56";; 120) sdk="$SDK120";; esac
    X86_IPC_PAYLOAD=$payload sh releasetools/test_x86_initial_vm_boot.sh "$sdk"
    X86_IPC_PAYLOAD=$payload sh releasetools/test_x86_native_kernel_vm_root.sh "$sdk"
    AMD64_TRANSFER_BUILD_ONLY=yes X86_IPC_PAYLOAD=$payload \
        sh releasetools/amd64_transfer/test.sh "$sdk"
done
```

All three checks passed for both profiles using GCC/binutils on the
host model. The first executes the real kernel root/page construction
and verifies the actual live page and pointers plus the unmapped guard. The second executes root
admission and VMCTL, including refusal of generic, forged-VA, writable,
and executable aliases; it also compiles actual legacy ELF32 SYS_FORK
and VMCTL units. The firmware test builds and links the actual native
qualification kernel (including the real safecopy handler), VM fixture
and EFI application without guest execution. Disassembly of the real
native libc object in each profile confirms `xchg %rdi,%rsi` immediately
before SENDA's `int $0xf1`. No new Python build dependency.

Also passed in both profiles:
```sh
NB=/path/to/nbmake
for payload in 56 120; do
    case "$payload" in 56) sdk="$SDK56";; 120) sdk="$SDK120";; esac
    NBMAKE="$NB" X86_IPC_PAYLOAD=$payload \
        sh releasetools/test_amd64_kernel_core.sh "$sdk"
    X86_IPC_PAYLOAD=$payload X86_TTY_LINK=yes \
        X86_VM_BOOT_EXPORT_DIR="$PWD/services-$payload" \
        sh releasetools/test_amd64_vm_production_support_link.sh \
        "$NB" "$sdk" --minc-partial-host
done
```
The latter built eleven actual host-linked static ELF64 service images
(VM, RS, PM, VFS, DS, SCHED, MIB, PFS, MFS, memory and TTY); the ten-service
plus two-fixture loader plan consumes 2546 pages (56) or 2659 (120), of
3072 reserved pages. This explicit host qualification profile excludes
optional native VM live update. It does not claim complete native
toolchain/target linkage, actual service execution or installation.

## Outstanding production gates

- QEMU and OVMF are not installed on this host. The changed IPC/grant
  paths have compiled and linked, not been exercised in a guest;
  real CPL3 write-fault/clock progression and full VM/RS startup remain
  mandatory. The firmware test now checks the public alias and guard in
  every admitted root, and the fixture reads the actual libc kerninfo
  pointer, observes live PIT ticks and rejects a kernel write destination
  in the public page. Run the existing firmware script without the build-only
  option with real VM and RS images, extend its current privilege
  milestone to require SEF init/response, then test all services.
- RS's next boot stages require actual scheduling (`SYS_SCHEDCTL`),
  privilege release (`SYS_PRIV_ALLOW`), dispatch of PM and other
  admitted boot services, normal notifications/scheduling and proper
  VM lifecycle. The two-peer dispatcher is still deliberately
  bounded. Do not enable all services simply to skip these checks.
- Normal user fork/exec, native signal handling, TTY/IS authenticated
  access to private diagnostic data, real TTY device/IRQ startup,
  unified target build, install media and installed disk reboot are
  still unqualified. SMP lacks the native `arch_smp.h`.
- Full CI was not manually dispatched. The prior full IPC selector and
  target readiness gates have not been claimed as passed.

See the TTY checkpoint for the remaining release dependency order.
