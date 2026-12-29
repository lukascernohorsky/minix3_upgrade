# Native AMD64 userland: installation staging evidence

[Czech](AMD64-RELEASE-STAGING.cs.md)

The native AMD64 port remains behind the `build.sh` release qualification
check. The following is an offline prerequisite for installation media, not
a general release, successful boot, or physical installation. It never
runs the staged target programs and does not write a disk device.

The shell-root staging tool checks one exact compact or extended IPC profile
record (56/120-byte payload), and rejects an explicitly requested different
profile. Each input and stripped output must be a regular ELF64 little-
endian AMD64 static executable with the MINIX identity note and complete
file-backed load segments. Stripping must preserve the program-header table,
entry and mapped bytes, except the ELF section-directory fields. These
checks do not by themselves prove the IPC ABI of each independently supplied
file: use the userland artifacts from one matching build, not a mixed set.

A stage is prepared in a private sibling directory, with a publisher lock,
and renamed to `install` only after all checks finish. Any failed tool or
verification leaves no partial installation directory and removes its own
lock. A pre-existing `install` directory is never overwritten. The caller
must keep the source directory immutable while staging. A lock from a
forcibly terminated process requires operator review; do not remove a lock
while a publisher is active.

For previously built, matching IPC56 and IPC120 userland directories from
our native startup qualification, containing all 17 ordinary ELF files:

```sh
sh releasetools/test_stage_amd64_shell_root.sh /build/amd64-56 /build/amd64-120
```

This runs real host stripping and inspection, verifies both profile outputs
and rejects opposite profiles, malformed or foreign ELF files, symlinks,
ambiguous profile records, concurrent publishers and a normal host-tool
failure. The earlier stage left incomplete output on the same tool failure.
The ordinary libexec host preflight also maps all 17 stripped images in
both profiles, including the eight startup utilities. The x86 build matrix
routes the optional startup tools only into AMD64 lanes; the i386 lane and
minimal image use their existing inputs. No login account data is needed
by the staging or loader tests.

A complete native `build.sh` distribution, QEMU UEFI login and terminal
interaction, installation from a prepared ISO/IMG to a clean virtual SATA
disk, and boot from the installed disk still require separate qualification.
