# M12c: controlled storage-driver recovery

**English** | [Čeština](STORAGE-RECOVERY-M12C.cs.md)

This is an experimental, manually enabled QEMU diagnostic, not a required
production acceptance lane. It tests a **deliberate RS refresh of AHCI** on the
existing unified UEFI USB RAM-root profile. It does not claim spontaneous
crash/error recovery, IDE recovery, physical-hardware compatibility, or
successful execution until a real guest run passes.

The source USB image must come from a completed successful MINIX E2E build.
The manual workflow `MINIX M12c controlled AHCI refresh` accepts its run ID
and exact full source SHA, validates the run and its decompressed image
checksum, and records the separate test-harness SHA in diagnostics. If the
artifact is expired or missing, the workflow fails; it does not fetch another
image or fall back to another controller. Run locally with a verified image
and regular copies of OVMF CODE and VARS:

```sh
python3 releasetools/test_qa_ahci_refresh.py
cp /usr/share/OVMF/OVMF_CODE.fd ./m12c-code.fd
cp /usr/share/OVMF/OVMF_VARS.fd ./m12c-vars.fd
MINIX_TEST_HEADLESS=1 python3 releasetools/test_minix_uefi.py --ahci-recovery \
    minix_x86_usb.img ./m12c-code.fd ./m12c-vars.fd ./m12c-logs
```

Safety and acceptance:
- The harness creates a new private ordinary 16 MiB image itself. The
  caller cannot supply a scratch-disk path. USB boot media are read-only;
  no installed hard disk, host block device, optical drive, or fallback
  root is attached.
- Before any raw write and before refreshing, require
  `sysenv bootramdisk=1`, `sysenv ahci=yes`, the sole root mount
  `bootramdisk on / type mfs`, no mounted cXdY devices, the expected
  scratch geometry and the unique host-seeded first-sector anchor.
- Write and read a second aligned sector with closed dd descriptors, sync,
  revalidate the root and anchor, then call `minix-service refresh ahci_0`.
  The pinned ramdisk rc starts AHCI under this label with `-c`; RS
  `do_refresh` sends its reply only when refresh completes.
- Verify RAM-root remains unchanged, anchor and pre-refresh data survive,
  then write/read a third sector. After QEMU exits, independently compare
  the complete scratch file to expected bytes. No filesystem layout or
  physical disk is modified. Timeout, checksum mismatch or missing marker
  is failure.
- The script does not use administrator `kill -KILL` or `minix-service fi`;
  neither is a suitable proof of automatic storage-driver recovery in this
  environment.

Follow-on gates: build a separate RAM-root IDE profile (the current EFI USB
loader hardcodes `ahci=yes`) and verify `at_wini_0` with that profile.
Prepare a controlled QEMU I/O fault injection on sacrificial storage,
prove bounded error propagation and genuine autonomous RS recovery, and
repeat under SMP before considering any HIL test. Recovery of a driver
serving the live root needs a separate design, not this test.
