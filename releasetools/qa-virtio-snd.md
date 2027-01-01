# i386 VirtIO Sound guest qualification / Kvalifikace VirtIO Sound

Opt-in workflow (manual or explicit `[minix-virtio-snd]` on develop): `MINIX i386 VirtIO Sound guest qualification`.
It reuses the exactly identified, successful i386 CI #156 image and checks its
artifact identity and published digest, then raw checksum before and after the disposable modern PCI HDD snapshot. The
workflow refuses a missing or unqualified image. Debian 13 provides a
separate QEMU >= 9.2; the ordinary main CI QEMU remains unchanged.

The test uses the QEMU timer-based `none` audio backend (no host microphone,
sound device, or network). The guest creates a nonce-named temporary
character node for existing audio major 13, minor 0, without replacing
`/dev/audio`. It transfers two 3840-byte PCM periods per direction, verifies
exact 7680-byte silent capture against a reference, stops the service, and
repeats after restart. The guest must announce both PCM directions twice and
remove its temporary files and node.

QEMU 8.2.2 reports only the 4-byte status in the used length for PCM_INFO,
despite writing the payload. QEMU 9.2 reports status plus payload size.
The guest's existing complete-response check is retained. See upstream
[8.2.2 source](https://github.com/qemu/qemu/blob/v8.2.2/hw/audio/virtio-snd.c)
and [9.2.0 source](https://github.com/qemu/qemu/blob/v9.2.0/hw/audio/virtio-snd.c).
The fixture does not establish real audio quality, a physical microphone,
physical hardware, or new features such as mixer/event support.

## Česky

Pouze výslovně spuštěný test (ručně nebo značkou `[minix-virtio-snd]` v develop) přesně ověřeného obrazu i386 CI #156 na samostatném
QEMU v Debianu 13 (minimálně QEMU 9.2). Hlavní CI ani oprávnění ovladače se
nemění. Starší QEMU 8.2.2 při PCM_INFO vykazuje pouze délku 4 bajtů; kontrolu
úplné odpovědi v MINIXu neoslabujeme. Časovaný backend `none` nepoužívá
skutečný mikrofon, zvukovou kartu ani síť. Dva cykly přehrávání a záznamu
ticha po 7680 bajtech, přesné porovnání, restart služby a úklid dočasných
souborů/uzlu jsou podmínkami úspěchu. Test modelu ani hostitelský test
neznamená úspěch skutečného QEMU hosta.
