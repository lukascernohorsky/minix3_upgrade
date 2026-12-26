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
Both target compilation lanes require eight actual ELF32/ELF64 objects
from the nine-object production manifest with actual staged public
headers. This is a partial, compile-only milestone: setupterm.o, the
complete terminfo archive, libedit/libcurses/libl, tty and native shell
execution remain unqualified. The host-model strict build of setupterm
exposes duplicate DIOCEJECT and FIONREAD declarations and device headers
outside the current header-stage subset. No ioctl values or runtime
behavior are changed here.
