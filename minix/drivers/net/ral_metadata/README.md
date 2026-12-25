# Experimental Ralink RT2860-family identification

The ASUS Eee PC 1000H may have a Ralink RT2790/RT2860 wireless controller.
The physical PCI ID and actual ASIC and radio identities have not been
confirmed. These machine-independent CPU-only helpers provide diagnostic
metadata, not a WLAN service or a supported device match.

The small product table covers four early native Ralink product labels
(RT2760, RT2790, RT2860 and RT2890) and seven Edimax RT2860 aliases. Other
vendors and later product families remain unclassified in this stage,
even where a NetBSD driver lists them. A PCI product label is distinct
from the actual silicon. A second helper separates the upper/lower
16-bit MAC version and revision fields of an independently obtained word;
it does not read hardware or assert that the word proves actual identity.

A third independent lookup describes the four early RF reference labels
RT2820, RT2850, RT2720 and RT2750, with their nominal chain counts and
single/dual-band model hints. It accepts a previously obtained RF code
separately from PCI and MAC observations. Unknown or later-generation
codes retain their raw value but have unspecified model hints. These
are reference-model attributes, not measured board chain counts,
regulatory/channel capabilities or actual operating settings. No radio
control is present.

Reference: pinned [NetBSD 11 source](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064),
`sys/dev/pci/if_ral_pci.c` (1.26), `sys/dev/ic/rt2860.c` (1.36), and
`sys/dev/ic/rt2860reg.h` (1.7).
The copyright and ISC-style notices from those source files are retained.
The numerical PCI vendor/product IDs are independently transcribed factual
identifiers checked against `sys/dev/pci/pcidevs` (1.1527.2.4); the database
itself is not imported. The NetBSD bus, firmware and network-stack APIs
are not ported by this module.

No PCI/MMIO/port I/O, IRQ, DMA, firmware load, radio configuration,
network traffic, service registration, auto-start, or build wiring is
introduced. A future qualified frontend and wireless-stack integration
remain necessary.

Ordinary host fixture and real MINIX-header i386 objects, UP/SMP:

```sh
sh releasetools/test_ral_metadata.sh
```

With a separate native amd64 header checkout, check the same source
for real ELF64 target objects alongside the ELF32 checks:

```sh
RAL_UBSAN=1 sh releasetools/test_ral_metadata.sh --amd64-tree ../minix-amd64-port
```

The exact amd64 header revision is printed; native headers absent on i386
are explicitly reported. Neither host fixtures nor target objects qualify
a native wireless interface, firmware, physical hardware or guest runtime.

The separate [offline report](../../../../releasetools/ral-metadata-report/README.md)
displays four fixed synthetic identity profiles, including examples with
missing or unknown observations; it does not inspect a live interface.
