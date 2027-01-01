# i386 VirtIO GPU guest qualification / Kvalifikace VirtIO GPU

Opt-in workflow `MINIX i386 VirtIO GPU guest qualification` (manual dispatch,
or a develop push with `[minix-virtio-gpu]` and a matching test-path change)
reuses exactly
i386 CI #156, run 53143322791, SHA 2902ed9cc471abb26228d5dae98abf152d35119f,
artifact 18405028850. It checks the artifact identity/digest and verifies the
original raw HDD image before and after the disposable modern PCI snapshot.
The isolated Debian 13 job uses QEMU TCG with no network or physical GPU.

In the guest, the fixture refuses an active /dev/fb0, creates its own
nonce-named character node at existing framebuffer major 19/minor 0 and
mode 0600, and starts the existing VirtIO GPU service. It writes exactly
4096 bytes (1024 RGB pixels in BGRX layout), reads and compares those bytes,
then uses the private QMP console's documented
[screendump](https://www.qemu.org/docs/master/interop/qemu-qmp-ref.html)
for the sole virtual GPU head 0 (VGA disabled, max_outputs=1, requested 1024x768). QEMU's PCI
proxy ID is not the internal console device ID; the primary display is the
one and only private scanout. The bounded P6 parser verifies the exact
1024 red pixels and black remainder, then repeats with green after service
restart. The original guest node and driver authorizations remain unchanged.
The receipt requires both guest comparisons, both real scanout captures,
both service starts and cleanup. The PPMs are diagnostics.

This scope does not establish modesetting, display hotplug, hardware GPU
activation, 3D, cursor acceleration, or physical display support. It does
not change the existing generic VirtIO config write restriction. The
existing C guest probe remains available for separate mode-setting work.

## Česky

Volitelná kvalifikace (ruční spuštění nebo push do develop se značkou
`[minix-virtio-gpu]` a změnou testovacího souboru) přesného obrazu CI #156 na soukromém QEMU
bez sítě a fyzické grafické karty. Před a po testu se ověří hash původního
obrazu. Test vytvoří jen vlastní dočasný uzel, ověří zápis/čtení 4096 B,
porovná přesně 1024 červených pixelů a černý zbytek pomocí privátního QMP
snímku scanoutu. Po restartu ovladače opakuje totéž se zelenými pixely.
Vyžaduje obě porovnání v hostovaném systému, oba skutečné QEMU snímky,
restart a úklid. Lokální model není skutečný QEMU test. Režimy zobrazení,
hotplug, 3D a fyzický hardware zatím nejsou kvalifikovány.
