# Offline USB2 camera metadata report

Run `make check` in this directory. The optional developer tool prints
fixed illustrative YUY2, NV12 and MJPEG descriptor summaries using the
USB2 class core. Frame intervals are in units of 100 ns.
No attached camera, device node, stream, image input or measured rate is
used. This tool is not an installed MINIX command or a streaming driver.

An optional positive decimal interval in 100-ns units asks whether that
interval is advertised by the selected synthetic descriptor, e.g.
`./usb2-camera-report mjpeg 500000` reports no for this stepped range.
This does not configure or negotiate a streaming mode.
