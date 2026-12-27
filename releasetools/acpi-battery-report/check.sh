#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
actual=$("$report" drain) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: drain
Capacity/rate units: mAh/mA
Reported flow: discharging
Historical last-full capacity: 4400
Remaining capacity: 3300
Reported present rate: 850
Reported voltage (mV): 11200
Reported critical state: no
Remaining/full (%): 75
Nominal discharge (s): 13976
Nominal charge to historical full (s): unknown
Historical full/design (%): 84
Present-power magnitude (uW): 9520000
Synthetic scalar metadata only; not measured hardware state or power policy.' ]
actual=$("$report" charge) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: charge
Capacity/rate units: mWh/mW
Reported flow: charging
Historical last-full capacity: 50000
Remaining capacity: 40000
Reported present rate: 12000
Reported voltage (mV): 11200
Reported critical state: no
Remaining/full (%): 80
Nominal discharge (s): unknown
Nominal charge to historical full (s): 3000
Historical full/design (%): 80
Present-power magnitude (uW): 12000000
Synthetic scalar metadata only; not measured hardware state or power policy.' ]
actual=$("$report" unknown) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: unknown
Capacity/rate units: unknown
Reported flow: unknown
Historical last-full capacity: unknown
Remaining capacity: unknown
Reported present rate: unknown
Reported voltage (mV): 11200
Reported critical state: unknown
Remaining/full (%): unknown
Nominal discharge (s): unknown
Nominal charge to historical full (s): unknown
Historical full/design (%): unknown
Present-power magnitude (uW): unknown
Synthetic scalar metadata only; not measured hardware state or power policy.' ]
actual=$("$report" pair) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: pair
Pack A capacity/rate units: mWh/mW
Pack A historical last-full capacity: 50000
Pack A remaining capacity: 40000
Pack A remaining/full (%): 80
Pack B capacity/rate units: mWh/mW
Pack B historical last-full capacity: 20000
Pack B remaining capacity: 5000
Pack B remaining/full (%): 25
Combined historical last-full energy (mWh): 70000
Combined remaining energy (mWh): 45000
Energy-weighted remaining/full (%): 64
Combined observed discharge rate (mW): unknown
Nominal aggregate discharge (s): unknown
Synthetic independent pack snapshots only; not measured hardware, runtime or power policy.' ]
actual=$("$report" pair-draining) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: pair-draining
Pack A capacity/rate units: mWh/mW
Pack A historical last-full capacity: 50000
Pack A remaining capacity: 40000
Pack A remaining/full (%): 80
Pack B capacity/rate units: mWh/mW
Pack B historical last-full capacity: 20000
Pack B remaining capacity: 5000
Pack B remaining/full (%): 25
Combined historical last-full energy (mWh): 70000
Combined remaining energy (mWh): 45000
Energy-weighted remaining/full (%): 64
Combined observed discharge rate (mW): 15000
Nominal aggregate discharge (s): 10800
Synthetic independent pack snapshots only; not measured hardware, runtime or power policy.' ]
actual=$("$report" pair-mixed) || exit "$?"
[ "$actual" = 'Illustrative ACPI battery profile: pair-mixed
Pack A capacity/rate units: mWh/mW
Pack A historical last-full capacity: 50000
Pack A remaining capacity: 40000
Pack A remaining/full (%): 80
Pack B capacity/rate units: mAh/mA
Pack B historical last-full capacity: 4400
Pack B remaining capacity: 3300
Pack B remaining/full (%): 75
Combined historical last-full energy (mWh): unknown
Combined remaining energy (mWh): unknown
Energy-weighted remaining/full (%): unknown
Combined observed discharge rate (mW): unknown
Nominal aggregate discharge (s): unknown
Synthetic independent pack snapshots only; not measured hardware, runtime or power policy.' ]
actual=$("$report" --help) || exit "$?"
[ "$actual" = 'Usage: acpi-battery-report drain|charge|unknown|pair|pair-mixed|pair-draining' ]
if "$report" other >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
if "$report" drain extra >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
echo 'ACPI offline battery report CLI passed'
