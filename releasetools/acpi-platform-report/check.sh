#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
[ "$("$report" desk)" = 'Illustrative ACPI platform profile: desk
Reported adapter: online
Reported lid: open
Reported absolute temperature (tenths K): 3000
Converted temperature (C): 26.85
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
[ "$("$report" closed)" = 'Illustrative ACPI platform profile: closed
Reported adapter: offline
Reported lid: closed
Reported absolute temperature (tenths K): 2731
Converted temperature (C): -0.05
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
[ "$("$report" unknown)" = 'Illustrative ACPI platform profile: unknown
Reported adapter: unknown
Reported lid: unknown
Reported absolute temperature (tenths K): unknown
Converted temperature (C): unknown
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
[ "$("$report" --help)" = 'Usage: acpi-platform-report desk|closed|unknown [--change|--rate]' ]
if "$report" other >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
if "$report" desk extra >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
[ "$("$report" desk --change | grep "Temperature change")" = "Temperature change (C): 1.5" ]
[ "$("$report" closed --change | grep "Temperature change")" = "Temperature change (C): -0.9" ]
[ "$("$report" unknown --change | grep "Temperature change")" = "Temperature change (C): unknown" ]
[ "$("$report" desk --rate | grep "Average temperature change")" = "Average temperature change (hundredths C/min, illustrative 30 s): 300" ]
[ "$("$report" closed --rate | grep "Average temperature change")" = "Average temperature change (hundredths C/min, illustrative 30 s): -180" ]
[ "$("$report" unknown --rate | grep "Average temperature change")" = "Average temperature change (hundredths C/min, illustrative 30 s): unknown" ]
echo 'ACPI offline platform report CLI passed'
