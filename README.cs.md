# MINIX 3 Upgrade

[English](README.md) | **Čeština**

Vývojová větev MINIXu 3 s přechodem na uživatelské prostředí NetBSD 11. Cílem je modernizovat uživatelské nástroje při zachování mikrojádra MINIX a jeho IPC a ABI. Dokumentovaný systém je **i386**. Na strojích s UEFI jej spouští nativní **x86-64 EFI zavaděč odvozený z NetBSD**, bez GRUBu. To neznamená, že je jádro 64bitové.

## Kde začít

- **Chci sestavit vlastní obraz:** [Sestavení a příprava obrazů](docs/minix3/BUILD.cs.md).
- **Chci MINIX vyzkoušet nebo nainstalovat:** [Instalace z USB, z ISO a přeinstalace](docs/minix3/INSTALL.cs.md).
- **Chci ověřit, že obrazy fungují:** [QEMU a GitHub Actions](docs/minix3/TESTING.cs.md).
- **MINIX nenabootuje nebo nevidí disk:** [Diagnostika](docs/minix3/TROUBLESHOOTING.cs.md).

## Který obraz použít

| Soubor po rozbalení | K čemu je | Čím není |
| --- | --- | --- |
| `minix_x86_usb_display.img` | Instalační USB pro x64 UEFI, s obrazovkou a klávesnicí; nejlepší volba pro první pokus na PC | Není to obraz pro Legacy BIOS |
| `minix_x86_usb.img` | Instalační USB pro x64 UEFI, se sériovou konzolí; vhodné pro QEMU a sběr logů | Na stroji bez dostupného sériového výstupu nemusí být nic vidět |
| `minix_x86_uefi.iso` | Instalační CD/DVD nebo virtuální optická mechanika pro x64 UEFI | Není to USB obraz |
| `minix_x86.iso` | Instalační CD/DVD nebo virtuální optická mechanika pro Legacy BIOS | Není to UEFI ani USB obraz |
| `minix_x86.img`, `minix_x86_uefi.img` | Předem sestavené systémové disky hlavně pro VM a vývoj; první pro BIOS, druhý pro BIOS i UEFI | Nejsou to instalační USB |

Obrazy sestav podle návodu nebo vyber dokončený běh v [GitHub Actions](https://github.com/lukascernohorsky/minix3_upgrade/actions) a stáhni příslušný artefakt z části **Artifacts**. Artefakt je svázaný s konkrétním commitem, jeho dostupnost je časově omezená a stažení může vyžadovat přihlášení.

## Co je ověřené

- [CI #66](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50146551998) ověřilo v QEMU přihlášení přes obrazovku a vstup z klávesnice při startu z USB i z disku. [CI #70](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50340264769) ověřilo také instalaci z USB na SATA/AHCI, následný start bez USB a testy nainstalovaného systému.
- [CI #73](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50514602395) ověřilo BIOS a UEFI/CD na integrační větvi, ale ne čistou instalaci USB → SATA ani obě varianty přeinstalace GPT. Pro kombinovanou sadu se řiď výsledkem jednotlivých kroků v [CI #74](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50528701384), nikoli výsledkem starších běhů.
- QEMU není ověření konkrétního fyzického počítače. Vestavěná klávesnice, USB klávesnice a obrazový výstup na reálném stroji se musí prověřit zvlášť. UEFI USB instalátor používá instalační prostředí v RAM. Jeho funkčnost nedokazuje obecnou podporu USB disků za běhu MINIXu ani hotový boot z NVMe.

**Při prvním fyzickém startu nespouštěj instalátor.** Ověř přihlášení z USB a teprve poté zkoušej instalaci na samostatný prázdný SATA SSD. [Podrobný postup](docs/minix3/INSTALL.cs.md).

Příkazy jsou sladěné se [zdrojovým snapshotem `401ace0f`](https://github.com/lukascernohorsky/minix3_upgrade/tree/401ace0f86cfabc7d709392b933dbd2db7086222). Je to vývojový bod, ne označení stabilního vydání.
