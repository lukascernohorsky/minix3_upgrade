# M11: nativní NVMe a port ovladače NetBSD

[English](NVME.md) | **Čeština**

## Stav a volitelné ověření

MINIX v revizi `6af8c58` obsahuje protokolovou základnu `minix/drivers/storage/nvme/nvme_wire.h` a hostitelské testy `test_nvme_wire.sh`, zatím pro 512B logické bloky bez metadata/protection. Kompletní ovladač není zapojen v Makefile, konfiguraci služeb, MAKEDEV ani raném bootu. EFI zpracování cesty disku zná SATA/ATAPI, nikoliv identitu NVMe. Úspěšné SATA/USB CI #96 NVMe neověřuje.

Ruční workflow **MINIX experimental native NVMe root probe** vyžaduje úspěšný běh MINIX CI stejného commitu a artefakt `minix-images`. Ověří SHA256 obrazu a spustí OVMF s jediným NVMe namespace na snapshotu, bez IDE/SATA/USB/CD, instalačního RAM-rootu nebo náhradního boot média. V guestu musí být MFS `/`, `/usr` a `/home` na stejném disku (p0/p1/p2), parametr `bootramdisk` nesmí být přítomen. Ověří se synchronizovaný zápis/čtení/odstranění běžných souborů i čtení bloků bez zápisu na raw zařízení. QMP musí doložit nárůst čítačů čtení i zápisu na NVMe backendu po přihlášení; I/O firmware nestačí. Základní obraz nesmí být změněn. Chybějící ovladač nebo chyba testu znamená selhání, ne úspěšné přeskočení. Nejde o potvrzení fyzického hardwaru ani instalace na NVMe.

## Převzetí logiky z NetBSD

Přesné zdroje [NetBSD 11 – commit 654655e59c0a07a220db08a3e12954e2dd33b064](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064), které v současném MINIX stromu chybí:

- `sys/dev/ic/nvmereg.h` – registry, příkazy a protokol.
- `sys/dev/ic/nvme.c`, `nvmevar.h` – životní cyklus řadiče, fronty, dokončení a namespace.
- `sys/dev/pci/nvme_pci.c` – PCI a přerušení.
- `sys/dev/ic/ld_nvme.c` – referenční logika blokových operací a flush.

Při portaci registrovat neměnnou upstream revizi a změny, zachovat licence, autorská práva a disclaimery každého souboru. Přenést hardwarovou logiku a protokolové stavové automaty, nikoli framework NetBSD kernelu nebo ld. Ovladač zůstane oddělenou službou MINIXu s omezenými privilegii, libblockdriver IPC/granty a obnovou SEF/RS.

## Etapy implementace a ověření

1. Rozšířit hostitelské testy registrů, PRP, kruhových front, geometrie, starých/chybných dokončení a timeoutů. Nepodporované formáty LBA a metadata odmítnout.
2. Implementovat rezervaci/mapování PCI BAR, zarovnané DMA/PRP vlastněné službou, omezenou čekací dobu resetu/ready, správu admin a I/O front a MINIX IRQ. Před opětovným použitím DMA nebo restartem RS bezpečně zastavit DMA.
3. Enumerovat namespace, zapojit omezená privilegia do system.conf, uzly zařízení, oddíly, stabilní identitu disku a start služby před připojením rootu; rozšířit EFI předání identity bez fallbacku na jiný disk.
4. Nejprve ověřit čtení/zápis/flush, meze, timeout/reset a obnovu na samostatném testovacím NVMe obrazu, zatímco root je na nezávislém ovladači. Nerestartovat řadič připojeného systémového rootu, dokud jeho obnova není ověřená.
5. Spustit ruční test nativního NVMe rootu na nové revizi. Větší logické bloky, více namespace, instalace/přeinstalace a fyzický hardware budou další samostatné testy.
