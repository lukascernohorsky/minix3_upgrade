# AMD64 native PC shutdown and reset

This increment provides the remaining native `arch_shutdown` and `reset`
imports and the real CPU pause helper used by their bounded delay.
The core and twenty-member NBMake archive now leave 22 strong relocatable
imports (down from 24; two remain final-link script definitions).

The implementation follows the existing i386 PC reset operations and uses
the native IDT layout for the final reset fallback. It distinguishes requested
halt, powerdown and reset, and treats a panic as a reset as the legacy kernel
does. Terminal halt does not re-enable interrupts. The Bochs/QEMU compatibility
poweroff operation is attempted before halting; full native ACPI poweroff
on physical hardware is not enabled or qualified. The delay uses the native
calibrated CPU frequency when available, otherwise a bounded poll loop.
No host test executes privileged halt, reset or port I/O.

Both 56/120-byte payload configurations passed the actual core and support
archive link, existing initialization/scheduler/diagnostics and ten additional
ordinary mode and PC command ordering controls using inert port callbacks.

Kernel CI #28 for #554 passed the two-profile object and library/service
link stage, but the old isolated QEMU core build failed to compile: PC clock
code included a VM boot-image implementation header whose directory is not
part of that freestanding target. Move the declaration of native clock
calibration into the existing architecture clock interface instead; no VM
header is needed by the PC driver. The existing `--build-core` smoke now
builds the ELF64 payload/loader and PE32+ application locally. Runtime CI
qualification remains separate.

This is not a full kernel link or a reboot/powerdown runtime proof. The
full-link guard remains active. No i386 source behavior or stable branch is
changed.
