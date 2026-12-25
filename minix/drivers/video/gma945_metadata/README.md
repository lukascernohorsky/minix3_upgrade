# Experimental Intel 945 graphics identity metadata

The ASUS Eee PC 1000H may use Intel 945GSE/GM-class integrated graphics
marketed as GMA 950. The physical PCI function IDs and board are not yet
confirmed. This machine-independent CPU-only lookup describes already
supplied vendor, product and PCI base-class numbers. It neither probes a
device nor registers a graphics service.

The reference table covers Intel 945G, 945GM and 945GME display IDs.
For display-class entries it reports the upstream i915 generation 3
classification, not usable graphics capabilities. The additional 945GM
product label for 0x27a6 is present in the reference PCI database but not
in the pinned i915 945 attachment list, and is reported as label-only.
An unknown ID is not classified as unsupported by every possible driver.
The lookup does not confirm the exact chipset or establish display modes,
framebuffer, acceleration, outputs or graphics memory.

The separate descriptive linear geometry helper calculates row, visible
pixel and padded storage sizes for supplied 16/32-bit packed pixel
dimensions and stride. For example, 1024 x 600 at 32 bits and stride
4096 describes 2457600 bytes. This is arithmetic only: it does not
establish hardware alignment, channel order, mode legality or scanout.
The separate explicit RGB565 and XRGB8888 pixel-layout descriptions
describe color shifts and masks in a logical unsigned pixel word.
Neither pixel layout is inferred from geometry alone, nor specifies
memory byte order, alpha blending or actual scanout support.

Pinned [NetBSD 11 source](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064),
`sys/external/bsd/drm2/dist/include/drm/i915_pciids.h` (1.4) and
`sys/external/bsd/drm2/dist/drm/i915/i915_pci.c` (1.5) provide the
static product and generation reference. Applicable Intel permissive
notices are retained in gma945_metadata.c. The additional factual
product ID was cross-checked against `sys/dev/pci/pcidevs` (1.1527.2.4);
the PCI database is not imported. No NetBSD/Linux DRM implementation is
transplanted.

No actual PCI/MMIO/PIO operations, framebuffer memory access, GPU
execution, register configuration, IRQ, DMA, service registration,
build wiring or boot changes are present.

Ordinary host fixture and real MINIX-header i386 objects, UP/SMP:

```sh
sh releasetools/test_gma945_metadata.sh
```

With a separate native amd64 header checkout, qualify the same common
source for ELF64 target objects alongside ELF32:

```sh
GMA945_UBSAN=1 sh releasetools/test_gma945_metadata.sh --amd64-tree ../minix-amd64-port
```

The exact amd64 header revision is printed, and missing native headers
on i386 are explicitly reported. Neither host fixtures nor target objects
qualify a framebuffer, an operating GPU, real hardware or guest runtime.

The portable `gma945_pack_rgb` helper converts three 8-bit RGB components to
the selected logical pixel word; RGB565 rounds to the nearest representable
component, and XRGB8888 preserves components exactly with an unused zero
byte. This describes a color only; it does not assert storage byte order,
write a framebuffer or select a graphics mode.

The inverse helper `gma945_unpack_rgb` expands each logical component to
the nearest 8-bit value, ignoring bits outside the color masks. Every
RGB565 word can be unpacked and re-packed without changing its logical
16-bit value; XRGB8888's three color components are exact. No framebuffer
access or memory byte-order inference is performed.

The separate `gma945_linear_region` helper describes the row size, pixel
byte count and half-open byte extent of a rectangular subset of a
synthetic linear surface. The rectangle must fit the supplied geometry
and the surface must have valid dimensions and stride. The extent
includes intermediate row gaps, but excludes final-row trailing padding;
it is not a contiguous pixel byte count. These quantities are expressed
as 64-bit arithmetic on either CPU data model, and are not memory
addresses or authorization to allocate, map or access a framebuffer.
