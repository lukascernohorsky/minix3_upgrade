# Experimental portable ACPI adapter and lid status metadata

This is a machine-independent CPU-only diagnostic module for future Eee PC
power-related observations. Its input consists only of independently
supplied scalar values and their availability; it neither evaluates AML
nor detects physical devices.

A supplied, available power-source observation is normalized to online
or offline only for the two defined values. Other values or observations
with unavailable status remain unknown. A supplied available lid
observation is closed for zero and open for nonzero. An unavailable lid
observation remains unknown, even if its numeric storage contains zero.
The observations are independent. Adapter offline does not necessarily
mean that the adapter is unplugged, nor does adapter online establish
battery charging. Lid closed does not request suspend, a display change
or any other system behavior.

Independent implementation follows the factual scalar return definitions
in [ACPI specification 6.5 chapter 9](https://uefi.org/specs/ACPI/6.5/09_ACPI_Defined_Devices_and_Device_Specific_Objects.html)
and [chapter 10](https://uefi.org/specs/ACPI/6.5/10_Power_Source_and_Power_Meter_Devices.html).
Pinned [NetBSD 11 acpi_acad.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/acpi/acpi_acad.c)
(1.52) and [acpi_lid.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/acpi/acpi_lid.c)
(1.45) were cross-checks only, with their original
[reference notices](POWER-STATUS-NOTICES.md) reproduced separately.
No upstream implementation code is transplanted.

No ACPI namespace probe, AML evaluation, hardware/port access, IRQ/DMA,
service registration, power management, charging, suspend, or startup
configuration is introduced. Actual Eee firmware, observations and service
runtime remain unqualified.

Ordinary host fixture and real MINIX-header i386 objects, UP/SMP:

```sh
sh releasetools/test_acpi_power_status_metadata.sh
```

With a separate native amd64 header checkout, qualify the common source
for real ELF64 target objects alongside ELF32:

```sh
ACPI_POWER_STATUS_UBSAN=1 sh releasetools/test_acpi_power_status_metadata.sh --amd64-tree ../minix-amd64-port
```

The exact amd64 header revision is printed; missing native headers are
explicitly reported. Host tests and target objects are not service
linking, guest runtime or physical lid/adapter qualification.

The [offline ACPI platform report](../../../../releasetools/acpi-platform-report/README.md)
shows fixed illustrative observations without hardware access.
