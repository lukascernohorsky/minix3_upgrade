# Instalace MINIXu 3

[English](INSTALL.md) | **Čeština**

[README](../../README.cs.md) · [Sestavení](BUILD.cs.md) · [Diagnostika](TROUBLESHOOTING.cs.md)

> **Dva různé cíle zápisu:** příprava flashky přepíše USB zařízení, instalace MINIXu přepíše vybraný SSD. Obě zařízení ověř nezávisle. Zálohuj data a před prvním testem odpoj ostatní interní a externí úložiště, pokud je to možné. Jde o vývojový systém; nepoužívej produkční SSD ani disk s jiným OS.

## 1. Stažení a ověření instalačního média

Pro fyzické PC s x64 UEFI i sériovou VM stáhni [`minix-usb-install-image` z CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917066129) s jednotným obrazem `minix_x86_usb.img.gz`. Pro optickou mechaniku stáhni [`minix-images`](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917296643) a vyber `minix_x86_uefi.iso.gz` (UEFI) nebo `minix_x86.iso.gz` (Legacy BIOS). Referenční běh odpovídá stabilnímu commitu `d09b02788905222dfb03b734664ea35222aa2b03`. Všechny tři artefakty byly k 26. prosinci 2026 dostupné. Pokud artefakt expiroval, vyber jiný ověřený běh nebo obraz sestav podle návodu.

Pro ASUS Eee PC 1000H (Atom N270, 2 GiB, Legacy BIOS) je připraven [experimentální BIOS USB obraz](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133) `minix_x86_usb_bios.img.gz`. Emulovaný profil prošel, fyzický běh a instalace zatím ověřeny nebyly. Jako první jen nabootuj z USB bez instalace; použij vyhrazený prázdný SATA SSD.

Rozbal stažený ZIP. Pokud je uvnitř `.gz`, rozbal i ten. Pokud máš přímo hotový `.img` nebo `.iso`, tento krok přeskoč. **Pouhé přejmenování `.iso` na `.img` nefunguje.**

```sh
gzip -dc minix_x86_usb.img.gz > minix_x86_usb.img
```

Pro BIOS USB obraz v příkladech dosaď `minix_x86_usb_bios.img.gz` a `minix_x86_usb_bios.img`. Porovnej SHA-256 rozbaleného souboru s řádkem pro stejný název v `SHA256SUMS.raw`. ZIP může mít v GitHubu vlastní, jiný součet.

```sh
# Linux:
sha256sum minix_x86_usb.img
# FreeBSD:
sha256 minix_x86_usb.img
# macOS:
shasum -a 256 minix_x86_usb.img
```

Pokud se hodnoty neshodují nebo nevíš, z jakého běhu soubor je, nepoužívej ho.

Před zápisem kteréhokoli USB obrazu spusť z pracovního stromu zdrojů
ověřovač. Zadej rozbalený obraz a manifest stejného běhu (pro BIOS dosaď
`minix_x86_usb_bios.img`):

```sh
sh releasetools/verify_minix_usb_artifact.sh minix_x86_usb.img SHA256SUMS.raw
```

Příkaz kontroluje SHA-256 a očekávané rozložení USB obrazu. UEFI používá
MBR bez legacy spouštěcího kódu, jediný oddíl ESP od 1 MiB s vypnutým
příznakem aktivity v MBR, přesnou délku oddílu a boot sektor FAT32 s
očekávanou signaturou, velikostí sektoru a počtem skrytých sektorů.
BIOS má jediný aktivní oddíl MINIX a legacy MBR. Chybně označený či
strukturálně poškozený obraz odmítne i se shodným kontrolním součtem.
Neověřuje celý souborový systém ani schopnost bootovat; zařízení
neotevírá ani na ně nezapisuje. Pro ISO a HDD používej pouze kontrolu
součtu `sh releasetools/verify_minix_artifact.sh IMAGE SHA256SUMS.raw`.

## 2. Zápis obrazu na USB

1. Připoj prázdnou flashku. Zkontroluj její velikost a model, ideálně porovnej seznam zařízení před připojením a po něm. Na Linuxu pomůže `lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS`, na FreeBSD `camcontrol devlist` a `geom disk list`, na macOS `diskutil list external physical`.
2. Odpoj připojené souborové systémy flashky. V nástroji pro zápis obrazů vyber rozbalený `.img` a fyzické USB zařízení. Zápis musí směřovat na **celou flashku**, nikoli na její oddíl nebo do adresáře na flashce.
3. Ještě před potvrzením znovu ověř model, kapacitu a identitu cíle. Po dokončení zápisu flashku bezpečně vysuň. Když host po zápisu nabídne formátování, odmítni.

Na Windows můžeš použít nástroj s režimem zápisu obrazu v nezměněné podobě. Varování o přepsání zařízení musí jmenovat právě tvoji flashku, ne SATA SSD. Pro ISO obraz použij optické médium nebo nastavení virtuální CD/DVD mechaniky místo této cesty.

## 3. První start: nic neinstalovat

1. Zvol nabídku bootování podle skutečného obrazu. Pro `minix_x86_usb.img` zvol **UEFI USB** (x64 UEFI, nikoli Legacy/CSM). Pro Eee PC 1000H s `minix_x86_usb_bios.img` zvol **Legacy BIOS USB**, ne UEFI. Ani jeden obraz nedokládá podporu 32bitového UEFI. Pokud firmware sestavení odmítne kvůli ověřování podpisu, použij pro první zkoušku QEMU/OVMF nebo sestavení důvěryhodné pro danou platformu. Referenční build nepřidává podpis Secure Boot.
2. Vyčkej na `login:` nebo `minix#`. Pokud vidíš přihlášení, zkus `root` v čistém instalačním prostředí. Ověř vstup, ne jen vykreslení:
   ```sh
   id -u
   uname -a
   ```
   Očekávej UID `0` a výstup s MINIXem. **Nespouštěj `setup`**, pokud zatím chceš potvrdit pouze start.
3. Jednotný UEFI obraz používá výchozí obrazovou konzoli. Pro sériovou konzoli lze v nabídce `MINIX console` během pěti sekund stisknout 2; při nedostupné grafické konzoli může nastat fallback na sériovou. Černá obrazovka sama o sobě neprokazuje chybu jádra. Emulátor neověřuje fyzický framebuffer ani USB HID.

## 4. Čistá instalace na dedikovaný SATA SSD

Použij disk, který je už prázdný a není používaný jiným systémem. Ověř režim řadiče v konfiguraci stroje: UEFI SATA cesta v QEMU používá AHCI; experimentální BIOS USB profil Eee byl zkoušen s cílovým diskem v kompatibilním IDE režimu. Nesahej na konfiguraci řadiče stávajícího systému, pokud nevíš, co to udělá s jeho bootem. V referenčním QEMU má cílový disk 4 GiB; to je velikost testovacího obrazu, ne stanovené minimum pro veškerý hardware.

V MINIXu si ověř, který **celý** disk odpovídá prázdnému cíli. Pomůže seznam zařízení, kapacita a bootovací výpis; samotná existence uzlu v `/dev` nedokazuje přítomnost disku. Číslo není pevně dáno. Záměna `c0d0` a `c0d1` může poškodit jiný disk. Ve virtuálním testu používej jen dočasný raw soubor.

| Režim | Příkaz, pokud je bezpečně potvrzený celý disk `/dev/c0d0` | Rozložení |
| --- | --- | --- |
| Čistá UEFI instalace s MBR | `setup -E /dev/c0d0` | `p0` je MINIX oddíl; `p0s0` je `/`, `p0s1` je `/home`, `p0s2` je `/usr`; `p1` je EFI systémový oddíl |
| Čistá UEFI instalace s GPT | `setup -G /dev/c0d0` | `p0` EFI systémový oddíl, `p1` `/`, `p2` `/home`, `p3` `/usr` |
| Legacy BIOS z BIOS ISO nebo experimentálního BIOS USB | `setup` | Řiď se nabídkou instalátoru a ověř cílový oddíl před potvrzením |

Pro první instalaci na kompatibilním x64 UEFI hardwaru použij cestu ověřenou v QEMU: **UEFI USB → prázdný SATA disk s MBR**. Eee PC používá Legacy BIOS: nejdřív ověř start a vstup bez instalace, nepoužívej režimy setup určené výhradně pro UEFI. Fyzickou instalaci na Eee PC je teprve nutné kvalifikovat. CI #117 ověřilo také obě varianty přeinstalace GPT; fyzické testování GPT však zbývá. GPT instalační profil má navíc limit kapacity 2³¹−1 sektorů po 512 B, přibližně 1 TiB; nejde o limit formátu GPT obecně. UEFI může fungovat s MBR i GPT, pokud je přítomný použitelný EFI systémový oddíl.

1. Nabootuj z instalačního obrazu odpovídajícího režimu firmware. Pro nativní UEFI postupy u příkazu z tabulky dosaď pouze skutečně potvrzený cíl. Jako argument nedávej zařízení oddílu, např. `/dev/c0d0p0s0`.
2. Přečti varování, zkontroluj disk a zadej přesné jméno zařízení pouze tehdy, když souhlasí. Projdi nabídky velikostí a instalaci sad. Pokud instalátor odmítne neprázdný nebo připojený disk, **neobcházej ochranu**.
3. Po dokončení vypni VM nebo počítač, odeber instalační USB či ISO a zvol v UEFI start z cílového SATA SSD. Nabootování z instalátoru není totéž co nabootování z disku.
4. Přihlas se. Spusť `id -u`, `uname -a` a `mount`. Zkontroluj, že `/`, `/usr` a `/home` jsou na očekávaném disku, ne v dočasném instalačním prostředí. Zaznamenej, zda nezávisle fungoval obraz i klávesnice.

## 5. Přeinstalace nativní UEFI instalace

**Zálohuj `/home` i další data mimo cílový disk, a to i pro volbu R.** Přeinstalace není obecná migrace schématu oddílů, není duální boot a není zálohovací mechanismus. Nespouštěj ji z právě nainstalovaného systému; použij instalační médium s odpovídající verzí.

1. Nabootuj z USB nebo UEFI instalačního média. Cíl nesmí být připojený k souborovému systému. Zkontroluj původní rozložení a stav odpovídajícího testu.
2. Pro existující, nativně připravený UEFI disk použij `setup -U /dev/c0d0` **jen když je `c0d0` skutečně cílový disk**. Instalační skript sám ověřuje popis oddílů a typ nativního profilu. Nepoužívej tento režim k převodu MBR ↔ GPT.
3. Pokud instalátor nabídne **R**, přeinstaluje systémové oblasti a má zachovat `/home`. **F** zformátuje i `/home`. U nativního GPT ponechávají obě volby geometrii oddílů. Pokud instalátor stávající rozložení nebo `/home` nedokáže ověřit, zastav se místo volby F.
4. Po dokončení ověř boot bez média, mounty a podle volby i zachování nebo odstranění vlastního kontrolního souboru v `/home`. Při selhání aktualizace EFI oddílu nezaměňuj případnou obnovu původního EFI za obnovu systému a dat.

Instalátor má ve sjednoceném obrazu 96 MiB dodatečného RAM-root prostoru pro úplnou 64MiB zálohu EFI oddílu a dočasná data; nenahrazuje vlastní zálohu na jiném zařízení. Pokud závěrečné odpojení souborových systémů opakovaně hlásí `Device busy`, instalátor ukončí operaci s chybou a nedokončí publikaci EFI. Neodpojuj oddíly násilně.

Pro postupné fyzické ověření startu a instalace použij [QA checklist Eee PC](EEE1000H-QA.cs.md).
