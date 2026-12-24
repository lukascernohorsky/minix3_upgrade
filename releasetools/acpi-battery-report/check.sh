#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
[ "$("$report" drain)" = 'Illustrative ACPI battery profile: drain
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
[ "$("$report" charge)" = 'Illustrative ACPI battery profile: charge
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
[ "$("$report" unknown)" = 'Illustrative ACPI battery profile: unknown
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
[ "$("$report" --help)" = 'Usage: acpi-battery-report drain|charge|unknown' ]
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
