# Experimental portable HDA metadata

The ASUS Eee PC 1000H may use Intel High Definition Audio with a Realtek
codec; the physical controller and codec IDs are not confirmed. Unlike the
existing audio services, this is a staged, machine-independent metadata
module, not a started or installable audio driver. It does not change the
audio Makefile, service registry, permissions or boot. No PCI/MMIO access,
codec commands, controller reset, DMA/IRQ or playback/capture take place.

An eventual bus/service frontend may supply independently obtained codec
identity, function-group type and widget capability words. This module
only offers CPU-side observations: vendor/product, specification version,
revision, stepping, function group and widget types, advertised channel
count, delay code and named capability flags. Reserved/unknown types remain
distinct from recognized types and vendor-specific widgets. Advertised
capabilities do not establish an operating mode, route, sample rate or
usable sound stream; the actual transport must separately establish how
the values were collected.

Separate format metadata reports the standard advertised frequencies (8 kHz
through 384 kHz), sample widths (8/16/20/24/32 bits) and PCM, Float32, and
AC3 format flags. It uses the actual advertised bits, never silently adds
48 kHz, and preserves the distinction between sample width and memory
container size. It does not infer a supported combination from independent
lists. The caller must obtain the applicable function-group or converter
capability word; actual parent identity, controller limits and usable formats are
future runtime work. The rate mapping is cross-checked against the
[official Intel HDA specification, rev. 1.0a, sections 7.3.4.6–8](https://www.intel.com/content/dam/www/public/us/en/documents/product-specifications/high-definition-audio-specification.pdf)
and the pinned NetBSD hdafg_rate_supported/hdafg_bits_supported routines.
176.4 kHz is reported as 176400 Hz. 384 kHz is an advertised capability,
not a promise that an operating mode is supported.

Pin metadata independently reports static advertised input/output,
headphone drive, presence-detection, impedance sensing, balanced I/O,
EAPD, HDMI, DisplayPort and high-bit-rate flags, plus the raw eight-bit
voltage reference capability field. The pinned `COP_PINCAP_*` definitions
are the reference; these observations do not imply that any connected
device is present, a route exists, a particular VRef is selected or
playback/capture is ready. A zero word is interpreted only as a successfully
obtained advertisement with no listed flags; obtaining and validating a
word remains the future frontend's responsibility.

Reference: pinned NetBSD 11 commit
[654655e59c0a07a220db08a3e12954e2dd33b064](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064),
`sys/dev/hdaudio/hdaudioreg.h` (1.4), `hdaudio.c` (1.18.12.1),
`hdafg.c` (1.32.4.1). Applicable NetBSD and FreeBSD-derived source
notices are retained in hda_metadata.c. This adapts only diagnostic
field interpretation, not the NetBSD kernel or bus APIs.

Run the shared ordinary fixture and actual MINIX-header i386 UP/SMP objects:

```sh
sh releasetools/test_hda_metadata.sh
```

With a separate native amd64 checkout, explicitly verify ELF64 target
objects using the same source and head revision printed by the tool:

```sh
HDA_UBSAN=1 sh releasetools/test_hda_metadata.sh --amd64-tree ../minix-amd64-port
```

Host fixtures and target-header objects are not service linking or
runtime/physical qualification. Native amd64 headers are optional on the
i386 branch; an absent target-header check is explicitly reported, not
treated as a passing native amd64 check.

Further stages require review of actual model IDs, the supported
controller/frontend and MINIX service boundaries, then independently
qualified opt-in device operation. This patch does none of these.

The converter format helper selects the observed audio function-group
advertisement or the converter's own advertisement according to its Format
Override bit (Intel HDA 1.0a, sections 7.3.4.6–8). Only input and output
converters are applicable. If the selected observation is absent, its result
is unknown, not a fallback or union of the two sources. An available zero
advertisement is distinct from an absent observation. This is diagnostic
metadata only; it does not select or configure a stream or access hardware.

The common-format operation intersects two independently obtained PCM and
stream-format advertisements, preserving the existing ascending frequency
and sample-width lists. An unavailable observation is distinct from a
known empty intersection. The result describes common advertised bits,
not a valid joint configuration, topology or enabled stream.

For a valid multi-level amplifier descriptor, `hda_metadata_amp_gain_at`
returns the nominal quarter-decibel gain of one advertised index relative
to the advertised zero-dB position. Out-of-range indices and fixed-gain
metadata return unavailable. This is descriptor arithmetic only, not a
reading or setting of current gain or mute.
