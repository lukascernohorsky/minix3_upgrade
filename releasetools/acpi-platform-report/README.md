# Offline ACPI platform report

This optional developer tool calls the existing common power-status
and thermal metadata helpers for three fixed illustrative scalar
snapshots. It reads no devices, firmware, AML, hardware or files and
does not control power or temperature. It is not installed with MINIX.

```sh
make -C releasetools/acpi-platform-report
releasetools/acpi-platform-report/acpi-platform-report desk
releasetools/acpi-platform-report/acpi-platform-report closed
releasetools/acpi-platform-report/acpi-platform-report unknown
make -C releasetools/acpi-platform-report check
make -C releasetools/acpi-platform-report clean
```

The temperature display uses exact conversion of supplied scalar units,
not added sensor precision. Unknown or relative observations do not
establish an absolute temperature. Neither adapter nor lid state implies
battery presence, sleep, charging, or thermal policy.
See the [power status](../../minix/drivers/power/acpi/POWER-STATUS-METADATA.md)
and [thermal](../../minix/drivers/power/acpi/THERMAL-METADATA.md) notes.

Optional `--change` after the profile displays the signed temperature
difference between two synthetic absolute observations, or unknown if
either observation lacks that basis. No trip comparison, measured trend
or control action is performed.

Optional `--rate` uses the same fixed illustrative pair and an explicit
30-second interval to display average hundredths of Celsius per minute.
It does not measure a sensor, extrapolate a trend or control temperature.
