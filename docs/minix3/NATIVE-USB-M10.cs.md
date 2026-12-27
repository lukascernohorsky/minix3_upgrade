# M10: nativní USB na i386, port ovladačů NetBSD a ověření

[English](NATIVE-USB-M10.md) | **Čeština**

## Historický výchozí stav

V revizi MINIXu `6af8c58` spouští jednotný instalační USB obraz přes UEFI instalační prostředí v RAM. To neověřuje přístup na USB disk po ukončení EFI boot services. Pomocný soubor `minix/drivers/usb/usbd/base/i386/xhci_ring.h` má testy kruhových front, ale není kompletním ovladačem. USBD se v Makefile zapíná pro earm, nikoli i386; ramdisk startuje IDE, SATA nebo VirtIO. Existující `usb_storage` zatím neprokazuje enumeraci na x86 ani nativní boot. USB HID není ověřeno.

## Současná hranice ověření

[CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) ověřuje UEFI a samostatný Legacy BIOS USB instalátor
s RAM-rootem v QEMU, nikoli nativní USB úložiště či HID za běhu OS.
Vývoj doplnil volitelnou [EHCI/UHCI službu USB2 a přenositelné jádro
metadat](../../minix/drivers/usb/usb2hcd/README.md) s hostitelskými testy
a kontrolami cílových objektů a propojení. Novější práce na vývojových
větvích, včetně deklarovaných vlastností hubu a napájení konfigurace,
není kvalifikována pouhým průchodem #109. Fyzické USB na Eee PC
a kompletní nativní podpora USB v guestu zůstávají neověřené.

## M10a: spustitelný test úložiště

Ruční workflow **MINIX M10 native USB root (experimental)** vyžaduje úspěšný běh CI stejné revize. Ověří kontrolní součet skutečného `minix_x86_uefi.img` a spustí QEMU s jediným USB diskem přes xHCI (snapshot), bez SATA/IDE/optického disku a bez RAM-rootu. Test ověří tři MFS oddíly `/`, `/usr`, `/home` na stejném disku, absenci parametru `bootramdisk` a zápis, přejmenování, čtení, odstranění a synchronizaci souborů na každém z nich. Po ukončení ověří nezměněný základní obraz. Jde o kontrolu I/O, nikoli odolnosti vůči výpadku napájení. Dokud chybí ovladač, test není povinnou branou vydání; selhání se nevydává za úspěch a hostitelské testy neprokazují skutečný boot.

## M10b: převzetí logiky ovladačů NetBSD

Zdrojový bod: [NetBSD/src, netbsd-11, commit 654655e59c0a07a220db08a3e12954e2dd33b064](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064). Ověřené zdrojové soubory v tomto bodě nejsou v současném MINIX stromu. Při importu zachovat licence, autorská práva, disclaimer každého souboru, přesnou upstream revizi a přehled lokálních změn.

- PCI/xHCI: `sys/dev/pci/xhci_pci.c`, `sys/dev/usb/xhci.c`, `xhcireg.h`, `xhcivar.h`.
- Enumerace a USB stack: `sys/dev/usb/usb.c`, `usbdi.c`, `usb_subr.c`, `usbroothub.c`, `uhub.c`.
- Mass Storage: `sys/dev/usb/umass.c`.
- HID: `sys/dev/usb/ukbd.c`, `uhidev.c`, `ums.c`, `uhid.c`, `sys/dev/hid/hid.c`.

Portovat definice registrů, stavové automaty a protokoly postupně. Ovladač zůstane oddělenou službou MINIXu: rezervace PCI/BAR, omezené a zarovnané DMA s pravidly vlastnictví/cache, správa IRQ, komunikace IPC s USB daemonem a klienty, SEF/RS a minimální privilegia. Nepřevádět přímo NetBSD kernelové rozhraní `bus_space`, `bus_dma`, autoconf, kernelové zámky ani wscons. Nejprve ověřit správu kruhových front, potvrzení událostí, chybné/stará dokončení, timeouty, reset a odpojení. Vývojovou aktivaci zapínat pouze explicitně zvoleným profilem.

## M10c: nativní Mass Storage

Nejdřív enumerace samostatného testovacího USB disku při bootu z již ověřeného SATA. Ověřit BOT/SCSI, kapacitu, meze přenosů, zápis/čtení/porovnání/flush, chybné přenosy a odpojení/připojení bez zápisu na systémový SATA obraz. Potom zapojit služby HCD, hub a storage do raného bootu před připojením rootu; identita rootu i fstab musí respektovat USB transport. Při chybě nepoužít jiný disk. Binaries a privilegia přidat do ramdisku po ověření závislostí a velikosti. Test M10a zařadit nejprve ručně, teprve po skutečném úspěchu zvážit běžné CI.

## M10d: USB HID bez PS/2 fallbacku

Společné jádro USB2 boot klávesnice nyní sleduje kontinuitu zvlášť pro
každé zařízení. Tracker inicializuj/resetuj před použitím, při odpojení,
vynechaném přenosu či změně protokolu. Chybový rollover/status report nebo
poškozený rámec zneplatní výchozí stav, aniž publikuje přechod. Další
platný report vrátí normalizovaný úplný snímek s příznakem `baseline_only`;
následující úplné reporty vracejí popisné rozdíly. Budoucí adaptér vstupní
služby musí při novém výchozím stavu provést explicitní resynchronizaci,
nikoli jej považovat za obyčejný přechod či syntetizovat chybějící vstup.
Lokální CPU testy pokrývají stisk/přeskupení/uvolnění kláves, modifikátory,
rollover i zkrácené či rezervované rámce, reset a nezávislé trackery.
Jádro neaktivuje vstupní události, nativní enumeraci ani fyzické USB HID.


Po funkční enumeraci a adaptéru do MINIX input služby spustit samostatnou VM pouze s USB klávesnicí/myší na xHCI, bez PS/2. Ověřit podporu `i8042=off` pomocí `qemu-system-x86_64 -machine pc,help`. QEMU 6.2 v Ubuntu 22.04 [vytváří i8042 bezpodmínečně](https://github.com/qemu/qemu/blob/v6.2.0/hw/i386/pc.c), proto vybrat a ověřit novější runner; [QEMU 8.2](https://github.com/qemu/qemu/blob/v8.2.0/hw/i386/pc.c) má příslušnou vlastnost. Vypnout i alternativní ukazovací zařízení/vmport a QMP ověřit topologii USB HID bez PS/2. Chybějící vlastnost je blokující podmínkou. Guest musí doložit doručení reportů (stisk/uvolnění, modifikátory, pohyb myši) a nonce předanou vstupní cestou, nikoli sériovým shellem. Při odpojení nesmí zůstat stisknuté klávesy. HIL a fyzické testy zůstávají samostatné.
