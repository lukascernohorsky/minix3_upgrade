# i386 VirtIO keyboard guest qualification

The optional `--virtio-input` scope of `test_minix_uefi.py` requires an
isolated VirtIO HDD snapshot and modern-only PCI. It adds only a virtual
keyboard; the private QEMU monitor sends two known ordinary keys, while
the guest checks the exact two 20-byte press/release records from the newly
registered individual keyboard node in each cycle. Existing keyboard nodes
are excluded from the selection. The guest closes each node, stops the
service, then verifies that its baseline individual nodes are restored.
The workflow checks the exact previously qualified image and verifies the
raw image checksum before and after the private guest run. The standalone
regression test checks the plan, event ABI, and bounded monitor protocol.
It can be run with `python3 -B releasetools/test_qa_virtio_input.py`.

This scope does not qualify a physical keyboard, mouse, tablet, keyboard LED,
legacy VirtIO input transport, or a new release image. A model test pass is not
a guest qualification; the independent hosted result must pass.

## Česky

Volitelný test `--virtio-input` používá izolovaný QEMU obraz a moderní PCI.
Ověřuje dvě samostatná spuštění a ukončení služby virtuální klávesnice,
přesné dvacetibajtové záznamy stisku/uvolnění kláves a návrat původních
uzlů. Stávající klávesnice se nepočítají jako nově připojené zařízení.
Kontroluje se totožnost původního obrazu před a po běhu. Modelové testy
nejsou důkazem skutečného běhu hostovaného MINIXu. Fyzická zařízení,
myš, tablet, LED ani legacy transport nejsou tímto testem kvalifikovány.

CI #147 reached an ordinary UEFI login and passed its normal checks, but
QEMU 8.2.2 rejected the first modern keyboard service initialization with
EINVAL. The QEMU device advertises eight header bytes plus the largest
configured payload, not necessarily the maximum-size 136-byte structure;
unsupported selections may return an all-zero header. The typed query now
bounds the reported payload against the actual advertised region and
preserves a full zero-padded caller snapshot. All-zero empty replies are
normalized to the requested selector; mismatched nonempty replies and
truncated payloads are rejected. Only the existing typed select/subselect
writes are allowed, only before DRIVER_OK. The ordinary guest test must
still pass on a fresh image before keyboard restart is qualified.

CI #147 prošla běžným UEFI přihlášením, ale první inicializace moderní
klávesnice QEMU 8.2.2 skončila EINVAL. QEMU zveřejňuje osm bajtů hlavičky
plus největší konfigurovaná data, ne vždy maximálních 136 bajtů.
Nepodporovaný dotaz může vrátit nulovou hlavičku. Typovaný dotaz nyní
ověřuje velikost dat vůči skutečnému rozsahu, zachová plnou nulově
vyplněnou odpověď volajícímu a odmítá chybné nebo zkrácené neprázdné
odpovědi. Oprávnění a obecný zákaz konfiguračních zápisů se nemění.
Skutečný nový obraz a běh klávesnice v QEMU musejí ještě projít.
