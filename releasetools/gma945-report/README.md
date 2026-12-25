# Offline GMA 945 display metadata

Use `make check` to build and verify three illustrative profiles, or
`./gma945-report eee-xrgb8888` to inspect one. These are synthetic inputs
to the existing portable identity, pixel-layout and geometry helpers.
The PCI identity and display geometry do not claim measured Eee PC
hardware, memory ordering or mode support. No hardware is opened.

Each fixed profile also shows a centered illustrative 320 x 240 region's
pixel bytes, row bytes and half-open byte extent. Intermediate row gaps
are included in the extent, not the pixel byte count. No pixels or
framebuffer memory are accessed.
