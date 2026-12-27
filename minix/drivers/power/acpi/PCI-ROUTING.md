# ACPI PCI IRQ routing

The active MINIX userspace ACPI service obtains native routing-buffer
records from ACPICA `AcpiGetIrqRoutingTable`. This is not a raw AML
parser and does not import a monolithic kernel driver. `pci_prt.c`
contains the architecture-independent bounded buffer reader and route-key
policy; `pci.c` owns the ACPICA calls, bridge tree and existing MINIX IPC
interface. Compile-time checks bind the reader's field offsets and
lengths to the actual ACPICA headers.

The reader validates every row's length, alignment and row-local
NUL-terminated source, plus the complete zero terminator, before attaching
a bridge or resolving any links. Addresses are validated at full native
64-bit width, not truncated to a device number. A named link's source index
selects a resource descriptor, and a single valid IRQ and its
trigger/polarity are committed only if `AcpiWalkResources` also succeeds.

The current IPC key contains bus, device and pin, not PCI function. A
repeated key may represent several functions; only agreeing resolved
routes are reported. A conflicting GSI/mode or a syntactically valid but
unresolved route for a key leaves it unavailable, rather than allowing
the last record to win. This is not a new function-aware routing ABI.
GSI 255 is reserved, and unsupported or unavailable routes are returned
as IRQ -1 with mode zero. PIC mode and a not-yet-discovered PCI root also
return no route. The separate PCI service's existing swizzle and
firmware-line fallbacks are unchanged.

Run the actual driver fixture and target object checks:

```sh
sh releasetools/test_acpi_pci_prt.sh
ACPI_PRT_SANITIZE=1 sh releasetools/test_acpi_pci_prt.sh
```

The host fixture compiles the actual PCI routing source against real
ACPICA public headers and actual MINIX ACPI IPC structs, mocking only
firmware/OS calls. It includes a real-layout 128-entry 4120-byte table,
direct and linked routes, invalid or truncated records, failed firmware
walks and duplicate keys, allocation cleanup, root and bridge bounds.
The target check independently compiles and partially links the actual
i386 routing-service objects with native MINIX ACPICA headers in UP and
SMP modes. It does not link the whole ACPI service or access an interrupt
controller. Physical ACPI tables and hardware IRQ delivery require separate
Eee PC qualification.
