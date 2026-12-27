# MINIX 3 Upgrade

[English](README.md) | **Čeština**

Vývojová větev MINIXu 3 s přechodem na uživatelské prostředí NetBSD 11. Cílem je modernizovat uživatelské nástroje při zachování mikrojádra MINIX a jeho IPC a ABI. Dokumentovaný systém je **i386**. Na strojích s UEFI jej spouští nativní **x86-64 EFI zavaděč odvozený z NetBSD**, bez GRUBu. To neznamená, že je jádro 64bitové.

## Kde začít

- **Chci sestavit vlastní obraz:** [Sestavení a příprava obrazů](docs/minix3/BUILD.cs.md).
- [32bitový a plánovaný nativní 64bitový cíl sestavení](docs/minix3/ARCHITECTURE.cs.md).
- **Chci MINIX vyzkoušet nebo nainstalovat:** [Instalace z USB, z ISO a přeinstalace](docs/minix3/INSTALL.cs.md).
- **Chci ověřit, že obrazy fungují:** [QEMU a GitHub Actions](docs/minix3/TESTING.cs.md).
- **MINIX nenabootuje nebo nevidí disk:** [Diagnostika](docs/minix3/TROUBLESHOOTING.cs.md).
- **Chci vyvíjet ovladače:** [Přenositelná architektura ovladačů a pravidla vývoje](docs/minix3/DRIVER-ARCHITECTURE.cs.md).

## Který obraz použít

| Soubor po rozbalení | K čemu je | Čím není |
| --- | --- | --- |
| `minix_x86_usb.img` | Jednotný instalační USB obraz pro x64 UEFI, výchozí obrazovka a klávesnice; v nabídce lze zvolit sériovou konzoli. | Není to obraz pro Legacy BIOS |
| `minix_x86_usb_bios.img` | Experimentální instalační USB pro Legacy BIOS (Eee PC, Atom N270/2 GiB). | Není to obraz pro UEFI ani ověření nativního USB ovladače. |
| `minix_x86_uefi.iso` | Instalační CD/DVD nebo virtuální optická mechanika pro x64 UEFI | Není to USB obraz |
| `minix_x86.iso` | Instalační CD/DVD nebo virtuální optická mechanika pro Legacy BIOS | Není to UEFI ani USB obraz |
| `minix_x86.img`, `minix_x86_uefi.img` | Předem sestavené systémové disky hlavně pro VM a vývoj; první pro BIOS, druhý pro BIOS i UEFI | Nejsou to instalační USB |

Obrazy sestav podle návodu nebo vyber dokončený běh v [GitHub Actions](https://github.com/lukascernohorsky/minix3_upgrade/actions) a stáhni příslušný artefakt z části **Artifacts**. Artefakt je svázaný s konkrétním commitem, jeho dostupnost je časově omezená a stažení může vyžadovat přihlášení.

## Co je ověřené

Plně ověřený bod i386 [`stable/ci-2026-12-26-117`](https://github.com/lukascernohorsky/minix3_upgrade/tree/stable/ci-2026-12-26-117) (`d09b027`) prošel [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036): 19/19 úloh (bez přeskočené požadované testovací větve). K 26. prosinci 2026 jde o referenční bod stable/master.

- BIOS a UEFI v samostatných paralelních úlohách, instalace z ISO a start instalovaného systému na IDE/SATA.
- Čistá instalace USB → SATA/AHCI, přeinstalace MBR a GPT (R zachová /home, F jej formátuje), start po přemístění disku a ochrany instalátoru.
- Obě konzole na stejném USB obrazu, obraz a emulovaná klávesnice i po instalaci.
- POSIX, testy VM, C/C++, paralelní procesy, restart služby random, ACPI vypnutí a SMP s 2/4/8 CPU.
- [Ověřený USB artefakt](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917066129) a [HDD/ISO obrazy](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917296643). Artefakty mohou expirovat.
- [Experimentální BIOS USB pro Eee PC 1000H](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133); profil Atom N270/2 GiB prošel v QEMU, fyzický stroj ještě ne.

QEMU není ověření konkrétního fyzického počítače. Vestavěná klávesnice, USB klávesnice a obrazový výstup na reálném stroji se musí prověřit zvlášť. UEFI USB instalátor běží z RAM; nedokazuje obecnou podporu USB disků za běhu MINIXu ani hotový boot z NVMe.

**Při prvním fyzickém startu nespouštěj instalátor.** Ověř přihlášení z USB a teprve poté zkoušej instalaci na samostatný prázdný SATA SSD. [Podrobný postup](docs/minix3/INSTALL.cs.md).

Podrobný postup sestavení uvádí svůj historický zdrojový snapshot. Novější vývojová PR nejsou součástí tohoto stabilního bodu, dokud přesná integrovaná revize neprojde úplným CI a nebude povýšena. Nativní amd64 zůstává samostatným experimentálním portem.


### Rozpracovaná kvalifikace
[CI #106](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51347132384) dokončilo 18/19 úloh včetně acceptance, avšak finální balení ISO/HDD bylo zrušeno; nejde o nový stabilní bod. [CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) selhalo v kontrole testovacích skriptů před sestavením, protože očekávaly staré názvy souborů OVMF; běhové testy OS se nespustily. Po opravě testu kvalifikovalo CI #108 Ubuntu 24.04 pro i386 (19/19 úloh včetně acceptance a balení obrazů). Poté [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) prošlo všemi 19 úlohami i386 a stalo se předchozím bodem stable/master. CI #110 jej poté nahradilo s 19/19 úspěšnými úlohami. CI #111 selhalo na zastaralém předtestu matice reinstalace a #112 při překladu (chybějící explicitní inicializace členu struktury podle pravidel varování cílového Clangu). Obě chyby byly opraveny před #113, které prošlo všemi 19 úlohami včetně povinného offline předtestu 27 skupin a finálního balení. CI #114 selhalo na typu callbacku DDEKit po sestavení produkční libc; explicitní přetypování zachovává stávající ABI volání. [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161) poté prošlo všemi 19 úlohami a nahradilo #113. CI #116 odmítlo release při kontrole checkflist, protože nová instalovaná hlavička utility_helpers.h chyběla v minix-comp. Po doplnění seznamu release a časné přesné kontroly hlaviček [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) prošlo 19/19 a nahradilo #115. Nativní amd64 je oddělený vývojový port a jeho experimentální boot test není celý běžící MINIX.

Fyzické ověření Eee PC: [QA checklist](docs/minix3/EEE1000H-QA.cs.md).
