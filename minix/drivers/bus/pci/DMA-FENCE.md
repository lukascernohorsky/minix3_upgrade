# Experimental PCI DMA containment preflight

This is a private PCI-server helper, stacked on the VM retention and
quarantine foundation. No new IPC request, driver grant, cleanup hook,
RS policy, or DMA activation is provided. Existing PCI reservations
and releases behave exactly as before. In particular no legacy
driver will have bus mastering cleared by this change.

`_pci_dma_capture()` accepts a PCI inventory index and full owner
endpoint obtained by a future trusted caller. It derives BDF,
vendor, device and complete class/programming interface from the
actual PCI inventory and confirms these values through checked
configuration-space reads. It requires the device to be reserved by
that exact endpoint, a single matching RS ACL, and an exact device
ACL entry (not wildcard class access or the old missing-ACL fallback).
The RS label must be `usb2hcd`; supported devices are Intel
ICH7/ICH9 and PIIX EHCI/UHCI controllers used by the laboratory USB2
stages. Kernel process snapshot must verify the live exact endpoint,
not a reused slot. Missing/duplicate ACL, endpoint mismatch, device
identity change, missing config access or failed syscall rejects the
capture. This is not a public lease grant; a future authenticated
RS/PCI protocol must use this snapshot and bind its identity to a
VM lease token and reservation lifecycle.

`_pci_dma_contain()` compares the capture with fresh inventory,
actual configuration identity and full endpoint. It requires the
kernel's RTS_PROC_STOP flag and verifies that the owner remains
stopped at each validation. A future RS caller must maintain the
freeze and exclusive reservation (including preventing new grants
and preventing other actors from writing the device) throughout the
operation. A process stopped snapshot alone is not a durable lock.
A dead/missing owner fails closed in this implementation; its VM
lease remains quarantined, not reclaimed.

The only allowed device register write is the 16-bit PCI Command
register with BME (bit 2) cleared. No PCI Status W1C bits, BAR,
bridge, controller or other configuration registers are modified.
The legacy mechanism-1 backend is accepted only when the actual PCI
service uses it; every config address/data and deselect syscall
reports errors rather than returning undefined data. Re-read command
before write to reject a concurrently changed value. Verify command
afterward, including unchanged non-BME bits, then verify owner and
identity again. If BME was already off no write is made.

**PCI_DMA_MASTER_OFF_UNPROVEN is the strongest possible result.**
It does not prove that the controller halted, posted transactions
completed, or IOMMU mappings drained. No state in the result enum
permits reclaim. Failed readback, BME remains on, owner thawed,
hardware changed or syscall error are containment failures. Require
exclusive fixed integrated hardware in a controlled environment;
configuration identity checks are not a hot-plug removal fence.

## Required next contract

* RS/PCI must introduce an authenticated, explicit lease-request
  protocol, with exact full owner endpoint and BDF from the
  reservation, persist capture plus VM token, restrict all device
  configuration/mapping access and block reassignment before
  starting or stopping a lease. Existing global legacy release
  and ACL deletion are not yet sufficient.
* RS must freeze the old service and keep it frozen, revoke its
  access to configuration and mapped registers, and ensure it
  cannot use direct port I/O. A crash may remove the original
  endpoint; use trusted retained reservation/lease identity and
  an authenticated RS death notification, not driver claims.
  Don't grant a replacement while quarantine remains.
* Device-specific halt/reset must be executed by a trusted
  recovery owner and proven with bounded register status checks.
  For EHCI, disable schedules, prove async/periodic inactive, stop
  RUN and prove HCHalted, then disable PCI MASTER and read back.
  UHCI requires its own stop/HC halted and reset semantics.
  None of these proofs alone is a universal posted-DMA drain.
* Provide a device/transport-appropriate completion or reset/drain
  fence and revoke/fence IOMMU mappings where present. Without a
  trusted proof, retain the VM lease in quarantine. Any future
  reclaim must authenticate the exact VM lease token, endpoint
  generation, BDF and quiescence proof and revoke CPU mappings
  before returning pages to the VM free bitmap.
* Validate forced process death, restart, BDF/endpoint reuse,
  timeout, config error, hardware identity change, failed device
  reset, posted DMA and IOMMU/no-IOMMU cases in a disposable guest.
  Require a real device completion before enabling any new USB
  transfer. No genuine DMA, crash-safe recovery or hardware
  qualification is asserted by this stage.

## Local verification

`sh releasetools/test_pci_dma_fence.sh` exercises production
containment policy over a checked configuration fixture, including
already-disabled BME, refusal to clear, changed identity or owner,
owner stop, ACL refusal, read/write failures and rejection of
non-BME command modifications. It does not call real PCI hardware.
