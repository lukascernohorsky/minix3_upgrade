# Ověření v QEMU a GitHub Actions

[English](TESTING.md) | **Čeština**

[README](../../README.cs.md) · [Sestavení](BUILD.cs.md) · [Instalace](INSTALL.cs.md) · [Diagnostika](TROUBLESHOOTING.cs.md)

Nejdřív ověř skutečný start ze zvoleného obrazu. Pro důkaz funkční instalace založ prázdný disk, nainstaluj systém a až pak spusť nový virtuální stroj bez instalačního média. Nepoužívej přímé načtení jádra pomocí `-kernel`; přeskočil bys zavaděč.

## Příprava

Příkazy níže spouštěj v Bashi z kořene repozitáře, s obrazy ze stejného sestavení. Při použití stažených artefaktů je nejprve rozbal a zkontroluj jejich SHA-256. Referenční příkazy jsou pro QEMU na Ubuntu. Jinde nastav skutečné cesty k odpovídajícímu páru OVMF CODE/VARS stejné varianty a velikosti. Šablonu VARS nekopíruj z běžící VM ani ji nedávej QEMU k přímému zápisu.

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
work=$(mktemp -d)
echo "Výsledky testů: $work"
fw_code=/usr/share/OVMF/OVMF_CODE.fd
fw_vars=/usr/share/OVMF/OVMF_VARS.fd
test -r "$fw_code"
test -r "$fw_vars"
```

Pracovní adresář se ponechává kvůli důkazům. Po vyhodnocení odstraň jen tento konkrétní dočasný adresář.

## 1. BIOS a UEFI z hotových obrazů

```bash
MINIX_BOOT_JOBS=1 python3 releasetools/test_minix_bios.py

cp "$fw_vars" "$work/hdd-vars.fd"
python3 releasetools/test_minix_uefi.py minix_x86_uefi.img \
  "$fw_code" "$work/hdd-vars.fd" "$work/uefi-hdd"

cp "$fw_vars" "$work/cd-vars.fd"
python3 releasetools/test_minix_uefi.py --cdrom minix_x86_uefi.iso \
  "$fw_code" "$work/cd-vars.fd" "$work/uefi-cd"
```

Testovací skript očekává sériový profil dodávaný výchozím buildem. Pro stejnou přísnost kontroly předání ACPI a inicializace RTC jako v aktuálním CI můžeš před spuštěním skriptů nastavit `export MINIX_REQUIRE_UEFI_ACPI=1 MINIX_REQUIRE_RTC=1`. Zkoušku skutečné UEFI instalace z ISO a ochrany před nechtěným přepsáním disku provede:

```bash
mkdir -p "$work/cd-install"
TMPDIR="$work" bash releasetools/ci_test_minix_uefi_install.sh \
  minix_x86_uefi.iso "$fw_code" "$fw_vars" "$work/cd-install"
```

## 2. Čistá instalace z USB na SATA/AHCI

Sériový USB obraz umožní automatizovanému testu použít skutečné interaktivní `setup`. Cíl musí být nový 4GiB raw soubor, ne skutečné zařízení. Test instaluje bez CD, pak spustí MINIX pouze z výsledného disku.

```bash
truncate -s 4G "$work/sata.img"
cp "$fw_vars" "$work/install-vars.fd"
python3 releasetools/test_minix_uefi.py \
  --install-to "$work/sata.img" --usb-install minix_x86_usb.img \
  "$fw_code" "$work/install-vars.fd" "$work/usb-install"

cp "$fw_vars" "$work/installed-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci "$work/sata.img" \
  "$fw_code" "$work/installed-vars.fd" "$work/installed-ahci"
```

`--installed --ahci` ověřuje přihlášení a nainstalované prostředí, včetně POSIX testů. Pro samostatný test čisté GPT instalace vytvoř **jiný** prázdný soubor a přidej `--gpt` jak k instalačnímu, tak k následnému příkazu pro boot z disku. `--storage-only` je užší test datových cest a nesmí se vydávat za plnou regresní sadu.

### Obrazová konzole

```bash
cp "$fw_vars" "$work/display-vars.fd"
python3 releasetools/test_minix_uefi_display.py minix_x86_usb_display.img \
  "$fw_code" "$work/display-vars.fd" "$work/usb-display"
```

Toto ověří viditelný start a vstup přes emulovanou klávesnici. CI navíc ověřuje obrazový profil nainstalovaného SATA disku. Používá instalační kopii EFI oddílu z obrazu testovaného USB, nasazenou na jednorázový nainstalovaný disk prostřednictvím `--replace-test-esp`. Nejde o ověření vestavěné klávesnice notebooku ani USB HID ovladače na fyzickém stroji.

## 3. Přeinstalace a start po přemístění disku

Skript si pro každý příkaz založí **svůj vlastní** dočasný disk a provede první instalaci, kontrolní start, přeinstalaci a start po přemístění disku. Nespouštěj tyto testy na fyzickém úložišti. Používají šablonu OVMF VARS, kterou si skript interně kopíruje.

```bash
TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/mbr-reinstall"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/gpt-reinstall-R"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall --full-reinstall minix_x86_usb.img \
  "$fw_code" "$fw_vars" "$work/gpt-reinstall-F"
```

První příkaz ověřuje MBR, druhý GPT se zachováním `/home`, třetí GPT s formátováním `/home`. Při ověřování přechodu mezi dvěma skutečnými verzemi lze u režimu `--reinstall` použít `--upgrade-from` se starším kompatibilním USB obrazem; samotné výše uvedené příkazy ověřují přeinstalaci stejného sestavení.

## 4. Samostatná diagnostika běhu programů

Pokud projde boot, ale padá `cc`, `ldd` či testy správy paměti, opakuj jen zvolený test na nainstalovaném SATA obrazu:

```bash
cp "$fw_vars" "$work/runtime-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci \
  --runtime-check cc-version --runtime-memory 2048 "$work/sata.img" \
  "$fw_code" "$work/runtime-vars.fd" "$work/cc-version"
```

Další kontroly v úplném workflow: `ldd-cc`, `compile-run`, `isolation`, `vm-prefix`, `vm-range` a `vm-unmap-ownership`. Každé opakování dej vlastní logovací adresář a čerstvou kopii VARS. Tyto kontroly nejsou náhradou za instalaci nebo test obrazu s displejem.

## 5. Vyhodnocení GitHub Actions

- [Pinned workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/401ace0f86cfabc7d709392b933dbd2db7086222/.github/workflows/minix-e2e.yml) spouští úplný režim ve větvi `test/full-e2e`. Pokud je tato verze workflow dostupná pro ruční spuštění, režim zapne i vstup `full=true`. V běžných větvích se výběr testů může lišit. Ruční spuštění z rozhraní závisí na tom, zda je workflow na výchozí větvi repozitáře.
- V [referenčním úplném běhu #74](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50528701384/job/155910086454) je pro přijetí nutné ověřit jednotlivě: BIOS/UEFI/CD a instalaci, USB → SATA a start bez USB včetně kontroly konzole a programů, MBR přeinstalaci, GPT R a GPT F. Krok **Require every full-suite test to pass** nesmí být přeskočen. Výsledek `skipped` není úspěch.
- `minix-build-diagnostics` obsahuje logy z kompilace, startu, konzolí a testů. Poznamenej si první chybující krok, commit, testovací profil a výstup. Úspěch staršího běhu nelze automaticky přenést na jiné sestavení nebo jiný řadič.
- Na fyzickém PC potvrď zvlášť boot z USB bez instalace, grafický výstup, vstup z klávesnice, rozpoznání SATA SSD, instalaci a následný start bez instalačního média.
