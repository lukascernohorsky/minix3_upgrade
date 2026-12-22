# PCI configuration error handling

The existing configuration-mechanism-1 helpers performed data-port I/O
even if selecting the target register failed, returned an uninitialized
value on failed `sys_in*`, discarded write status, and the IPC server
masked several backend errors as success. A stale selector could target
a different register/device. This change keeps the successful existing
IPC request types, data fields and on-wire values.

The PCI server serializes select/data/deselect and propagates the first
failure (or deselect failure if data succeeded). It never accesses the
data port after a failed select. A failed read does not publish an
output value; the server's scalar compatibility reply uses all-ones
data with an error status. A successful read of all-ones hardware data
remains successful, important during enumeration. Invalid alignment,
width and offset are rejected instead of silently rounding to a
different register. Successful valid transactions use the same ports
and register addresses as before.

PCI discovery skips incomplete identity reads. BAR probing now requires
successful original BAR/command reads, verifies that COMMAND decode is actually disabled before writing the
probe BAR, restores and reads back the exact original BAR before
restoring command decode, and will not re-enable decode if BAR
restoration fails or the readback mismatches. COMMAND restoration
is also verified. Successful port I/O alone does not prove that the
hardware accepted the register write. A failed/ambiguous probe marks that device unsafe,
hides measured BARs and rejects reservation/resource-grant attempts.
This is conservative; if transport itself fails during restoration the
software cannot prove the device state. It is not a DMA fence.

All six read/write IPC handlers now return backend status, IDs have
deterministic error values, short replies are zeroed, nonpositive
name-copy lengths are rejected, and BDF cfgwrite ioctl reflects write
failure. Actual string copy remains bounded to the requested positive
length and source length as before.

## Compatibility and remaining work

Existing `pci_attr_r{8,16,32}` and `pci_attr_w{8,16,32}` libsys
callers panic on IPC/backend errors by existing design. They will now
see errors that were previously disguised as success; ordinary valid
successful calls have unchanged ABI. Do not silently hide these
failures again. Add opt-in status-returning client interfaces and
migrate drivers that can fail initialization cleanly or be recovered
by RS: especially storage at_wini/AHCI, libvirtio, e1000, rtl8139/8169,
vt6105, ip1000, fxp, lance, TI CardBus and AMD IOMMU, and procfs to
avoid an inventory-read fault killing the server. Remaining audio,
legacy NICs and VBox also use the existing scalar interfaces.
The audited constant-width/offset callers use correctly aligned
register locations; malformed hardware-derived capability pointers
can now return EINVAL. The historical Lance RMW of a 32-bit PCI
COMMAND/STATUS dword needs independent review as STATUS is W1C.

Old in-server scalar helpers retain the all-ones sentinel for their
remaining internal callers (bridge setup, capability display,
interrupt routing, etc.). These sequences still need independent
conversion to checked transactions where they perform RMW.
This patch does not change legacy PCI ACL/ownership policy or claim
that bus master stop/reclaim is safe. Configuration access dispatch
does not yet enforce exclusive owner for legacy callers; changing
that policy requires a compatibility review (procfs is an example).
The experimental new DMA containment API is separate development.

Local host tests:
```sh
sh releasetools/test_pci_cfg_cycle.sh
```
The fixtures exercise the production config-cycle code and extract the
actual PCI handler and BAR transaction bodies into a host C harness
with mock syscalls; none accesses physical hardware. Tests cover
successful reads/writes at every width, true all-ones data, select,
data and deselect failures, invalid geometry, status replies, bounded
names, initialized IDs, zeroed replies and BAR restoration ordering.
