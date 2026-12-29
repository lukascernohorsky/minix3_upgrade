# Native AMD64 runcom qualification

[Česky](AMD64-RUNCOM-CI.cs.md)

The isolated `amd64-runcom` operation builds a fresh SDK, native kernel and
MINIX services and runs the startup trial under QEMU/OVMF. It is not a full
release, installation, or interactive login certification.

Run locally on a supported build host with C and linker tools, m4, QEMU,
OVMF 4 MiB firmware, and the system crypt development library. FreeBSD
requires 15.2-RELEASE or later. Choose an external output directory:

```sh
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-56 -V MINIX_IPC_PAYLOAD=56 amd64-runcom
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-120 -V MINIX_IPC_PAYLOAD=120 amd64-runcom
```

The two profiles use separate build roots. The dedicated GitHub Actions
workflow runs both profiles on Ubuntu 24.04 with fail-fast disabled, only
on explicit `tests/amd64-runcom-*` branches or manual dispatch. The existing
i386 release workflow is unchanged. The ordinary startup trial must finish
without ignoring errors; the existing unqualified full-release gate stays
in place. A passing runcom trial is not yet a full login or installation.
