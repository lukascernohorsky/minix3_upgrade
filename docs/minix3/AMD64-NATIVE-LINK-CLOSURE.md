# AMD64 native kernel link checkpoint (2026-12-28)

Base: draft PR #552, commit `8f207eca82846c97ab624d03c3cf0a0e96e8d09b`
(tree `c233142a6cd707c28b32189115fb5214dc83d22d`). This is a
native kernel build checkpoint, not a complete or installable MINIX release.

## What changed

* The normal kernel startup now executes memory validation, system call and
  IRQ-hook initialization, CPU accounting, PIT and FPU initialization before
  entering the ordinary native scheduler. Firmware instrumentation observes
  this path instead of substituting an alternative startup sequence.
* Native providers implement eager FXSAVE64 ownership, safe backtraces,
  early serial debugging, interrupt idle, raw TSC randomness, reset/halt,
  pinned root retirement and the existing public RO/NX information page.
  Physical VM memset validates the normalized free map and frame ownership
  before using a transient supervisor RW/NX scratch mapping; that alias is
  removed before returning. Common SYS_MEMSET now propagates its actual result.
* Native PM signal handling uses a 16-byte aligned context and SysV red-zone
  preservation; registers, selectors, RFLAGS, TLS addresses and MXCSR are
  checked before committing a return frame. The real libc trampoline replaces
  the missing __sigreturn import; PM only updates its signal mask on successful
  restoration. Host context tests exercise production handlers, with only
  simulated mapped user memory and CPU FPU mask. Native ptrace register write
  restrictions are present; syscall/single-step tracing and general fault
  delivery remain unqualified and are not enabled in the pinned dispatcher.
* The actual kernel NBMake graph now links all native production objects and
  existing support implementations, including kernel-ABI exec_elf and
  strlcat, through the high-half linker script. No CRT, userland archive,
  unresolved-symbol exception or section GC is used for the final link.
  The source-controlled full-release build.sh gate remains in place.

## Reproducible local checks

Using the repository root, an actual host NBMake and two fresh SDK directories:

```sh
root=$PWD
mkdir -p /tmp/minix-nb
(cd /tmp/minix-nb && sh "$root/tools/make/configure" && sh buildmake.sh)
NBMAKE=/tmp/minix-nb/nbmake
X86_HEADERS_EXPORT_DIR=/tmp/minix-sdk56 sh releasetools/test_x86_native_install_headers.sh "$NBMAKE" --host-check
X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR=/tmp/minix-sdk120 sh releasetools/test_x86_native_install_headers.sh "$NBMAKE" --host-check
for payload in 56 120; do
    sdk=/tmp/minix-sdk$payload
    NBMAKE="$NBMAKE" sh releasetools/test_amd64_kernel_core.sh "$sdk"
    AMD64_BMAKE_KERNEL_EXPORT_DIR=/tmp/minix-kernel$payload sh releasetools/test_amd64_kernel_bmake.sh "$NBMAKE" "$sdk"
    nm -u /tmp/minix-kernel$payload/kernel
    readelf -h -lW /tmp/minix-kernel$payload/kernel
    AMD64_TRANSFER_BUILD_ONLY=yes sh releasetools/amd64_transfer/test.sh "$sdk"
done
sh releasetools/test_x86_service_build_graph.sh "$NBMAKE" i386
```

Actual results, host GCC/binutils and staged MINIX headers:

| Gate | 56-byte payload | 120-byte payload |
|---|---|---|
| Core+kernel support before final linker | 2 linker boundaries | 2 linker boundaries |
| Complete high-half ELF64 ET_EXEC | 0 undefined | 0 undefined |
| Actual NBMake kernel graph, no test hooks | PASS | PASS |
| Scheduler, fork/exec metadata, signal/FPU host regressions | PASS | PASS |
| EFI test kernel + loader + VM build only | PASS | PASS |

The previous relocatable core had 29 post-support imports; now only
`usermapped_end` and `usermapped_nonglo_start` remain before the actual final
linker defines both. Both production ELF binaries have RX/R/RW PT_LOAD
segments, no interpreter/dynamic segment, and an isolated information page.
The measured file sizes were 161832 and 165928 bytes, respectively; exact size
and hash are compiler-dependent. The i386 production service graph and strict
ELF32 compile of proc, main, debug, clear, memset and trace passed. The AMD64
libc signal return C and assembly providers compile and relocate together.
The init stage-1/2 dependency test passed; stage 3 and getty's new final-link
expectations require actual NetBSD yacc/lex, unavailable on this host.

## Runtime boundary and next work

QEMU and OVMF are unavailable on the execution host. Do not equate any link
success with a guest boot. One targeted firmware CI branch can run the
existing 10 real service images with `AMD64_TRANSFER_SEF_CHECK=yes` to require
the actual VM SEF response and RS PM privilege/quantum checkpoint; TTY/INIT
are still qualification fixtures there, so that is not login evidence.
The production kernel link has no instrumentation.

Next: use serial logs to finish VM/RS production startup; admit and test
native TTY hardware IRQ and port/memory mapping paths; replace pinned-only
address-space ownership with full VM fault, fork/exec and release lifecycle;
complete native libc ucontext and the full init/getty/shell links; integrate
the EFI loader and real services into build.sh release/ISO/IMG; execute clean
SATA installation, reboot, login and shell, then full i386 regression.
ACPI poweroff, SMP and extended xstate are not claimed. A pinned service root
retirement quarantines its frames; general recycling is not yet available.
No master/stable change, no new Python build dependency.

### First targeted CI follow-up

Actions run 52297914246 stopped in its strict production BMake link: the
runner's GNU linker reported the imported AMD64 strncmp assembly had no
`.note.GNU-stack`. All eight imported string assembly providers now
declare their non-executable stack explicitly for MINIX, and the archive
test checks those metadata sections. Both production BMake builds and the
IPC56 core/context regression passed locally again. The strict linker
warning policy is unchanged.

The second targeted run [52298690013](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52298690013)
(job 161739836507) passed the strict production bmake link, built all ten
service candidates, passed the UEFI handoff at 512 MiB and 6144 MiB, and
reached the VM qualification fixture in CPL3 with advancing PIT time and
the real public kernel-information page. It then failed VM check 10:
nonblocking IPC to RS before its root is admitted is deliberately
rejected by the native boot admission check (ENOTSUP), but the old test
expected the common IPC result ENOTREADY. The amended test separately
checks ENOTSUP before root admission, EINVAL for ANY, and ENOTREADY
after admission before the RS request/reply exchange. No root checks
or production IPC checks have been disabled. The run did not reach
its real VM/RS SEF trial or a login prompt.

The previously failing native VM root integration host test now passes
with both SDKs:
```sh
sh releasetools/test_x86_native_kernel_vm_root.sh /tmp/minix-sdk56
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_kernel_vm_root.sh /tmp/minix-sdk120
```
This includes public RO/NX alias protection, invalid mapping refusal,
VMCTL lifecycle and ELF32 SYS_FORK/VMCTL compilation. SMP is still
explicitly not qualified. The modified UEFI fixture compiles and links
with both SDKs; runtime requalification is required.


### Successful QEMU UEFI checkpoint

[Actions run 52299449375](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52299449375),
job 161742383282, commit `63ff9d7ac3b2fe029e3c27bd4d7a6cea98514a25`
(IPC56, Ubuntu 24.04, QEMU q35/TCG, OVMF, one virtual CPU): **PASS**.
The production NBMake kernel link passed. The independent firmware test
kernel passed the 512 MiB and 6144 MiB handoff, VM/RS fixture,
PIT/SYS_TIMES and twelve distinct root checks, and both intentional
invalid-image/missing-file rejection gates. In the ten-real-image trial
at 512 MiB, the actual VM and RS services ran in CPL3 and the kernel
verified the following serial markers:

```text
NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED
NATIVE: REAL RS PM QUANTUM VERIFIED
NATIVE: REAL RS PM PRIVILEGE RELEASE VERIFIED
NATIVE: REAL VM RS GRANT COPIED
NATIVE: REAL VM SEF INIT ASYNC ACCEPTED
NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK
```

The trial stops at this verified checkpoint; it does not prove PM/VFS
have completed SEF, TTY/INIT are production images, or that a user can
log in. IPC120 has local build and host regression evidence, not this
QEMU runtime result. Next changes should extend the real service
qualification past RS release, drive the native hardware IRQ/port I/O
and VM lifecycle work through production objects, and replace the
remaining two fixtures before login qualification. No full CI run or
release gate removal is justified by this checkpoint alone.

### Static init/getty link matrix

The previously unverified third link stage was exercised locally with
host GCC 14.2, GNU binutils 2.44, actual NetBSD-derived nbyacc 1.9 and
nblex 2.5.39, and production staged public headers. The new
`releasetools/test_x86_boot_userland_matrix.sh` runs the whole boundary
in one invocation and refuses to reuse an existing output directory.

```sh
sh releasetools/test_x86_boot_userland_matrix.sh \
    /path/to/nbmake /path/to/nbyacc /path/to/nblex /tmp/minix-boot-links
```

All three models (i386 IPC56, AMD64 IPC56 and AMD64 IPC120) built both
actual init and getty using the real generated NSS parser and lexer:
six static ELF executables, zero undefined symbols, no interpreter or
dynamic segment, separate executable/writable loads and non-executable
stack. The two AMD64 IPC profiles produced distinct binaries. The
script retains the real headers, ELFs and independent readelf/nm
inspection output. The tested relevant source files include the
production replacements from PR #552 at
`f632952d5e4b055672b72699647b5b27493f69c8`.

This is a host-model static link checkpoint, not a released target
toolchain, guest process launch, login, or installer. The native
runtime still needs production VM/RS startup, console and process
lifecycle qualification. No full release gate was removed.
