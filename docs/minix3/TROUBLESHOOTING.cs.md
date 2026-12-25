# Diagnostika sestavení, bootu a instalace

[English](TROUBLESHOOTING.md) | **Čeština**

[README](../../README.cs.md) · [Sestavení](BUILD.cs.md) · [Instalace](INSTALL.cs.md) · [Testování](TESTING.cs.md)

Nejdřív zařaď závadu do fáze: **build → tvorba obrazu → firmware → zavaděč → jádro → instalátor → první start ze SSD → programy v nainstalovaném systému**. První odchylku zaznamenej dříve, než zkusíš další změnu.

## Sestavení a příprava média

| Příznak | Co ověřit |
| --- | --- |
| Chybí `nbmake` nebo `nbmakefs` | Zda prošel cíl `tools` a zda `TOOLS` ukazuje na skutečný i386 toolchain pro tento hostitelský systém. |
| Chyba při sestavení Binutils | Použij přípravný `external/gpl3/binutils/fetch.sh` před paralelním release. Čti první chybu, ne jen poslední chybu `make`. |
| Chybí hlavičky EFI nebo `crt0-efi-x86_64.o` | Zkontroluj GNU-EFI a amd64 host. Build skript v případě nestandardní instalace přijímá `EFI_INCLUDEDIR` a `EFI_LIBDIR`. |
| Build končí bez jasné chyby překladače | Zkontroluj volné místo, RAM a případný zásah OOM. Opakuj s `JOBS=1` nebo v novém čistém adresáři. |
| Skript pro USB končí hned na začátku | U UEFI USB skriptu zkontroluj odpovídající vstupní UEFI ISO, nástroje a cílový adresář. Samostatný BIOS USB skript využívá dokončený release a cross-toolchain. Výstupní `.img` nesmí existovat. Nenahrazuj chybějící vstup ISO jiného commitu. |
| Flashka se v menu neukáže | Zkontroluj ověřený raw USB obraz a zápis na celé zařízení. ZIP, gzip ani optické ISO nebudou náhradou za rozbalený raw obraz. |

## CI a výběr firmware

- Ověřené i386 workflow na Ubuntu 24.04 používá `/usr/share/OVMF/OVMF_CODE_4M.fd` společně s `/usr/share/OVMF/OVMF_VARS_4M.fd`. Dvojice musí být odpovídající. CI #107 selhalo před sestavením, protože test matice přeinstalace očekával staré názvy; nejde o důkaz chyby startu OS. CI #108 po opravě zastaralého testu prošlo všemi 19 úlohami; [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) rovněž prošlo všemi 19 úlohami a bylo předchozí referencí stable/master. CI #110 jej nahradilo (19/19).
- Úloha ve frontě, přeskočená nebo zrušená není úspěšný běhový test. Před publikováním stabilního bodu ověř první selhaný krok i závěrečnou akceptaci a balení.

## Start a instalace

| Příznak | Co ověřit |
| --- | --- |
| Firmware odmítá EFI obraz | Zkontroluj x64 UEFI, původ a integritu média. UEFI USB profil má FAT32 ESP s `EFI/BOOT/BOOTX64.EFI`; Legacy BIOS z tohoto média nestartuje. Při chybě ověření podpisu použij QEMU nebo kompatibilní důvěryhodné sestavení. |
| Černá obrazovka | Jednotný USB obraz se běžně spouští s obrazovou konzolí; volba 2 zapíná sériovou. Ověř poslední viditelnou zprávu, výběr USB ve firmware a případný fallback na sériový výstup. QEMU nenahrazuje fyzický test. |
| Na obrazovce je prompt, ale nejde psát | Zaznamenej typ klávesnice a připojení. QEMU test potvrzuje emulovaný vstup. Neoznačuj to automaticky za chybu disku nebo neúspěšný boot jádra. |
| Instalační prostředí hledá CD | Zkontroluj, zda opravdu používáš USB `.img` s RAM-root, ne optické ISO zapsané jako USB. Pro variantu CD ponech ISO jako virtuální nebo skutečnou optickou mechaniku. |
| Cíl se nenajde nebo je `Device not configured` | Ověř řadič SATA/AHCI a správný celý disk. Uzel `/dev/c0d0p0s0` je u nativního MBR **kořenový pododdíl**, ne SSD. U GPT je kořen na `p1`. Staré číslo disku z jiného stroje nepřebírej. |
| Nelze připojit kořen při instalaci | Ulož celý výstup od výběru cíle. Zkontroluj režim MBR/GPT, skutečné rozložení a to, zda instalátor doběhl k vytvoření oddílů. Nepouštěj formátování nebo opravu souborového systému podle odhadnutého názvu zařízení. |
| Po instalaci startuje znovu instalační médium | Vypni stroj, odpoj USB i ISO, zvol SATA v UEFI a znovu nastartuj. Pokud selže jen start bez média, sbírej log z této druhé fáze. |
| Selže ACPI nebo RTC | Zapiš přesné zprávy, verzi firmware/hypervizoru a konkrétní commit. Fallback data a varování RTC nejsou důkaz příčiny pozdější závady; sleduj, zda MINIX došel k přihlášení. |
| Přeinstalace odmítne oddíl nebo selže aktualizace EFI | Zastav se a zálohuj, než cokoliv zopakuješ. Původní EFI oddíl může být obnoven, ale tím se neobnoví `/`, `/usr` ani data smazaná volbou F. |

## Nové regresní kontroly

| Příznak | Co ověřit |
| --- | --- |
| Chybí `makedoc`/zdroje Texinfo | I při obnovení toolchain cache musí být připravené kompletní zdroje Texinfo 4.8; viz [sestavení](BUILD.cs.md). |
| `Probing for disks` nebo IDE timeout | Zapiš, který IDE/ATAPI port je použit, výpis bootu a QMP, pokud běžíš v QEMU. CI #96 ověřilo opravu detekce nepřítomného zařízení a propagaci timeoutů; podobný příznak může mít jinou příčinu. |
| `No space left on device` v instalátoru | Ověř, že používáš aktuální USB obraz s rozšířeným RAM-rootem; na starších verzích nepomůže jen větší SSD. |
| `umount: Device busy` při přeinstalaci | Ulož jméno zařízení a výpis mountů. Instalátor provádí omezené opakování, při trvalé chybě nedokončí EFI. Nepoužívej násilné odpojení. |
| EAGAIN při čtení /dev/urandom po restartu služby | Ověř skutečný restart a sběr entropie. Neoslabuj prahovou hodnotu ani nevkládej umělou entropii kvůli testu. |

## Co přiložit k hlášení

- Commit SHA nebo odkaz na konkrétní běh Actions, jméno obrazu a SHA-256 rozbaleného souboru.
- QEMU a OVMF, nebo typ stroje a verzi firmware. Uveď UEFI/BIOS, SATA/AHCI, RAM, MBR/GPT a USB/ISO.
- Přesnou fázi, příkaz, výsledek a první chybovou hlášku. U bootu přilož snímek nebo sériový log; u CI odkaz na selhavší krok a případně výřez z `minix-build-diagnostics` nebo příslušného samostatného `minix-*-diagnostics`.
- Pokud dojdeš k promptu, přilož výstup `uname -a`, `id -u` a při bootu z disku i `mount`. Při hlášení o přeinstalaci uveď volbu R/F a zda byl kontrolní soubor v `/home` zachován. Nezveřejňuj citlivá data z konzole nebo obsah zálohy.
