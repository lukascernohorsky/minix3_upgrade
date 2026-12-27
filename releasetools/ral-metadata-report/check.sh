#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
actual=$("$report" eee-example) || exit "$?"
[ "$actual" = 'Illustrative profile: eee-example
PCI label: 1814:0781 Ralink RT2790
MAC version: 2860; revision: 0100
RF code: 1; reference: RT2820; nominal band: single-band
Nominal chains: TX 2, RX 3
Synthetic identity metadata only; not measured hardware or operating capabilities.' ]
actual=$("$report" edimax-example) || exit "$?"
[ "$actual" = 'Illustrative profile: edimax-example
PCI label: 1432:7708 Edimax RT2860
MAC version: 2860; revision: 0200
RF code: 2; reference: RT2850; nominal band: dual-band
Nominal chains: TX 2, RX 3
Synthetic identity metadata only; not measured hardware or operating capabilities.' ]
actual=$("$report" pci-only) || exit "$?"
[ "$actual" = 'Illustrative profile: pci-only
PCI label: 1814:0601 Ralink RT2860
MAC: unavailable
RF: unavailable
Synthetic identity metadata only; not measured hardware or operating capabilities.' ]
actual=$("$report" unclassified) || exit "$?"
[ "$actual" = 'Illustrative profile: unclassified
PCI label: 1814:3090 unknown unknown
MAC version: 3090; revision: 0100
RF code: 5; reference: unknown; nominal band: unspecified
Nominal chains: unknown
Synthetic identity metadata only; not measured hardware or operating capabilities.' ]
actual=$("$report" --help) || exit "$?"
[ "$actual" = 'Usage: ral-metadata-report eee-example|edimax-example|pci-only|unclassified' ]
if "$report" other >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
if "$report" eee-example extra >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
echo 'Ralink offline identity report CLI passed'
