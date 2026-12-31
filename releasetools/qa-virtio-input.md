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
