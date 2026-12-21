# M08c – Nativní kořenový systém na USB

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

Instalační obraz spouští systém z RAM. `minix/drivers/storage/ramdisk/rc` předává `rootesp` nebo `rootmbr` nástroji `cdprobe`. Pro provoz z USB je nutné najít připojené blokové zařízení i při změně pořadí disků.

## Postup po samostatně kontrolovatelných změnách

1. Do volitelného ramdisku zařadit i386 usbd, backend xHCI, nutné knihovny a usb_storage. Spouštět po PCI a před výběrem root. Změřit velikost obrazu a rezervu RAM.
2. Rozšířit `minix/commands/cdprobe/` o společný seznam dostupných zařízení. Počkat na dokončení enumerace s časovým limitem a ověřit identitu proti všem kandidátům. Zachovat formát parametrů Multiboot1.
3. Odmítnout nulový i vícenásobný výsledek, konflikt MBR a GPT a neúplnou enumeraci. Připojit odpovídající root, home a usr dle ověřeného rozložení. Nepřepisovat vlastní fstab uživatele.
4. Po ztrátě kořenového média ukončit I/O s diagnostikou. Nepřesměrovávat zápisy na další disk se stejným číslem zařízení.

## Akceptační testy

- [ ] Rozšířit `releasetools/test_efi_disk.sh` o změnu pořadí, pozdní příchod zařízení, klon GUID a konflikt s jiným řadičem. Při nejednoznačnosti nesmí dojít k mountu.
- [ ] V `test_minix_uefi.py --usb-root` použít jediný USB HDD bez SATA a CD. Ověřit zdroj připojení /, /home a /usr, nepřítomnost bootramdisk=1 a přečtení značky z očekávaného disku.
- [ ] Pro test persistence použít samostatnou zapisovatelnou kopii, synchronizovat a znovu nastartovat z jiného portu. Snapshot zahazující zápisy tuto kontrolu nemůže prokázat.

## Závislosti a postup při regresi

Vyžaduje M08b a fungující blokové přenosy. První profil používá logické sektory 512 B. Zachovat samostatný návrat k RAM instalátoru a SATA bootu.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Resolve USB root by verified ESP or MBR identity after bounded enumeration. Verify mounts and persistence on a disposable disk across port changes. This proposal changes documentation only. The acceptance checklist above is pending.
