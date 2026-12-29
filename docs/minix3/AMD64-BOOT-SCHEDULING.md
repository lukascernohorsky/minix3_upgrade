# AMD64 production bootstrap scheduling and SEF (2026-12-28)

Continuation of draft PR #552 from the [kernel-information checkpoint](AMD64-KERNINFO-BOOTSTRAP.md).
This is a bounded native UP bootstrap increment, not a full AMD64 system.

## Production implementation

* The native entry returns through the existing MINIX ready queues, not a
  separate VM/RS scheduler. An expired preemptible quantum is moved to the
  queue tail; a preempted process with a remaining quantum is returned to the
  head. With no runnable process, the BSP waits for IRQ0 in the kernel root.
  Restore the suspended process only after its exact pinned root, privilege
  owner, integer frame, RX instruction page and RW/NX stack page are validated.
* Use a PIT channel 2 measurement to calibrate the actual TSC before
  IRQ0 starts. Charge user/system, kernel and idle cycles separately; only
  processes consume their own quantum. Publish actual CPU information and
  computed CPU ticks. Correct the common enqueue timestamp to refer to the
  queued process rather than the current process.
* Each native dispatch saves/restores baseline AMD64 x87/SSE state and FS/GS
  bases. Extended XSAVE/AVX and FSGSBASE remain disabled until their ABI is
  implemented. Kernel C continues to use general registers only. General
  TLS, signal and exception handling remains outside this increment.
* RS can perform ordinary kernel scheduling and privilege release for the
  admitted boot slots. Both the common handlers and their call masks remain
  authoritative: the root and static privilege owner must match, the
  scheduling and privilege inhibits are independent, and INIT is scheduled
  by SCHED at PM's request rather than by RS. The native bootstrap is UP.
* Common SEND, SENDREC, SENDNB, RECEIVE, NOTIFY and SENDA are admitted for
  checked boot roots and buffers. Queuing a message to an assigned-but-not-yet
  released service does not allow access to its address space. A scoped
  copy to a blocked or preempted owner does not schedule it, clear flags or
  change the current process. The common IPC filters, masks and endpoint checks
  remain in force. Direct safecopy uses the original grant verifier, with
  checked ownership, exact table entry, endpoints and length, and page-bounded
  copying. Indirect grants and general magic/soft-fault handling remain unsupported
  until full native VM fault handling exists. The bounded regular-file read
  candidate is described in [AMD64-EXEC-STAGE.md](AMD64-EXEC-STAGE.md).
* The qualification kernel now maps actual SCHEDCTL, SCHEDULE, SETALARM,
  SAFECOPYFROM/TO and VIRCOPY handlers and links the real timer and memmove
  providers. Its optional additional SEF checkpoint verifies the VM's
  successful RS public-process-table grant copy, its authentic RS_INIT
  async submission/acceptance, and RS scheduling/release of PM. It does not
  claim RS consumed the asynchronous reply or all services completed SEF.

## Reproduction (separate IPC profiles)

Run in the repository root with the installed target headers and real NBMake.
The host-linked service images are produced by the command in
[AMD64-KERNINFO-BOOTSTRAP.md](AMD64-KERNINFO-BOOTSTRAP.md).

```sh
NB=/path/to/nbmake
for payload in 56 120; do
    sdk="/path/to/sdk-$payload"
    d="/path/to/services-$payload"
    NBMAKE="$NB" X86_IPC_PAYLOAD=$payload \
        sh releasetools/test_amd64_kernel_core.sh "$sdk"
    AMD64_TRANSFER_BUILD_ONLY=yes \
        sh releasetools/amd64_transfer/test.sh "$sdk"
    AMD64_TRANSFER_BUILD_ONLY=yes AMD64_TRANSFER_SEF_CHECK=yes \
        sh releasetools/amd64_transfer/test.sh "$sdk" \
        "$d/vm-boot.elf" "$d/rs.elf" "$d/pm.elf" "$d/vfs.elf" \
        "$d/ds.elf" "$d/sched.elf" "$d/mib.elf" "$d/pfs.elf" \
        "$d/mfs.elf" "$d/memory.elf"
done
```

The host scheduler regression executes the common SCHEDCTL, SCHEDULE and
PRIVCTL handlers, actual ready queues, native cycle accounting, independent
inhibits, permission rejection, exhaustion and FIFO rotation. Only PIT
calibration is supplied a deterministic rate; unexpected address access and
panic trap. The firmware build-only checks do not execute guest code.
The ten-service input is host-linked static ELF64, not a fully target-linked
release. The two remaining images are not production TTY and INIT.

## Local results

| Gate | 56-byte payload | 120-byte payload |
| --- | --- | --- |
| Real kernel core + NBMake support archive | PASS | PASS |
| Host common scheduler and native quantum regression | PASS | PASS |
| Initial VM root and public-page regression | PASS | PASS |
| EFI/VM/qualification kernel link without guest | PASS | PASS |
| EFI/VM/qualification kernel link with SEF checkpoint and ten service images | PASS | PASS |
| QEMU/OVMF execution | not run | not run |

The actual relocatable core had 48 unresolved imports; the actual NBMake
archive resolved 19, leaving 29. This is intentionally not an absolute
kernel executable. i386 shared build integrity passed (makecontext, actual
DDEKit call, archive membership and failure propagation, libc object
uniqueness). The changed common `proc.c` also compiled against the staged
ELF32 target headers, and initial VM tests compiled the actual i386 fork
and VMCTL units. No i386 guest runtime was tested. QEMU and OVMF were
unavailable in the local environment. No new Python dependencies.

## Remaining release gates

1. Run the above firmware command with `AMD64_TRANSFER_SEF_CHECK=yes` and
   **without** `AMD64_TRANSFER_BUILD_ONLY` in QEMU/OVMF; require
   `NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK`. Retain the prior
   fixture and negative tests. The new milestone is not runtime-verified yet.
2. Finish native regular address-space lifecycle and VM fault delivery,
   native signal/exception/context ABI, TTY hardware IRQ and device
   calls and full RS/VM/PM/VFS service startup. Preserve the existing
   checks and IPC ABI, not a blanket allowlist.
3. Close remaining production kernel link imports and target libc/userland
   build with standard build.sh/bmake. The full-link guard stays in place.
4. Actual QEMU UEFI login/shell, ISO/IMG, blank SATA installation/reboot,
   system functional tests and i386 end-to-end regression remain required.
   No full CI dispatch or merge was requested for this increment.
