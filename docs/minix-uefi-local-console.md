# Experimental x86 UEFI USB display console

The existing serial installer image remains the CI reference. The optional
`MINIX_EFI_CONSOLE=display` build produces a separate USB image and refreshes
the embedded installed-system ESP to use the same console profile. The native
loader passes a bounded EFI GOP framebuffer to the MINIX user-space TTY,
which draws an 80-by-25 console without relying on VGA text mode. The MINIX
kernel, Multiboot entry and legacy BIOS configuration keep their interfaces.
This profile uses the existing PC (i8042/PS/2) keyboard driver. It does not
provide an x86 USB HID driver, and QEMU keyboard input does not establish
whether a particular laptop's built-in keyboard is supported.

Only linear, page-aligned, 32-bit RGB/BGR scanout below 4 GiB is supported.
When firmware has no compatible framebuffer, the display profile falls back
to the existing serial console. A blank screen alone does not establish
whether MINIX started. Secure Boot and physical hardware are not verified
by the OVMF test.

CI first completes the existing serial USB-to-SATA install and a fresh SATA
boot. The display test then boots the separate image through USB mass storage,
looks for a MINIX login or root prompt in QEMU screenshots, and types `id`
using QEMU keyboard events. It tests a fresh SATA-only boot with the exact
display ESP embedded in the USB installer substituted on the disposable
previously installed SATA disk. No serial output can pass either display test.
