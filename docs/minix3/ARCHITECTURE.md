# Native 32-bit and 64-bit MINIX 3

**English** | [Čeština](ARCHITECTURE.cs.md)

[Build](BUILD.md) · [Testing](TESTING.md) · [README](../../README.md)

## Target choice

The long-term goal is two native builds from one source tree:

| Selection | Build machine / architecture | Kernel and services | Qualification |
|---|---|---|---|
| 32 | i386 / i386 | ELF32, 32-bit x86 | Existing development target; keep all current CI tests |
| 64 | amd64 / x86_64 | ELF64, native 64-bit x86 | Port not yet implemented; selection stops before building |

The ASUS Eee PC 1000H with Atom N270 uses the 32-bit build. The existing
x64 EFI loader runs as a 64-bit firmware program but loads an ELF32 MINIX
kernel; that is not a native 64-bit MINIX system.

Use the new build selector from the repository root, after preparing the
host packages and sources described in [BUILD.md](BUILD.md):

```sh
python3 releasetools/build_minix_arch.py --arch 32 --phase tools --jobs 2
python3 releasetools/build_minix_arch.py --arch 32 --phase release --jobs 2 --smp
python3 releasetools/build_minix_arch.py --arch 64 --check
python3 releasetools/build_minix_arch.py --arch 64 --plan
```

With no architecture argument an interactive terminal offers 32/64;
noninteractive builds default to 32. The two build plans have different
object, destination and release directories under the parent directory
(or a chosen `--build-root`), and distinct target toolchain and planned
image names. The existing i386 image creation instructions remain valid.
The 64-bit plan prints its missing capabilities and exits unsuccessfully;
it never silently builds i386 or produces an incorrect 64-bit artifact.
GitHub Actions has the same 32/64 dispatch option. Pushes default to 32.
A 64-bit request currently stops at the architecture check before fetching
sources or compiling the release.

## What must be ported

Source inspection in `test/full-e2e` at commit
[`cd7c692`](https://github.com/lukascernohorsky/minix3_upgrade/tree/cd7c6920fc27a23267151e4fa43a151d99d4845e)
shows that MINIX-specific kernel, VM, libc/libsys and machine headers
currently have i386 and ARM implementations, not x86_64. The NetBSD
userland tree contains some x86_64 libc routines, and build.sh knows the
NetBSD amd64/x86_64 machine pair, but `sys/arch/amd64` is absent and
the MINIX toolchain naming explicitly uses elf32. These inherited pieces
are a useful starting point, not a buildable native port.

The IPC envelope is explicitly defined as 64 bytes, with an 8-byte header
and a 56-byte payload. Compile-time assertions now also pin the endpoint,
message type and payload offsets without changing existing i386 layout. The host data-model test compiles **actual
existing payload definitions** as both ELF32 and ELF64 objects, with no
guest or multilib runtime required. For example:

| Payload | i386 | x86_64 LP64 |
|---|---:|---:|
| mess_1 | 56 B | 80 B |
| mess_3 | 56 B | 64 B |
| mess_4 | 56 B | 80 B |
| mess_7 | 56 B | 72 B |
| mess_u64 | 56 B | 56 B |

These results are not a 64-bit kernel test. There are 256 asserted message
payload types in this snapshot; audit every field and all protocol users,
including pointer and length conversions. Do not remove the assertions
or truncate addresses to make an LP64 build compile.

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

References: [AMD64 system programming manual](https://docs.amd.com/v/u/en-US/24593_3.44_APM_Vol2)
and [x86-64 System V ABI](https://gitlab.com/x86-psABIs/x86-64-ABI/-/tree/master).
