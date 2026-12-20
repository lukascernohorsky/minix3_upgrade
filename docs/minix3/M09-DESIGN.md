# M09 – Stabilizace disků a sítí VirtIO

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

Stávající `minix/lib/libvirtio/virtio.c`, `minix/drivers/storage/virtio_blk/virtio_blk.c` a `minix/drivers/net/virtio_net/virtio_net.c` jsou výchozí implementace. QEMU sondy používají `disable-modern=on`.

## Postup po samostatně kontrolovatelných změnách

1. Zaznamenat dohodnuté vlastnosti a typ transportu. V knihovně prověřit kapacitu fronty, vlastnictví řetězců deskriptorů a pořadí zveřejnění požadavků. Neznámé dokončení nesmí uvolnit cizí buffer.
2. U blokového ovladače prověřit délky, stavové bajty, zpracování read-only zařízení a flush pouze při vyjednané podpoře. Při resetu zastavit přísun nových požadavků a dokončit každý čekající právě jednou.
3. U síťového ovladače ověřit doplňování RX, délku hlavičky, návrat TX bufferů a zotavení po ztrátě linky. Oddělit změny sdílené knihovny od změn jednotlivých ovladačů.
4. Přidat výběr sond k rozšířenému CI. Pro moderní PCI transport nejprve samostatně popsat chybějící vlastnosti a vyžadovat samostatný průchod bez přechodového režimu.

## Akceptační testy

- [ ] Hostitelské testy pro plnou frontu, přetečení 16bitového indexu, duplicitní dokončení a reset během I/O. Po vyprázdnění musí souhlasit počet volných deskriptorů.
- [ ] Spustit `releasetools/qa_minix_runtime.py` s `--virtio`. Blokový test používá předpřipravený HDD, síťový instalovaný SATA obraz. Ověřit první i poslední platný blok na přídavném testovacím disku.
- [ ] V izolované síti ověřit obousměrný přenos a obnovu linky. Přidat samostatný test ve FreeBSD bhyve a uvádět zvlášť typ transportu.

## Závislosti a postup při regresi

Nezávislé na xHCI. Změny front ověřit proti oběma ovladačům. Při regresi ponechat SATA a původní přechodový profil.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Exercise shared queue ownership and reset behavior in the existing block and network drivers. Track transitional and modern PCI results separately. This proposal changes documentation only. The acceptance checklist above is pending.
