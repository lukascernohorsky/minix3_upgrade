# USB 2.0 configuration power metadata report

This optional developer-only command illustrates the ordinary USB 2.0
configuration descriptor's bmAttributes and bMaxPower fields:

```sh
make -C releasetools/usb2-power-report check
releasetools/usb2-power-report/usb2-power-report composite
```

Four synthetic descriptor profiles cover a keyboard (50 mA with remote
wakeup support), self-powered hub (0 mA), mass storage (500 mA), and a
self-powered composite device still requiring up to 50 mA from the bus.
The core preserves that latter distinction rather than assuming
self-powered always implies zero bus current.

These are declared metadata, not evidence that a device is attached,
that remote wakeup is enabled, that the declared current is actually
drawn, or that a hub can supply the requested current. No hardware,
device configuration, or power-state decisions are involved.
