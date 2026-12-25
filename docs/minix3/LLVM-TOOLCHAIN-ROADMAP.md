# LLVM migration roadmap (i386 and amd64)

The preferred future MINIX toolchain is Clang, its integrated assembler,
LLD, LLVM binary utilities and compiler-rt, with LLDB evaluated separately.
GNU Binutils remains a supported alternative and the regression reference
until the replacement has been qualified. Selection is a build-time choice;
keep architecture-specific object directories and CI results separate.

## Evidence and limits

The tree contains LLVM/Clang 3.6.1 and historical LLD build manifests,
but the LLD distribution source is absent from the pinned tree. Do not
enable the old LLD make targets as though they supplied a current linker.
The GNU MINIX linker has explicit ELF emulations and existing boot linker
scripts; generic LLD ELF emulations are not yet replacements for those
scripts. CI #4 verified the real in-tree Clang and GNU MINIX Binutils
combination on both architecture targets.

An opt-in comparison uses an explicitly supplied, independently verified
host LLVM tool directory and native nbmake (no installation or download by
the test):

```sh
sh releasetools/test_x86_llvm_tools_compare.sh /path/to/verified/llvm/bin /path/to/nbmake
```

With LLVM 19.1.7 from the signed Debian 13 package index, the comparison
passed the actual native source startup/libc/libm stages, the 15/14
architecture string assembly objects, and compiler_rt arithmetic archive
links, using the existing host GCC target-source probe, LLD and LLVM
archive tools. Independent GNU ELF/symbol checks remained enabled. This
is a relocatable-link and archive qualification, not an actual LLVM-only
native MINIX release, full dynamic link, guest boot or native debugger.
The isolated full host-compiler CI lane also uses actual target Clang
for a second link comparison with Ubuntu 24.04's signed
[LLD 19](https://packages.ubuntu.com/noble/lld-19) and
[LLVM 19 utilities](https://packages.ubuntu.com/noble/llvm-19).
[CI #21](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51753204601)
completed the verified MINIX-target Binutils pair, LLVM 19 comparison
utilities installation and actual native Clang host compiler steps.
GNU remains the reference; this is not a full native LLVM/LLD guest release
or a change to the default toolchain. Package versions are printed in the log.

## Qualification sequence

1. Preserve and test the current GNU alternative on i386, including BIOS,
   UEFI and installation/reinstallation. Keep the amd64 release gate closed
   until the real kernel, VM, IPC and userland builds are complete.
2. Build or import a pinned, license-reviewed supported LLVM source
   version with Clang, integrated assembler, LLD, llvm-ar, llvm-ranlib,
   llvm-objcopy, llvm-readelf/readobj and compiler-rt. Record exact version,
   source checksum, host prerequisites and reproducible commands.
3. Prove ELF32 and ELF64 executable, static and dynamic linking including
   MINIX identification, linker-script placement, ordinary relocation
   semantics, archive selection, debug information and TLS/ABI consistency.
   Compare against the GNU reference rather than dropping checks.
4. Qualify boot artifacts and runtime with independent BIOS/Multiboot and
   UEFI tests, QEMU first, followed by bhyve and supported physical hardware.
   Validate IPC and service/driver operation using ordinary functional tests.
5. Inventory build and program dependencies on GNU-specific libbfd,
   libopcodes or command-line behavior; replace only verified equivalents.
   Evaluate LLDB separately, including debugger and debug-info compatibility.
6. Only after the above passes, make LLVM the preferred default while
   retaining explicit GNU selection. CI should cover both toolchains and
   both architectures; batch and run the complete matrix only when useful.

The new comparison does not change the default build, the MINIX kernel or
the full release qualification gate.
