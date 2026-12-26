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
