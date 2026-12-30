# Ověření v QEMU a GitHub Actions

[English](TESTING.md) | **Čeština**

[README](../../README.cs.md) · [Sestavení](BUILD.cs.md) · [Instalace](INSTALL.cs.md) · [Diagnostika](TROUBLESHOOTING.cs.md) · [VirtIO](VIRTIO.cs.md)

Nejdřív ověř skutečný start ze zvoleného obrazu. Pro důkaz funkční instalace založ prázdný disk, nainstaluj systém a až pak spusť nový virtuální stroj bez instalačního média. Nepoužívej přímé načtení jádra pomocí `-kernel`; přeskočil bys zavaděč.

## Kontrola migrace x86 k 26. 12. 2026

Na Linuxu x86-64 s GCC, AddressSanitizerem, GNU timeout a podporou
32bitových procesů spusť z kořene stromu následující příkaz.

```sh
sh releasetools/test_netbsd11_models.sh
```

Pokud host nemá podporu IA32, použij před příkazem
`ELF32_RUNNER=qemu-i386` s nainstalovaným qemu-user. Volba
`ELF32_RUNNER=compile` vypíše SKIP a slouží jen k místní diagnostice.
V CI požaduj všech sedm PASS. Samostatnou kontrolu spouští push na
`qa/netbsd11-models-*`. Stejný skript je součástí předběžné kontroly
amd64 Clang i i386 E2E. Testy nepřidávají závislosti do obrazu.

| Oblast | Co se skutečně ověřuje |
| --- | --- |
| NetBSD libc | Přenositelné zdroje z common/lib/libc/string a lib/libc/string. Pro každý datový model a optimalizaci proběhne 12 544 kombinací memmove s kontrolou celého bufferu. Dále memmem, strnstr, strnlen, strlcpy, strlcat, wcslcpy, wcslcat, wmemmove a swab. |
| MINIX libtimers | Skutečné funkce tmrs_settimer, tmrs_clrtimer a tmrs_exptimers. Přechod přes nulu 32bitových hodin, změna termínu, zrušení a nové nastavení z callbacku. |
| Hostitelské kontroly | Verze serializace libcurses podle shlib_version, přesná kapacita wcslcat pod ASan a zápis segmentů VFS s náhradou kopírování a souboru v paměti. Při chybě čtení celé a poslední částečné stránky původně vzniklo 21 místo 32 bajtů. Test kontroluje i pozici následujícího segmentu. |

Čtyři binárky ELF32/ELF64 s -O2 a -Os používají minimální náhradní
hlavičky, vlastní pomocné funkce a ukončení procesu přes Linux. Rozdílné
optimalizace pokrývají dvě implementace v bcopy.c. Skutečné SDK, výběr
assembleru, dynamický linker, běh serverů a instalaci je třeba ověřit zvlášť.

### Stav a hranice architektury

- i386 na `d09b027` má [19 úspěšných úloh v CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
  včetně BIOS, UEFI, instalací a reinstalací, přesunu disku, VirtIO, SMP a balení.
  Tento výsledek předchází opravám v této změně. EFI x64 zavádí 32bitové jádro.
- U amd64 pozdější [PR #468](https://github.com/lukascernohorsky/minix3_upgrade/pull/468)
  překládá 166/166 sledovaných zdrojů služeb, libsys a libexec v obou IPC
  profilech. [PR #469](https://github.com/lukascernohorsky/minix3_upgrade/pull/469)
  přidává nativní procesní a FPU struktury a [PR #470](https://github.com/lukascernohorsky/minix3_upgrade/pull/470)
  skutečnou konstrukci GDT/TSS/IDT (203 lokálních hostitelských kontrol).
  Pozdější experimentální [PR #499](https://github.com/lukascernohorsky/minix3_upgrade/pull/499)
  prošel [CI #9](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52079105667) s nativními
  procesními tabulkami, plánovačem, IPC a PIT v monitoru QEMU CPL3.
  Jde o experimentální boot jádra, nikoli kompletní nativní vydání
  se startem RS/VM/VFS, přihlášením či instalovaným systémem ELF64.
- Nejnovější výběrové [běhy i386](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52014925104)
  a [amd64](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52014930429)
  ověřily oba datové modely. Tento sloučený i386/amd64 kandidát zachovává
  novější skutečnou smyčku core dumpu. Upravený test ověřuje p_filesz
  proti p_memsz, nulování celých i posledních částečných chybějících
  stránek, přesné adresy a délky kopií, segment bez souborových dat a
  adresu nad 4 GiB. Původní smyčka testem neprojde. Lokálně prošlo pět
  markerů, obě ELF32 varianty se přeložily; tento host je neumí spustit.
  Předchozí výběrový i386 hosted běh ověřil všech sedm markerů;
  nový kombinovaný kandidát vyžaduje čerstvé ověření všech sedmi.

### Doporučení podle priority

1. **P0 – ABI a bezpečnost.** Zachovat i386 na 8 + 56 B. Pro amd64 vynutit
   oddělené SDK, objekty a obrazy pro 56 a 120 B dat. Vedle kontrol v
   ipc_wire.h a ipc.h ověřit na hranici jádra shodu profilu při startu,
   nulování nevyužitých polí a odmítnutí zaniklého endpointu a odvolaného
   grantu po restartu služby. Zachovat přidělování m_source jádrem.
2. **P0 – stabilita.** V minix/servers/vfs/coredump.c doplnit zpracování
   výsledku read_write ve write_buf a ověřit krátký zápis a plný disk.
   V testovací VM během I/O restartovat ovladač pod RS, zaznamenat návrat
   klienta, uvolnění DMA a grantů a čas obnovy. Ověřit i opakované selhání
   s čekáním podle r_backoff v rs/manager.c. Na fyzickém stroji použít
   samostatný testovací disk a nezávislý záchranný start.
3. **P1 – výkon.** mini_send v minix/kernel/proc.c při blokování prochází
   frontu odesílatelů až na konec. Změřit přímé předání a fronty 1/8/32
   klientů při stejném CPU a sestavení. Porovnat propustnost, p50, p99,
   p99,9 a maximum. Případný ukazatel na konec vyžaduje test odpojení,
   zrušení a selektivního příjmu. Zarovnání na 16 B v amd64 ipc.h
   nezaručuje začátek na hranici 64 B. Výběr profilu podložit měřením.
4. **P1 – reálný čas.** sched/schedule.c po vyčerpání kvanta snižuje
   prioritu a každých 5 s ji postupně obnovuje. kernel/clock.c volá
   tmrs_exptimers na BSP a tmrs_exp.c zpracuje všechny splatné callbacky.
   Změřit zpoždění IRQ → ovladač → služba → klient a počet zmeškaných
   termínů při souběhu časovačů, diskové a síťové zátěži na hardware.
   Nejdříve omezit práci v callbacku a přesunout delší práci do služby.
   Volitelnou politiku s pevnou prioritou, rozpočtem CPU a omezením
   inverze priorit ověřit také proti hladovění RS a VM. Hard real-time
   vyžaduje prokázanou horní mez blokování a odezvy.

## Příprava

Příkazy níže spouštěj v Bashi z kořene repozitáře, s obrazy ze stejného sestavení. Při použití stažených artefaktů je nejprve rozbal a zkontroluj jejich SHA-256. Referenční příkazy jsou pro QEMU na Ubuntu. Jinde nastav skutečné cesty k odpovídajícímu páru OVMF CODE/VARS stejné varianty a velikosti. Šablonu VARS nekopíruj z běžící VM ani ji nedávej QEMU k přímému zápisu.

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
work=$(mktemp -d)
echo "Výsledky testů: $work"
fw_code=/usr/share/OVMF/OVMF_CODE_4M.fd
fw_vars=/usr/share/OVMF/OVMF_VARS_4M.fd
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

Testovací skript používá sériovou konzoli. U jednotného USB obrazu vybere odpovídající režim v nabídce. Pro stejnou přísnost kontroly předání ACPI a inicializace RTC jako v aktuálním CI můžeš před spuštěním skriptů nastavit `export MINIX_REQUIRE_UEFI_ACPI=1 MINIX_REQUIRE_RTC=1`. Zkoušku skutečné UEFI instalace z ISO a ochrany před nechtěným přepsáním disku provede:

```bash
mkdir -p "$work/cd-install"
TMPDIR="$work" bash releasetools/ci_test_minix_uefi_install.sh \
  minix_x86_uefi.iso "$fw_code" "$fw_vars" "$work/cd-install"
```

## 2. Čistá instalace z USB na SATA/AHCI

Jednotný USB obraz umožní automatizovanému testu použít skutečné interaktivní `setup`. Cíl musí být nový 4GiB raw soubor, ne skutečné zařízení. Test instaluje bez CD, pak spustí MINIX pouze z výsledného disku.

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
python3 releasetools/test_minix_uefi_display.py minix_x86_usb.img \
  "$fw_code" "$work/display-vars.fd" "$work/usb-display"
```

Toto ověří viditelný start a emulovanou klávesnici ze stejného obrazu. Pro test nainstalovaného SATA disku uspokojivě dokonči čistou instalaci z části 2, pak použij oddělenou kopii:

```bash
cp --sparse=always "$work/sata.img" "$work/sata-display.img"
cp "$fw_vars" "$work/sata-display-vars.fd"
python3 releasetools/test_minix_uefi_display.py --sata "$work/sata-display.img" \
  "$fw_code" "$work/sata-display-vars.fd" "$work/sata-display"
```

Nejde o ověření fyzické klávesnice ani USB HID.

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

## 5. Rozšířené testy

Pro obraz sestavený s SMP (viz návod na sestavení) a čistý nainstalovaný SATA disk:

```bash
python3 releasetools/qa_minix_runtime.py --additional-only --smp \
  "$work/sata.img" minix_x86_uefi.img "$fw_code" "$fw_vars" \
  "$work/extended-runtime"
```

Ověřuje statické sestavení v MINIXu, C++, paralelní VM, skutečný restart služby random, ACPI vypnutí, SMP 2/4/8 CPU a SMP zátěž. Služba random může po restartu vracet dočasné EAGAIN, dokud nenasbírá dost entropie; test čeká omezeně a neobchází kontrolu.

## 6. Vyhodnocení GitHub Actions

- [Ověřené workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/d09b02788905222dfb03b734664ea35222aa2b03/.github/workflows/minix-e2e.yml) na `test/full-e2e` nebo s ručním `full=true` vybírá všech 19 úloh, včetně rozšířených testů, BIOS USB a VirtIO. Ubuntu 24.04 používá odpovídající dvojici 4 MiB OVMF CODE/VARS; první pokus o kvalifikaci #107 se zastavil před překladem.
- BIOS, samostatný UEFI HDD a sekundární UEFI instalace běží paralelně nad jedním sestavením. Samostatná primární UEFI úloha nejprve spustí ISO, poté provede nezávislé odmítnutí bez potvrzení a skutečnou instalaci. Exportuje pouze úspěšně nainstalovaný čistý disk; následné úlohy IDE, AHCI a odmítnutí partitioned/mounted si stáhnou vlastní 4 GiB snímek s kontrolou kontrolních součtů. IDE ověří úložiště i plný běh, plný AHCI nadále závisí na úspěšném startu úložiště; každé odmítnutí používá zvláštní zapisovatelnou kopii. Následná úloha ověří, že původní privátní snímek zůstal nezměněný. Selhání instalace snímek neexportuje; selhání odmítnutí bez potvrzení umožní následnou diagnostiku po úspěšné skutečné instalaci, ale neprojde acceptance. Ostatní samostatné úlohy jsou USB→SATA, MBR, GPT R/F, SATA běh programů, obě obrazové konzole a rozšířené testy. Krok **Require each selected MINIX test lane** nyní vyžaduje všechny tři skupiny bootu (`boot`, `uefi-primary-install`, `uefi-primary-followup`) včetně všech členů matic. `skipped` není úspěšně provedený test. Úplný plán má 23 úloh místo 19, žádný scénář nebyl odstraněn a časové limity se nezkrátily.
- Předchozí kompletní CI #127 (19/19, stable/master `6677cd4997a20e1d7e8da90b09ed70b63314c8cc`) naměřilo 1 684 s sekvenční primární UEFI úlohy, 1 426 s cross-tools a 1 564 s release. Nová kritická cesta je start ISO/instalace a nejdelší samostatně spuštěná následná úloha, včetně přenosu snímku a fronty; skutečnou úsporu ověří až další hostované CI. Zůstává referenční QEMU TCG, stejná dvojice OVMF a guest testy. Identita cache ani ověřování se neoslabují: konzervativní klíče zahrnují změnu workflow, inventář hosta a přesné zdroje, proto první běh po změně může znovu sestavit toolchain. Další běh ze stejné integrační větve může použít pouze přesný ověřený toolchain cache s dosavadní kontrolou klíče a spustitelných souborů; plné CI nadále nepoužívá cache hotových release obrazů. Změny runneru/hosta nebo vyřazení cache mohou vynutit nové sestavení.
- [Referenční CI #105](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51322905113) prošlo 19/19 na `ef00fc4`; [#106](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51347132384) prošlo všechny testy OS i acceptance, avšak balení bylo zrušeno. [#107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) selhalo při kontrole matice přeinstalace před překladem (očekávané `OVMF_CODE.fd`/`OVMF_VARS.fd`, skutečná dvojice `_4M.fd`). Acceptance správně selhala a běhové testy byly v #107 přeskočeny. Po opravě testu prošlo [CI #108](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51468138953) všemi 19 úlohami na `a205a77` včetně finální acceptance a balení a stalo se stabilním bodem `stable/ci-2026-12-24-108`. Poté [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) prošlo všemi 19 úlohami na `490ccdc`, včetně experimentálního BIOS USB/Atom N270, obou větví VirtIO, acceptance a balení, a stalo se bodem `stable/ci-2026-12-24-109` (předchozí reference stable/master). [CI #110](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51760681576) potom prošlo 19/19 na 49265029 a stalo se předchozí referencí stable/master. [CI #111](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51811988181) se zastavilo na zastaralém předtestu; [CI #112](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51813973685) na chybě inicializace struktury v cílovém Clangu. Po obou opravách [CI #113](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51819246357) prošlo 19/19 na `02bdacd1` včetně 27 skupin předtestu, všech povinných běhových úloh a balení obrazů. Stalo se předchozí referencí stable/master (`stable/ci-2026-12-25-113`). [CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051) selhalo na typu callbacku DDEKit po sestavení a instalaci produkční libc. Po opravě volání bez změny jeho ABI [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161) prošlo 19/19 na `0f8d55b`, včetně všech pěti kontrol integrity sestavení, acceptance a balení. Stalo se předchozí referencí stable/master (`stable/ci-2026-12-26-115`). [CI #116](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51947463282) přeložilo a nainstalovalo release, ale odmítlo chybějící položku utility_helpers.h v seznamu release. [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) prošlo všemi 19 úlohami na `d09b027` po opravě minix-comp a doplnění časné přesné kontroly hlaviček. Šlo o dřívější referenci stable/master (`stable/ci-2026-12-26-117`). Poslední ověřený stabilní bod je CI #127 výše; toto nové rozdělení zatím nepředstavuje hostovanou kvalifikaci. Fyzické Eee PC a boot guestu v bhyve/Xen zatím ověřeny nebyly.
- Logy jsou v `minix-build-diagnostics` a jednotlivých `minix-*-diagnostics` (např. `minix-boot-bios-diagnostics`, `minix-boot-uefi-diagnostics` (samostatný HDD), `minix-uefi-primary-install-diagnostics`, `minix-uefi-primary-{ide,ahci,guards}-diagnostics`, `minix-extended-runtime-diagnostics`). Zapiš první skutečnou chybu, commit, testovací režim a výstup.
- Fyzické PC vyžaduje samostatné ověření bootu, klávesnice, obrazu, SATA a instalace se startem bez média.

## Pořadí ověřování virtualizace

1. **QEMU** zůstává povinným referenčním prostředím (SeaBIOS/OVMF, IDE/AHCI, stávající VirtIO a síťové testy). Podmínkou úspěchu je nativní boot a po instalaci boot bez instalačního média.
2. **bhyve na FreeBSD**: porovnat stejný ověřený UEFI HDD obraz v oddělených dočasných kopiích, nejprve s jedním a následně dvěma vCPU. Porovnat kompatibilní VirtIO s emulovaným AHCI. Zdrojový obraz není připojen pro zápis. Pro AHCI musí bootovací volba MINIXu obsahovat `ahci=yes`; launcher ji sám nemění. Ověřit skutečné mounty, login, I/O, počet CPU a vypnutí, nejen zobrazení firmware.

   ```sh
   sudo sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
   sudo sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 2 ahci-hd
   ```

   Viz [bhyve(8)](https://man.freebsd.org/cgi/man.cgi?apropos=0&query=bhyve&sektion=8).
3. **Xen HVM**: nejprve emulované IDE a SeaBIOS, poté AHCI a OVMF; vybrat odpovídající obraz a bootovací parametr řadiče. Generátor připraví soukromou zapisovatelnou kopii bez síťových karet nebo passthrough, s VNC pouze na loopback. Doménu nespouští:

   ```sh
   python3 releasetools/prepare_minix_xen.py minix_x86.img /tmp/minix-xen-bios
   python3 releasetools/prepare_minix_xen.py minix_x86_uefi.img /tmp/minix-xen-uefi --firmware ovmf --controller ahci --cpus 2
   ```

   Zkontrolovat vygenerovaný `minix.cfg` před spuštěním `xl create /tmp/minix-xen-bios/minix.cfg` v řídicí doméně Xen. Použít lokální VNC nebo sériovou konzoli a zaznamenat boot i runtime testy. Dočasnou kopii odstranit až po zastavení domény. Viz [konfigurace Xen HVM](https://xenbits.xen.org/docs/4.19-testing/man/xl.cfg.5.html) a [syntaxe disku](https://xenbits.xen.org/docs/4.17-testing/man/xl-disk-configuration.5.html). Xen PV/PVH vyžaduje samostatnou podporu hostovaného systému, nejde o její implementaci.
4. Další BSD hypervizory: nejprve použít stejné kontroly bootu, systémového disku, I/O a obnovy služeb, teprve poté přidat jejich vlastní CI úlohu.

Host testy přípravy prostředí bhyve a Xen se spouštějí v běžném CI. Nenahrazují skutečný boot na FreeBSD nebo Xen hostiteli; tato změna jej zatím neověřila.

## Lokální předtest offline diagnostik ovladačů

Na vývojovém hostu x86-64 s C překladačem a podporou UBSan, GNU
binutils a zdrojovými hlavičkami MINIXu spusťte:

```sh
sh releasetools/test_offline_driver_diagnostics.sh
sh releasetools/test_offline_driver_diagnostics.sh --amd64-tree ../minix-amd64-port
```

Stejný CPU-only předtest 27 skupin je povinný i v plném Ubuntu CI před
sestavením. Obsahuje metadata USB2, ACPI baterie/adaptéru/víka/teplot,
Elantech, HDA, GMA945 a Ralink, reporty USB2 audio/kamera/napájení a HDA
v běžném režimu a pod UBSan, kontrolu cílových objektů i386, kontrolní
součty obrazů a konzistenci ručního záznamu Eee PC. Volitelný strom
nativních hlaviček amd64 přidává kontrolu cílových ELF64 objektů;
bez něj hostitelské ELF64 testy nejsou nativní sestavení. Při první
chybě končí. Nepoužívá hardware ani VM a nekvalifikuje fyzické ovladače,
boot hostovaného systému ani celý release. ALE, NVMe a trace zůstávají
samostatnými povinnými kontrolami. Regresní test podmínky verze FreeBSD
také běží v tomto harnessu, nekvalifikuje však host FreeBSD.

## Sestavení na hostu FreeBSD

Samostatný experimentální build MINIX i386 na FreeBSD 15.2-RELEASE amd64
popisuje [BUILD](BUILD.cs.md#experimentální-nativní-sestavení-na-hostu-freebsd).
Je volitelný, nemění ověřených 19 úloh Ubuntu a úspěšnost nativního
sestavení na FreeBSD potvrzuje až skutečný běh.

## Sestavení na Debianu 13

Volitelná úloha pro prostředí Debian 13 amd64 sdílí fáze i386 buildu
s FreeBSD; viz [BUILD](BUILD.cs.md#experimentální-sestavení-na-debianu-13).
Nemění koncové testy na Ubuntu.

Úroveň `preflight` na obou hostech testuje shell a skutečné nativní C/C++
programy ELF64. Nejde o sestavení MINIXu; bootstrap a další fáze jsou
samostatné kontroly.

Kontrola Elantech v offline předtestu také spouští `elantech-report`
s pevnými názornými profily v běžném režimu a s UBSan. Pokud jsou
dostupné hlavičky, prověří částečný link cílových ELF32/ELF64 objektů.
Touchpad ani pohybové události se nepoužívají.

Jednotlivé nástroje je stále možné spustit samostatně mimo souhrnný preflight:

```sh
make -C releasetools/usb2-power-report check
sh releasetools/test_gma945_metadata.sh --amd64-tree ../minix-amd64-port
GMA945_UBSAN=1 sh releasetools/test_gma945_metadata.sh --amd64-tree ../minix-amd64-port
```

[Nástroj pro napájení USB](../../releasetools/usb2-power-report/README.md)
a [nástroj GMA945](../../releasetools/gma945-report/README.md) popisují pouze
syntetické profily. Vývojové testy nemění kvalifikaci stable #117 ani
nenahrazují úplné CI přesného integrovaného kandidáta.

Fyzický Eee PC: [QA checklist](EEE1000H-QA.cs.md).

Integrita testů: full CI nezávisle vyžaduje všechny běhové větve
a plán balení obrazů, i když je výstup výběru syntakticky platný,
ale neúplný. Testy acceptance používají syntetické výsledky včetně
vynechaných větví, přeskočených/selhaných/zrušených úloh a cíleného USB.
Po instalaci BIOS se vyžadují skutečné MFS mounty /, /usr a /home;
UEFI USB instalátor musí hlásit bootramdisk=1. Balení selže při chybějícím
kterémkoli ze čtyř povinných raw obrazů. Tyto kontroly zahrnovalo plně úspěšné CI #117 (19/19).

### Evidence nainstalovaného SATA obrazu (navržená brána i386 CI)

U čisté instalace USB → SATA (4 GiB) hostitelský ověřovač čte MBR
celého obrazu, vnořenou tabulku oddílů root/home/usr, metadata MFS V3
(bloky 4096 bajtů, očekávaná geometrie, alokovaný kořenový inode a jeho
první alokovaná adresářová zóna, `.` a `..`) a porovnává všech 64 MiB
nainstalovaného ESP bajt po bajtu s obsahem stejného release ISO.
Kontrola se provádí před uložením instalačního snapshotu i po obnovení
pro stávající běhové a obrazové testy. Obraz nepřipojuje ani do něj
nezapisuje, neotevírá skutečná zařízení a nenahrazuje úplný fsck, boot
hostovaného systému ani kvalifikaci fyzického zařízení.

```sh
sh releasetools/test_verify_minix_installed_sata.sh
# Volitelně skutečný hostitelský formátovač MINIX, zapisující pouze zkušební soubory:
MFS_MKFS=/absolutni/cesta/k/host/mkfs.mfs sh releasetools/test_verify_minix_installed_sata.sh
```

Kladný test na běžném souboru není skutečná instalace hostovaného
systému. Poslední stable i386 #123 (19/19) nové ověření ještě neobsahoval;
je nutné jej kvalifikovat při příštím schváleném úplném CI.

### Kompatibilita ATA/IDE task-file

Aktivní služba `at_wini` pro SATA v kompatibilním IDE režimu zachovává
plné 48bitové LBA a zapisuje vyšší a nižší skupiny rozšířených registrů
ve správném pořadí. Přijímá logické sektory 512 bajtů (včetně 512e)
a nativní 4096bajtové logické sektory označí za nepodporované namísto
předpokládané geometrie 512 bajtů. Změny neprokazují AHCI, fyzickou
instalaci SSD, dělení disků ani souborové systémy nad 2 TiB.

```sh
ATA_TASKFILE_UBSAN=1 sh releasetools/test_ata_taskfile.sh
```

Test sestavuje produkční jádro task-file, provádí běžné kombinace příkazů,
počtů sektorů a adres, napodobený produkční IDENTIFY, CHS/ATAPI a zápisy
registrů a překládá skutečné objekty ovladače i386 UP/SMP proti zvolenému
legacy SDK s 56bajtovým IPC payloadem. Fyzické zařízení neotevírá.
Na hostech, které neumějí spustit ELF32, výslovně nastav
`ATA_TASKFILE_ELF32_COMPILE_ONLY=1`; tato volba samostatný aritmetický
ELF32 test jen slinkuje a neprokazuje jeho spuštění. Úplná CI úloha jej
musí spustit bez této volby.

### Starší USB mass storage (nativní služba i386)

Starší služba USB storage přes DDEKit sdílí architektonicky nezávislé
dekodéry USB2 deskriptorů a pomocné funkce BOT/SCSI pro výběr kompletního
páru bulk IN/OUT přiděleného výchozího rozhraní. Ověřuje dokončení
příkazu, dat i stavu a používá původní logickou 512bajtovou geometrii
READ CAPACITY pro LUN0 nezávisle na vybraném oddílu. Odpojení ruší starou
kapacitu a endpointy; nové médium se identifikuje až po uzavření starých
otevření. Nativní 4Kn a další LUN nejsou v této službě podporované.

```sh
sh releasetools/test_usb_storage_limits.sh
USB_STORAGE_UBSAN=1 USB_STORAGE_TARGET_COMPILE=1 sh releasetools/test_usb_storage_limits.sh
```

Běžné hostitelské testy spouštějí produkční funkce SCSI/BOT a napodobují
URB, enumeraci i callbacky média skutečné služby pouze v paměti. Druhý
příkaz také překládá 12 skutečných objektů ELF32 i386 UP/SMP s legacy
SDK o 56bajtovém IPC payloadu a ověřuje obě částečná slinkování.
Příkazy nepřistupují k fyzickému disku. Úprava neimplementuje rušení
DDEKit URB, které se nikdy nedokončí, a nekvalifikuje fyzický hotplug,
činnost řadiče ani nativní USB boot na Eee 1000H.

## Funkční test HTTP serveru (bozohttpd)

Importovaný NetBSD `libexec/httpd` je součástí běžného sestavení `libexec`.
Výsledný program MINIXu je `/usr/libexec/bozohttpd` s aliasem `httpd`;
produkční makefile připojuje crypt, Lua, math, SSL a crypto. Obě HTTP
položky v dodávaném `/etc/inetd.conf` zůstávají zakomentované. Testy
nespouštějí inetd, nevytvářejí naslouchající socket, nemění konfiguraci
ani neobsluhují vzdáleného klienta. Postfix není součástí (`MKPOSTFIX=no`).

Na sestavovacím hostiteli Ubuntu s překladačem C, make, vývojovými
knihovnami OpenSSL/libcrypt a příkazem `openssl` spusť:

```sh
sh releasetools/test_bozohttpd_host.sh
```

Sestaví se skutečný importovaný kód pomocí přenositelného `Makefile.boot`
(v tomto profilu hostitele je Lua vypnutá). Test ověří GET a HEAD, stav,
přesnou délku a typ obsahu i tělo odpovědi a odmítne sedm neškodných
chybných kontrolních odpovědí. HTTPS využívá soukromý pár Unix socketů,
nový lokální certifikát, ověření protistrany a jména serveru a TLS 1.2
nebo novější. Jde o **ověření hostitele, nikoli HTTPS či Lua v MINIXu**.

Úplné nové sestavení navíc kontroluje připravený i386 program ELF32
spolu s instalačním aliasem. CI instalovaného SATA potom spustí stejný
shellový HTTP test nad skutečným instalovaným MINIXem v již existujícím
běhu hostovaného systému; nepřidává nový start VM. Pro opakování na
jednorázovém obrazu instalovaného systému přidej běžnému UEFI testu
přepínač `--httpd-check`:

```sh
cp "$fw_vars" "$work/httpd-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci --httpd-check \
  "$work/installed-sata.img" "$fw_code" "$work/httpd-vars.fd" "$work/httpd"
```

Nahraď `installed-sata.img` skutečným jednorázovým instalačním diskem
ze stejného sestavení. Úspěch obsahuje `MINIX_BOZOHTTPD_HTTP_OK` a
potvrzený úspěšný návrat testu z hostovaného systému. Samostatný shellový
test lze zkopírovat do instalovaného MINIXu a spustit příkazem
`sh test_bozohttpd_http.sh`, bez spouštění démona. HTTPS, Lua, síťová
komunikace, souběžné požadavky a bezpečnostní kvalifikace v MINIXu
zůstávají samostatnými, zatím neověřenými podmínkami.

Hostitelská kontrola navíc ověřuje syntax šesti startovacích skriptů pomocí
`sh -n`. Prázdná operace v tiché větvi raného času v `etc/rc` opravuje
původně prázdné tělo podmínky, aniž mění výpis startu. Syntaktická kontrola
žádný startovací skript nespouští.

### Diagnostika zápisu VirtIO SCSI

Úplné i386 CI 138 ověřilo síť a RNG pro oba transporty PCI, ale při
vyprazdňování zápisové cache vyhrazeného testovacího virtuálního disku
SCSI nastala chyba I/O a následné čtení selhalo. Počet bajtů z dd není
důkaz dokončení zápisu na disk. Ovladač nyní rozlišuje neúspěšnou fázi
příkazu nebo kopírování pomocí výsledku a velikostí či stavů bez obsahu
dat. Kontroly dokončení, reset a zákaz opakování zápisu se nemění.
Hostitelský test ověřuje i předání chyby běžného zápisu. Skutečné I/O
bude kvalifikováno až po úspěšném čtení v hostovaném systému.
