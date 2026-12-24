# Offline ACPI battery report

This optional developer tool calls the existing portable battery metadata
helpers on three fixed illustrative scalar snapshots. It does not read
files, firmware, devices, physical battery state, or accept numeric
observations. It does not control charging and is not installed with MINIX.

```sh
make -C releasetools/acpi-battery-report
releasetools/acpi-battery-report/acpi-battery-report drain
releasetools/acpi-battery-report/acpi-battery-report charge
releasetools/acpi-battery-report/acpi-battery-report unknown
make -C releasetools/acpi-battery-report check
make -C releasetools/acpi-battery-report clean
```

The report shows same-unit capacity and rate, flow, remaining/full,
nominal charge/discharge estimates, historical full/design ratio and
present-power magnitude. Known zero differs from unknown. These are
illustrative estimates, not measured battery life or decisions about
charging. See [battery metadata](../../minix/drivers/power/acpi/BATTERY-METADATA.md).
