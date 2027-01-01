# VirtIO-FS: read qualification and mapping capability

CI #153 (0a68bac5) mounted the private read-only VirtIO-FS export with
FUSE 7.31 and completed directory metadata and ordinary small-file reads.
The mandatory multi-block cmp then failed in the guest with an unhandled
VM page fault. The host export remained unchanged. Source review showed
that libfsdriver advertises RES_HASPEEK automatically for device-less file
systems, even when the file system lacks a supported cache-page publication
path. The exact failing VM callback was not independently traced.

VirtIO-FS now explicitly declines the built-in PEEK emulation. The VFS
mapping request must be rejected before creating a mapping; cmp can use its
normal ordinary-read fallback and must still prove equality of every block.
Explicit PEEK callbacks and the existing default behavior of other file
systems are unchanged. No VM cache permission is granted; no IPC ABI,
read-only restriction, or host export policy changes. VirtIO 9P may warrant
a separate equivalent audit, but no claim is made about its guest mmap.

The exact READSUPER/PEEK/READ dispatcher fixture passes with the ordinary
host compiler and UBSan, including opt-out, legacy default, block backing,
and explicit callbacks. Original READSUPER fails the opt-out assertion.
The real VirtIO-FS service fixture and its i386 UP/SMP and AMD64 IPC56/120
ELF objects also pass. Fresh guest CI is required to prove the full
multi-block read, unmount, repeat and release readiness.

## Česky

CI #153 skutečně připojila VirtIO-FS jen pro čtení, vyjednala FUSE 7.31
a přečetla malé soubory. Při větším porovnání cmp se však zhroutil kvůli
neobslouženému výpadku stránky. Knihovna dosud inzerovala emulované PEEK
i u souborového systému bez podporované cesty publikace VM cache.
VirtIO-FS nyní tuto nepodporovanou funkci výslovně neoznamuje. Ostatní
systémy zachovávají původní výchozí režim a explicitní callbacky.
Nerozšiřujeme oprávnění VM. Test všech bloků cmp se nemění.
Lokální testy skutečného dispatch a sestavení obou architektur prošly;
plnou funkčnost musí potvrdit nový běh QEMU.
