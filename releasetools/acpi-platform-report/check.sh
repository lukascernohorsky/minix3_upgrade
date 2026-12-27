#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
actual=$("$report" desk) || exit "$?"
[ "$actual" = 'Illustrative ACPI platform profile: desk
Reported adapter: online
Reported lid: open
Reported absolute temperature (tenths K): 3000
Converted temperature (C): 26.85
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
actual=$("$report" closed) || exit "$?"
[ "$actual" = 'Illustrative ACPI platform profile: closed
Reported adapter: offline
Reported lid: closed
Reported absolute temperature (tenths K): 2731
Converted temperature (C): -0.05
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
actual=$("$report" unknown) || exit "$?"
[ "$actual" = 'Illustrative ACPI platform profile: unknown
Reported adapter: unknown
Reported lid: unknown
Reported absolute temperature (tenths K): unknown
Converted temperature (C): unknown
Synthetic scalar metadata only; not measured hardware state or power/thermal policy.' ]
actual=$("$report" --help) || exit "$?"
[ "$actual" = 'Usage: acpi-platform-report desk|closed|unknown [--change|--rate]' ]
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
actual=$("$report" desk --change) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Temperature change") || exit "$?"
[ "$filtered" = "Temperature change (C): 1.5" ]
actual=$("$report" closed --change) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Temperature change") || exit "$?"
[ "$filtered" = "Temperature change (C): -0.9" ]
actual=$("$report" unknown --change) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Temperature change") || exit "$?"
[ "$filtered" = "Temperature change (C): unknown" ]
actual=$("$report" desk --rate) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Average temperature change") || exit "$?"
[ "$filtered" = "Average temperature change (hundredths C/min, illustrative 30 s): 300" ]
actual=$("$report" closed --rate) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Average temperature change") || exit "$?"
[ "$filtered" = "Average temperature change (hundredths C/min, illustrative 30 s): -180" ]
actual=$("$report" unknown --rate) || exit "$?"
filtered=$(printf '%s\n' "$actual" | grep "Average temperature change") || exit "$?"
[ "$filtered" = "Average temperature change (hundredths C/min, illustrative 30 s): unknown" ]
echo 'ACPI offline platform report CLI passed'
