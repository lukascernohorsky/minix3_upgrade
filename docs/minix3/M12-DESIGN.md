# M12 – NVMe jako samostatná bloková služba

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

`minix/drivers/storage/nvme/nvme_wire.h` poskytuje kontrolu geometrie, sestavení příkazů a vyhodnocení dokončení. V i386 seznamu `minix/drivers/storage/Makefile` zatím chybí aktivní služba NVMe.

## Postup po samostatně kontrolovatelných změnách

1. Založit samostatnou službu, sestavení a minimální oprávnění pro vybranou PCI funkci. Přečíst CAP a verzi, ověřit podporované velikosti stránky, velikost front, rozteč doorbellů a možnost DMA na i386. Nastavit časové limity pro změny stavu.
2. Po zastavení řadiče připravit administrativní SQ/CQ, povolit řadič a ověřit připravenost. Přes Identify získat aktivní namespace a jejich formáty. Omezit první verzi na 512 B bez metadat podle nvme_namespace_geometry.
3. Přidat jednu I/O dvojici front. Začít čtením přes vlastní DMA buffery s omezením na přenosy reprezentovatelné PRP1 a PRP2 bez seznamu. Kontrolovat MDTS, hranice LBA, CID, SQID a fázi dokončení.
4. Napojit `minix/include/minix/blockdriver.h` a libblockdriver. Přidat zápis a flush až po ověření čtení. Po timeoutu zablokovat nové I/O, zastavit DMA a invalidovat starou generaci front před opětovným použitím paměti.
5. Zavést mapování namespace na volná zařízení dle existujícího schématu. Nepředpokládat pořadí při bootu. Přidat službu do volitelného ramdisku a vyhledávat root přes identitu disku.

## Akceptační testy

- [ ] Rozšířit `sh releasetools/test_nvme_wire.sh` o neplatné délky, první a poslední LBA, cyklus fáze a opožděné dokončení po resetu.
- [ ] V QEMU začít druhým NVMe diskem vedle SATA. Číst známý vzor, zapisovat do vyhrazeného prostoru, flush a ověřit po restartu. Simulovat timeout a odmítnutí nepodporované geometrie.
- [ ] Teprve poté spustit `test_minix_uefi.py --nvme-root` bez alternativního disku. Vyžadovat skutečné připojení root z příslušného namespace a funkční /usr.

## Závislosti a postup při regresi

Pro kořenový disk sdílet řešení identity s M08c. M13 rozšíří velikosti sektorů. Zachovat výchozí SATA profil do ověření obnovy řadiče a zápisů.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Bring up a user-space NVMe controller in read-only stages, then add writes, flush, reset recovery and a sole-device boot test. This proposal changes documentation only. The acceptance checklist above is pending.
