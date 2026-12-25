# Experimental portable ACPI temperature metadata

This is a machine-independent CPU-only diagnostic conversion for future
thermal-zone observations, including possible Eee PC sensors. The caller
must independently obtain the scalar, establish availability, and establish
whether it has an absolute or relative temperature basis. The module
performs no ACPI namespace probe, sensor acquisition, AML evaluation,
temperature-trip comparison, fan operation, throttling, IRQ, DMA, power
or suspend action, service registration or hardware access.

A known absolute temperature in tenths of Kelvin is represented as its raw
tenths of Kelvin and signed hundredths of Celsius using the exact unit
offset (273.15 K). Thus 300.0 K maps to 26.85 degrees Celsius, without
claiming that the sensor measures hundredths of a degree. Negative
Celsius values remain signed. The relative-temperature basis cannot be
converted by this helper: no relative zero or thermal trip information
is inferred. Unknown basis, unavailable observations, the legacy
0xffffffff invalid scalar and values outside the staged raw 32-bit
range have an explicit unknown result. That result is not a measured zero
or inferred safe temperature.

Two comparable absolute observations can additionally be summarized as a
signed change in tenths of Celsius (later minus earlier), where identical
observations produce a known zero and unavailable or relative values
produce unknown. This is purely descriptive and does not infer a rate,
threshold or hardware policy.

Independent implementation follows the factual absolute/relative and
unit definitions in [ACPI specification 6.5 chapter 11](https://uefi.org/specs/ACPI/6.5/11_Thermal_Management.html).
The pinned
[NetBSD 11 acpi_tz.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/acpi/acpi_tz.c)
(revision 1.91) is a reference cross-check; its original
[notice](THERMAL-NOTICES.md) is reproduced separately. This module does
not import NetBSD implementation or its environmental sensor rounding
policy. The legacy invalid scalar is reserved conservatively for this
staged diagnostic, not asserted to be universal ACPI firmware behavior.

Ordinary host fixture and real MINIX-header i386 objects, UP/SMP:

```sh
sh releasetools/test_acpi_thermal_metadata.sh
```

With a separate native amd64 header checkout, qualify the common source
for real ELF64 target objects alongside ELF32:

```sh
ACPI_THERMAL_UBSAN=1 sh releasetools/test_acpi_thermal_metadata.sh --amd64-tree ../minix-amd64-port
```

The exact amd64 header revision is printed; missing native headers are
explicitly reported. Host tests and target objects do not establish
physical sensor accuracy, guest service runtime or thermal control.

The [offline ACPI platform report](../../../../releasetools/acpi-platform-report/README.md)
shows fixed illustrative observations without hardware access.

A separate average-rate helper requires a caller-supplied nonzero interval
in seconds and comparable absolute observations from the same source.
It returns signed hundredths of Celsius per minute, truncated toward zero.
It estimates only the supplied pair's average and is not extrapolation,
physical precision or thermal policy.
