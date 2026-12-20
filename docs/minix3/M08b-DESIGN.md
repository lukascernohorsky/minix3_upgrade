# M08b – Uživatelský ovladač xHCI pro i386

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

`minix/drivers/usb/Makefile` i `usbd/Makefile` vybírají usbd jen pro earm. `usb_storage/usb_storage.c` očekává DDEKit USB rozhraní včetně připojení, odpojení a dokončení přenosu.

## Postup po samostatně kontrolovatelných změnách

1. Vyčlenit přenositelnou část usbd, přidat backend `minix/drivers/usb/usbd/base/i386/` a samostatná pravidla sestavení. Ověřit vazbu na DDEKit ještě před připojením hardware. Zachovat sestavení earm.
2. Přidělit službě jen vybranou PCI funkci, BAR, IRQ a potřebné DMA prostředky. Při převzetí od firmware použít časové limity. Ověřit velikost stránky a adresovatelnost před zapnutím řadiče.
3. Zavést správu DCBAA, scratchpadů, command/event ringů a TRB s cyklickým bitem. Začít příkazem No Op, poté Enable Slot, Address Device a načtením deskriptorů EP0.
4. Pro první přímo připojené úložiště přidat bulk IN/OUT. Při odpojení zrušit čekající přenosy právě jednou. DMA uvolnit až po potvrzeném zastavení. Při neúspěchu izolovat řadič.

## Akceptační testy

- [ ] Na hostiteli simulovat oběhnutí kruhu, plný kruh, opožděné dokončení po resetu, vadný deskriptor a timeout. Ověřit počty dokončení a vlastnictví bufferů.
- [ ] V QEMU startovat ze SATA s přídavným qemu-xhci. Ověřit připojení, čtení známých dat přes USB a opakované odpojení a připojení bez pádu systému.
- [ ] Bez xHCI musí projít původní BIOS i UEFI start. Před zapnutím ve výchozím obrazu zopakovat test na fyzickém řadiči.

## Závislosti a postup při regresi

Předchází M08c. Ponechat volitelnou službu mimo výchozí boot, dokud není ověřeno ukončení DMA a obnova po odpojení.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Port the USB service boundary to i386, then implement xHCI enumeration and bulk transfers against a secondary disk before enabling root boot. This proposal changes documentation only. The acceptance checklist above is pending.
