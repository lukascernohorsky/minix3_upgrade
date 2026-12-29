# AMD64 production port — TTY and support library checkpoint (2026-12-28)

[Czech](AMD64-PRODUCTION-TTY.cs.md)

**Status: incomplete native port; not a release or installable MINIX image.**
This checkpoint starts at PR [#551](https://github.com/lukascernohorsky/minix3_upgrade/pull/551),
`add33ef5519eeb84b682c9bfc91f2194bd0ff8b0`. The branch head was checked
before work began. No newer AMD64 candidate was found. The latest relevant
firmware run inspected was [AMD64 firmware CI #48](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52200940368)
(job 161422317074). It admitted ten real service images, reached real VM
and RS user execution and validated early RS calls, but failed on
`get_minix_kerninfo(): _minix_kerninfo != NULL`. PR #551 also leaves a
native `__sigreturn` unresolved in the init/getty link boundary. These
are runtime/ABI blockers, not missing pass markers.

## Implemented

- NBMake selects the genuine PC console, keyboard, UART and CP437 font
  for both i386 and x86_64. This is shared hardware-driver code, not a
  simulated driver; it does not establish native kernel IRQ delivery.
- A driver-owned synchronous output buffer is a full-width pointer,
  separate from the caller's grant. Client data still passes through
  `sys_safecopyfrom`; serial copy errors are returned rather than
  consuming stale bytes. Native libsys selects the existing PC
  DEVIO/VDEVIO and BIOS wrappers (`sys_in`, `sys_out`, `sys_voutb`,
  `sys_readbios`); the kernel's permission checks remain required.
  Failed `sys_in` leaves the caller's output unchanged.
- The AMD64 libminc graph includes the genuine NetBSD `memcpy_chk`
  with existing `__chk_fail`, including bitcode graph metadata. FORTIFY
  is not disabled. Invalid BIOS console geometry is rejected; GOP
  handling remains distinct.
- New host regression exercises the actual TTY output and DEVIO helper
  with a controlled kernel-IPC dependency. The host archive/IPC
  selector runs the new test on each AMD64 IPC profile. The optional
  full TTY static link uses the actual TTY sources, CSU and selected
  production libraries in the existing explicit partial-libminc
  qualification lane. It does not replace a fixture in the boot image.
- No new Python dependency, no changes to master/stable, no weakening
  of the full AMD64 build gate. The ARM serial consumer needed the
  shared pointer change too; ARM target compilation was not available.

## Reproduce locally

From the repository root on x86-64 Linux, with GCC and GNU binutils,
using a fresh working directory outside the source tree (the local
run used GCC 14; no MINIX-target Clang or QEMU/OVMF was available):

```sh
ROOT=$PWD
WORK="$ROOT/../build-amd64-tty"
mkdir -p "$WORK/nb"
(cd "$WORK/nb" && "$ROOT/tools/make/configure" && sh buildmake.sh)
NB="$WORK/nb/nbmake"
X86_HEADERS_EXPORT_DIR="$WORK/sdk56" \
  sh releasetools/test_x86_native_install_headers.sh "$NB" --host-check
X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR="$WORK/sdk120" \
  sh releasetools/test_x86_native_install_headers.sh "$NB" --host-check

sh releasetools/test_x86_native_libminc_manifest.sh "$NB" "$WORK/sdk56" --host-check
for payload in 56 120; do
  X86_IPC_PAYLOAD=$payload sh releasetools/test_x86_native_libsys_components.sh \
    "$NB" "$WORK/sdk$payload"
  X86_IPC_PAYLOAD=$payload sh releasetools/test_x86_tty_production.sh \
    "$NB" "$WORK/sdk$payload"
  X86_IPC_PAYLOAD=$payload X86_TTY_LINK=yes \
    X86_VM_BOOT_EXPORT_DIR="$WORK/services$payload" \
    sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NB" "$WORK/sdk$payload" --minc-partial-host
done
```

Actual local results (host-model compilation/linking, not MINIX execution):

| Check | i386 (56 bytes) | AMD64 (56 bytes) | AMD64 (120 bytes) |
| --- | --- | --- | --- |
| Staged SDK and ABI | pass | pass | pass |
| Actual libsys objects | 135/135 | 122/122 | 122/122 |
| Actual TTY + PC support relocatable link | pass | pass | pass |
| TTY full-width / grant / DEVIO regression | not run on ELF32 | pass (host) | pass (host) |
| Static TTY ELF64, no strong undefined imports, no interpreter, no W+X LOAD | not tested here | pass | pass |
| VM boot-only and RS/PM/VFS/DS/SCHED/MIB/PFS/MFS/memory static ELF64 | not tested here | pass | pass |
| Full system build, login/shell, installer and reboot | not tested | not qualified | not qualified |

The actual 56-byte libminc manifests: i386 141 native / 272 bitcode graph
entries, AMD64 142 / 274. The VM support links exclude optional VM live
update and use a qualification MFS ramdisk; neither constitutes a
production guest image. The loader's existing ten-service/two-fixture
plan needed 2546 pages (56) and 2659 (120), below its 3072-page reservation;
this calculation does not yet include the newly linked TTY image.
The compact and wide SDK directories, static executables and output
directories remain separate. Existing i386 message size remains 64 bytes.
AMD64 message sizes remain 64 and 128 bytes respectively.

Observed SHA-256 of local TTY executable outputs (host compiler; these
are diagnostic fingerprints, not published binaries):
- payload 56: `1130a65eb43c2ea0e181fd2d5e0e57c4cae4a41f948c7eaa1e73434540f26f43`
- payload 120: `e49e8baf3de1676e7922353967de2ccbc6dabb55b631e6120372819071466861`

Additional local checks after the draft was opened:

```sh
sh build.sh -m i386 target-check
sh build.sh -m amd64 target-check
sh releasetools/test_x86_ipc_selector.sh "$NB" "$WORK/sdk56"
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_kernel_vm_root.sh "$WORK/sdk120"
```

- i386 target-check: exit 0. AMD64 target-check: expected exit 1
  (unqualified native port; missing memory/ipcconst machine headers
  and libc syscall make fragment in readiness inventory).
- IPC selector: exit 1. Its build.sh profile, separate-root,
  wrong-SDK install rejection and the preceding wide service checks
  succeeded. A later host executable link in the existing native VM
  root qualification fails on unresolved
  `amd64_boot_service_ready`, `data_copy`, `enqueue`,
  `amd64_boot_vm_self_map`, `amd64_boot_bind_service`.
  The isolated 120-byte root test reproduces this failure (exit 1).
  The corresponding production VMCTL source and its test script and
  client are unchanged from #551. This is not a successful full
  selector run, and the newly added wide TTY test was not reached
  through it; the direct TTY test on the 120-byte SDK passed separately.
  The failure concerns the host link boundary and does not by itself
  prove these providers are absent from every target kernel build.
  Correct the test/production provider boundary using actual code;
  do not satisfy the link with empty implementations.
- Native kernel SMP qualification also reports missing `arch_smp.h`.
  Do not claim SMP qualification.

No full CI was manually triggered for this checkpoint. The aggregate
archive lane and actual MINIX Clang target lane were not run locally.

## Dependency-ordered continuation / release gates

1. Publish the real dedicated native kernel information page introduced
   earlier in `minix/kernel/usermapped_data.c` and bounded by
   `arch/x86_64/kernel.lds`. Initialize only public stack/clock fields,
   set ABI flags and user virtual pointers; admit an explicitly authorized
   read-only/NX alias in each user root and preserve ownership checks.
   Current physical-alias rejection must not be bypassed globally.
   Keep the private machine, boot map and kernel diagnostic buffer private;
   provide TTY/IS authenticated, bounded diagnostics through an appropriate
   kernel interface. Verify both profiles, all user roots, fork/exec, a
   rejected write and live clock updates. A non-null fabricated pointer or
   disabling the libc assertion is not a fix.
2. Replace the bounded VM/RS boot dispatch (see
   `arch/x86_64/boot_copy.c`) with production scheduling, IPC and VM
   root/privilege transitions, including grant checks, notifications,
   interrupts, timer, service initialization, memory allocation/mapping
   and safe exec/fork. Qualify actual VM/RS/PM/VFS/DS and driver startup.
   Enable TTY only once actual DEVIO, firmware/console mapping and IRQ
   delivery work; add its real image to the loader plan and validate
   updated page reservation. Do not mark the ten-service boot fixtures
   as a release.
3. Implement and test the native signal frame and `__sigreturn` path
   across libc, kernel and PM (including register, stack, mask and FPU
   restoration and invalid-context rejection); complete real init/getty
   and shell dependencies and process lifecycle. Check full static and
   normal production linking.
4. Finish the real native kernel/linker/toolchain and service install
   graph, then qualify the existing unified `build.sh`/NBMake targets.
   Only remove the explicit AMD64 target/full-link gates when the actual
   complete build works. Keep independent object/install trees and IPC
   ABI selection (i386 always 56).
5. With QEMU and OVMF, boot actual AMD64 images to login and interactive
   shell for both profiles. Build install media, install onto an empty
   virtual SATA disk, detach installation media and reboot from disk.
   Verify authentication, commands, signals, process/VM, file and disk
   I/O, timer and TTY, then perform i386 build/boot/install regression.
   Only after coherent local qualification run one full CI campaign.
   Record exact toolchain/firmware, serial logs, image checksums, test
   exit codes and any remaining failures.

The release criteria remain unmet. This document and the associated
draft are a continuation point, not a request to promote AMD64.

## Ordinary input delivery accounting

TTY input now stages a batch before the existing grant-based copy. The
queue advances only after successful delivery. On a copy error, the
driver retains the uncommitted input and replies with the error (or
the actual byte count of earlier successful batches). Canonical line
boundaries, EOF and short noncanonical reads retain their behavior.
The grant route, endpoint, permissions and validation are unchanged.

The production support fixture compiles the real input routine for both
IPC profiles and exercises ordinary lines, ring wrap, a temporarily
unavailable delivery, partial delivery and retry, EOF and a short raw
read. Its local copy/reply boundary does not exercise kernel grants,
physical console hardware or native guest login. Completion of ordinary
native VFS/TTY data transfer remains an independent qualification gate.
Local normal and UBSan fixtures passed for IPC56 and IPC120; the same
test with the original routine failed its unavailable-delivery case.
The changed TTY source also compiled as ELF32, without an i386 CI run.
