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

## Combined i386 qualification candidate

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
