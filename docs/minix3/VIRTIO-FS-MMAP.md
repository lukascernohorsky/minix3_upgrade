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

## CI #154: ordinary read now reports I/O failure

The exact i386 guest mounted FUSE 7.31 and read ordinary small files. The
mandatory multi-block comparison no longer page-faults; it now reports
`Input/output error` for the export. This does not yet identify whether
metadata, open, transport read, or copyout failed. No driver protocol or
permission change is justified by that evidence alone.

The next qualification retains every original exact comparison and adds
metadata and an ordinary `cat` to a new private guest copy, verifying its
actual byte count before cleanup. The service logs fixed failure stages
and sizes, never payloads; the private host daemon provides debug receipts.
The real service fixture checks the 12,600-byte reference, repeated 4 KiB
reads, a short read and continuation, EOF, exact data and release. Ordinary
and UBSan local runs and all four real target ELF variants passed; Python
receipt/fixture tests 5/5 passed. Real QEMU remains the acceptance gate.

Česky: CI #154 již při porovnání velkého souboru nespadla, ale ohlásila
chybu I/O. Předchozí malé soubory fungují; konkrétní příčina není zatím
prokázaná. Zachováváme původní cmp a doplňujeme přesnou diagnostiku
metadat, čtení/kopie a velikostí bez obsahu. Lokální reálný service test
12 600 bajtů včetně krátkého čtení a EOF prošel běžně i pod UBSan, všechny
čtyři ELF varianty obou architektur a Python 5/5 také. QEMU musí ověřit
skutečný problém; oprávnění, režim pouze ke čtení ani ABI se nemění.

## CI #155: bounded read response

The native guest read requested 4,096 bytes and received a 12,600-byte
payload. The driver correctly refused it. virtiofsd 1.10.0's descriptor
consumer can pass the whole final writable slice to its readv path; see
`src/descriptor_utils.rs` (`DescriptorChainConsumer::consume` and
`Writer::write_from_at`). A read request now offers precisely the FUSE
output header plus the requested payload. The driver still checks actual
completion length, header length, identity and errors; ordinary metadata,
read-only export policy and no-reply completions remain unchanged.

The local production service fixture completed the ordinary 12,600-byte
file through repeated bounded reads, including short reads and EOF, both
normally and under UBSan. All four native object variants (i386 UP/SMP,
AMD64 IPC56/120) compiled in both runs. The existing actual QEMU copy,
byte-count and exact comparisons remain required.

Česky: CI #155 prokázala, že požadavek na 4 096 bajtů obdržel 12 600 bajtů.
VirtIO-FS proto nyní nabízí pouze požadovanou velikost dat a hlavičku FUSE.
Kontroly délky, identity a chyb se nemění. Běžný lokální test, UBSan a
všechny čtyři varianty ELF prošly; funkci musí potvrdit skutečné QEMU.
