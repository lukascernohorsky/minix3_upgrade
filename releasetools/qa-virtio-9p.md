# i386 VirtIO 9P multi-block read-only qualification / 9P víceblokové čtení

The existing 9P service supports ordinary read operations but does not have
a VM cache grant or an explicit PEEK callback. The libfsdriver default for
device-less filesystems advertises emulated PEEK; that can select a mapped
I/O path for ordinary programs such as cmp. Apply the existing
`FSDRIVER_NO_EMULATED_PEEK` policy to 9P only: the read-only export remains
unchanged, direct PEEK is rejected, and programs use buffered I/O instead.
No VM/cache or PCI authority is added.

The private QEMU fixture supplies a 12,600-byte deterministic regular file
(300 lines of 42 bytes), a small file and a deliberately refused symlink.
Both mount cycles require small read, exact copied size, exact cmp, failed
write/link access, repeat cmp, unmount and cleanup. The host checks the
unchanged complete file set, exact bytes and symlink target. The fresh
`[minix-virtio-9p-fresh]` develop marker uses a new production i386 image,
existing legacy/modern device lanes and ordinary receipt gate. No existing
qualification is disabled. Local service host tests use the actual callbacks
and a negotiated message size of 4096 bytes, verifying four bounded reads,
short final read, EOF and no PEEK RPC.

## Česky

9P nepoužívá opravnění VM cache ani vlastní PEEK callback. Výchozí emulovaný
PEEK proto není pro tento devless filesystem správný. Stávající příznak
`FSDRIVER_NO_EMULATED_PEEK` vypíná pouze automatickou emulaci, zachovává
běžné čtení a odmítnutí PEEK; žádné nové oprávnění se nepřidává.

Soukromý QEMU test kontroluje dvě připojení exportu pouze pro čtení, přesný
obsah souboru 12 600 bajtů a jeho kopie, odmítnutí zápisu a přístupu přes
symbolický odkaz, opakované cmp, odpojení a nezměněný hostitelský export.
Značka `[minix-virtio-9p-fresh]` vyžaduje čerstvý i386 obraz a oba
stávající transporty legacy/modern. Hostitelský test není skutečným QEMU
během; neprokazuje aktivaci fyzického zařízení.
