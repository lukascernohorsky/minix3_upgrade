# Sestavení MINIXu 3 a příprava obrazů

[English](BUILD.md) | **Čeština**

[README](../../README.cs.md) · [Instalace](INSTALL.cs.md) · [Testování](TESTING.cs.md)

## Vyberte cíl sestavení

Pro současné 32bitové sestavení použijte nativní NetBSD způsob
`build.sh -m i386 -a i386`. [Nativní 64bitový port](ARCHITECTURE.cs.md)
se vyvíjí odděleně na `arch/x86_64`; `-m amd64 -a x86_64` je zatím
výslovně nekvalifikovaný cíl. EFI zavaděč x64 není 64bitové jádro.

## 1. Hostitelský systém a zdrojové kódy

Postup níže zachovává dříve ověřený host Ubuntu 22.04 amd64 jako historickou reprodukci. Pro současnou práci zvol ověřené workflow pro Ubuntu 24.04 a commit uvedený na konci oddílu o sestavení obrazů. Ověřené i386 workflow GitHub Actions používá **Ubuntu 24.04 LTS, amd64** s odpovídajícími obrazy OVMF 4 MiB. První pokus na novém hostu, [CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550), se zastavil před sestavením, protože test matice přeinstalace stále očekával staré názvy souborů OVMF. Po opravě testu prošlo CI #108 všemi 19 úlohami na Ubuntu 24.04 včetně acceptance a balení. Cíl je **MINIX i386**. Sestavení řídí shellový `build.sh` a nativní `nbmake`; Python slouží existujícím testovacím a kontrolním skriptům, nikoli výběru cíle nebo řízení sestavení OS. Pro x64 EFI část je potřeba hostitelský 64bitový překladač, binutils a GNU-EFI. Na FreeBSD je pro stejný postup nejjistější Ubuntu ve VM. Nativní FreeBSD sestavení zde není ověřeno; pouhé nahrazení `apt` za `pkg` nestačí, protože příprava obrazů očekává i GNU nástroje.

Připrav dost místa na zdrojový strom, vedlejší adresář s buildem i několik velkých obrazů. Pro celý postup plánuj desítky GiB volného místa; nejde o změřené minimum. K sestavení jsou potřeba stahované závislosti a zdroje Binutils a Texinfo. Nepoužívej `sudo` pro vlastní build.

```bash
sudo apt-get update
sudo apt-get install -y git curl build-essential bison flex gawk texinfo \
  zlib1g-dev libncurses-dev libgmp-dev libmpfr-dev libmpc-dev libssl-dev \
  python3 perl xz-utils bzip2 qemu-system-x86 qemu-utils gnu-efi ovmf xorriso

mkdir -p "$HOME/src/minix-build"
cd "$HOME/src/minix-build"
git clone https://github.com/lukascernohorsky/minix3_upgrade.git
cd minix3_upgrade
git switch --detach 6af8c58f98307fc1b381f20e5032209c0ca05d55
git rev-parse HEAD
df -h . ..
```

Příkazy níže spouštěj z kořene repozitáře v Bashi. Pro novější sestavení zafixuj a zaznamenej požadovaný commit. Pracuj v samostatném adresáři, aby se nesmíchaly různé verze ve společném `../obj.i386`. Při čistém opakování použij nový nadřazený adresář místo mazání neověřené cesty. Na menší VM nastav `JOBS=1`; více paralelních úloh zvyšuje spotřebu RAM.

## 2. Křížové nástroje a release

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
JOBS=2

sh build.sh -O ../obj.i386 -D ../obj.i386/destdir.i386 \
  -m i386 -j "$JOBS" -U -u -V USE_JEMALLOC=no -V HAVE_GOLD=no tools

TOOLS="$PWD/../obj.i386/tooldir.$(uname -s)-$(uname -r)-$(uname -m)/bin"
test -x "$TOOLS/nbmake"
test -x "$TOOLS/nbmakefs"
"$TOOLS/i586-elf32-minix-clang" --version

# Dotažení a příprava Binutils před paralelním sestavením release.
sh external/gpl3/binutils/fetch.sh

# Texinfo 4.8: ověřený zdrojový archiv podle CI #96.
if [ ! -d gnu/dist/texinfo ]; then
  archive=gnu/dist/texinfo-4.8.tar.bz2
  if [ ! -f "$archive" ]; then
    curl --fail --silent --show-error --location --retry 3 \
      https://ftp.gnu.org/gnu/texinfo/texinfo-4.8.tar.bz2 -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
  fi
  printf '%s  %s\n' f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb "$archive" | sha256sum --strict -c -
  sh gnu/dist/fetch.sh
fi
for source in info/makedoc.c lib/xexit.c lib/xmalloc.c lib/xstrdup.c; do
  test -s "gnu/dist/texinfo/$source"
done

sh build.sh -O ../obj.i386 -D ../obj.i386/destdir.i386 \
  -m i386 -j "$JOBS" -U -u -V USE_JEMALLOC=no -V HAVE_GOLD=no \
  -V CONFIG_SMP=yes -V CONFIG_MAX_CPUS=8 release
```

Parametry `CONFIG_SMP=yes` a `CONFIG_MAX_CPUS=8` odpovídají rozšířenému CI #96. První krok vytvoří nástroje jako `nbmake` a cílový Clang. Druhý velký krok sestaví jádro a uživatelské prostředí včetně instalačních sad. Cílový strom je v `../obj.i386/destdir.i386`. Pokud začneš v novém shellu, nastav znovu proměnnou `TOOLS` a `set -euo pipefail`.

## 3. Obrazy pro Legacy BIOS a UEFI

Po úspěšném release, stále z kořene repozitáře:

```bash
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86.img \
  bash releasetools/x86_hdimage.sh
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86.iso \
  bash releasetools/x86_cdimage.sh

sh releasetools/build_minix_efi.sh "$PWD/bootx64.efi"
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86_uefi.img \
  EFI_SIZE=67108864 EFI_BOOTX64="$PWD/bootx64.efi" \
  bash releasetools/x86_hdimage.sh

sh releasetools/build_minix_uefi_iso.sh minix_x86.iso minix_x86_uefi.iso \
  ../obj.i386/destdir.i386/boot/minix/.temp "$TOOLS/nbmakefs"
```

Pro USB je nutné nejprve sestavit UEFI ISO, protože USB skript využívá instalační prostředí a navazuje na stejný release. ISO samo o sobě na flash disk nezapisuj.

## 4. Jednotné instalační USB

CI sestavuje jeden obraz pro oba konzolové režimy. Výstupní `.img` nesmí už existovat.

```bash
MINIX_EFI_CONSOLE=auto bash releasetools/build_minix_uefi_usb.sh \
  minix_x86_uefi.iso minix_x86_usb.img "$TOOLS"
```

Výchozí volba je `auto`: obraz a klávesnice, volba 2 v pětisekundové nabídce přepne na sériovou konzoli, v případě nefunkční grafické konzole se použije sériová. Profil se přenese i do EFI oddílu instalovaného disku. Explicitní režimy `serial` a `display` zůstávají pro diagnostická sestavení; nevytvářej druhý obraz pro běžné testy. Skript přidává 96 MiB pracovního prostoru do instalačního RAM-rootu pro 64MiB zálohu EFI oddílu a další dočasná data. Velikost USB roste podle obsahu release. Nezadávej jako výstup zařízení v `/dev`.

### Experimentální instalační USB pro Legacy BIOS

Eee PC 1000H potřebuje samostatný instalační USB obraz pro Legacy BIOS.
Použij zdrojovou revizi #117 a její ověřené workflow (odkaz níže), nikoli
starší historický checkout výše. Po sestavení jejího i386 release nastav
`TOOLS` na odpovídající cross-toolchain:

```bash
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86_usb_bios.img \
  CROSS_TOOLS="$TOOLS" bash releasetools/x86_usbimage.sh
```

[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) ověřilo samostatný BIOS USB instalační profil Atom
N270/2 GiB a následný start instalovaného IDE disku v QEMU; fyzický stroj
ani nativní USB ovladače dosud ověřeny nebyly. Viz [Eee PC](EEE1000H.cs.md)
a [instalace](INSTALL.cs.md). Na Legacy BIOS nepoužívej UEFI obraz.

## 5. Kontrola výstupu a předání

```bash
file bootx64.efi minix_x86.iso minix_x86_uefi.iso
qemu-img info -f raw minix_x86_uefi.img
qemu-img info -f raw minix_x86_usb.img
sha256sum minix_x86_usb.img > SHA256SUMS.raw
gzip -1 -c minix_x86_usb.img > minix_x86_usb.img.gz
```

Příklad je pro jednotný USB obraz; pro jinou sadu vytvoř soupis s odpovídajícími názvy. Zaznamenej commit a původ obrazu. Kontrolní součet potvrzuje shodu se soupisem, ne nezávislou pravost vydavatele. Po sestavení proveď alespoň [test startu v QEMU](TESTING.cs.md), než obraz použiješ na fyzickém PC.

Zdroj: [workflow referenčního běhu](https://github.com/lukascernohorsky/minix3_upgrade/blob/6af8c58f98307fc1b381f20e5032209c0ca05d55/.github/workflows/minix-e2e.yml) a [skript pro UEFI USB](https://github.com/lukascernohorsky/minix3_upgrade/blob/6af8c58f98307fc1b381f20e5032209c0ca05d55/releasetools/build_minix_uefi_usb.sh).


Poslední plně ověřený bod i386 k 26. prosinci 2026: [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036), commit `d09b02788905222dfb03b734664ea35222aa2b03`, stabilní větev `stable/ci-2026-12-26-117`. Historický postup výše zachovává původní přesný snapshot Ubuntu 22.04; pro současné sestavení na Ubuntu 24.04 použij [ověřené workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/d09b02788905222dfb03b734664ea35222aa2b03/.github/workflows/minix-e2e.yml). Používá stejné shellové cíle `build.sh` pro nástroje a release i386. Samostatné hostitelské testy Debianu a FreeBSD níže jsou volitelné, nejsou součástí referenčních 19 úloh.

## Experimentální nativní sestavení na hostu FreeBSD

Samostatný test hostu FreeBSD 15.2-RELEASE amd64 cílí na MINIX i386,
nikoliv binární soubory FreeBSD ani release MINIXu amd64. V dočasném
checkoutu na FreeBSD nainstalujte předpokládané hostitelské závislosti:

```sh
pkg install bash curl gmake bison flex gawk texinfo gmp mpfr mpc binutils perl5 git
```

Jako běžný uživatel spusťte jednu z postupně náročnějších kontrol:

```sh
sh releasetools/test_freebsd_host_build.sh preflight
sh releasetools/test_freebsd_host_build.sh bootstrap
sh releasetools/test_freebsd_host_build.sh tools
sh releasetools/test_freebsd_host_build.sh release
```

Preflight sestaví a spustí nativní C/C++ programy, ověří ELF64, shell a dočasný adresář. Bootstrap sestaví nativní nbmake a ověří wrapper i386. Úroveň tools navíc skutečně
sestaví křížový toolchain a přeloží cílový objekt ELF32. Release navíc
sestaví a ověří i386 jádro, /bin/sh a instalační sady; nevytváří
bootovací obraz ani nespouští MINIX. Výstupy jsou v izolovaném
dočasném adresáři, který se odstraní. Tools i release připraví zdrojové
stromy Binutils a Texinfo před prvním sestavením křížového toolchainu.
V čistém checkoutu se před rozbalením ověřuje připnutý SHA256 obou
archivů; již připravené stromy se ověřují strukturálně. Preflight ani
bootstrap zdrojové archivy nestahují. Vlastní zapisovatelný build adresář lze zadat
přes `MINIX_FREEBSD_WORK_ROOT`.

GitHub Actions má samostatnou FreeBSD host úlohu pro větev
`test/freebsd-host` s výslovným markerem commitu `[minix-freebsd]`
(spouští pouze tools). Běžné draft a master push ji nespouštějí.
Jakmile je workflow ve výchozí větvi, je možné ručně vybrat preflight, bootstrap,
tools či release. Používá připnutou
[FreeBSD VM akci](https://github.com/vmactions/freebsd-vm/blob/ce0e1b31d546d0c27ad43c9ec18f10bca2487915/action.yml).
Viz [FreeBSD Handbook](https://docs.freebsd.org/en/books/handbook/ports/).
Nativní sestavení na FreeBSD bude potvrzeno až reálným výsledkem CI;
ověřeným referenčním hostem zůstává Ubuntu 24.04.

## Experimentální sestavení na Debianu 13

Samostatná úloha pro uživatelské prostředí Debian 13 amd64 cílí na MINIX
i386. V CI běží v oficiálním kontejneru Debianu na Ubuntu runneru se
sdíleným linuxovým jádrem. Nejde o VM Debianu, boot MINIXu ani release
MINIXu amd64. V dočasném checkoutu na Debianu nainstalujte:

```sh
sudo apt-get update
sudo apt-get install -y git ca-certificates curl build-essential bison flex gawk texinfo zlib1g-dev libncurses-dev libgmp-dev libmpfr-dev libmpc-dev libssl-dev perl xz-utils bzip2 binutils file
```

Jako běžný uživatel spusťte stejné čtyři úrovně jako na FreeBSD:

```sh
sh releasetools/test_debian_host_build.sh preflight
sh releasetools/test_debian_host_build.sh bootstrap
sh releasetools/test_debian_host_build.sh tools
sh releasetools/test_debian_host_build.sh release
```

Preflight ověřuje pouze výchozí nativní překladače C/C++ a jejich spustitelné programy, nikoli výstup MINIXu. Bootstrap kontroluje nativní C a ELF64 nbmake, tools a release kontrolují také C++.

Společný shellový skript používá unikátní dočasný výstup; volitelně
nastavte `MINIX_DEBIAN_WORK_ROOT`. Tools i release připraví a ověří archivy
před sestavením křížového toolchainu; preflight ani bootstrap je nestahují. Push do `test/debian-host` vyžaduje marker
`[minix-debian]` a výchozí úrovní je tools. Ruční výběr úrovně bude
možný po začlenění workflow do výchozí větve. Běžné draft a master push
tuto úlohu nespouštějí. Bootstrap je samostatná kontrola; toolchain
a release vyžadují skutečné ověření. Referencí pro plné sestavení a
boot zůstává Ubuntu 24.04.

**Minimální FreeBSD pro testy:** běžící jádro i instalovaný userland musí
být 15.2-RELEASE nebo novější RELEASE (patch level je povolen).
Oba skutečné příkazy `freebsd-version` musí úspěšně skončit před testem.
STABLE/CURRENT, předběžná vydání a starší verze nekvalifikují test.
[vmactions v1.6.1](https://github.com/vmactions/freebsd-vm/releases/tag/v1.6.1)
podporuje 15.2; skutečný běh upravené hostitelské úlohy zatím čeká.

## Experimentální ověření nativního nástrojového řetězce x86

Ve vývojovém kandidátu AMD64 má jednotné sestavovací rozhraní samostatnou
operaci pro ověření nástrojového řetězce, nikoli vydání systému:
```sh
# Použijte již stažený archiv zdrojů Binutils 2.23.2.
MINIX_BINUTILS_ARCHIVE=/absolutni/cesta/binutils-2.23.2.tar.bz2 \
  sh build.sh -m amd64 -a x86_64 -O ../novy-minix-toolchain -j 4 amd64-toolchain
```
Nadřazený adresář musí existovat a cílový adresář nesmí existovat.
Skript ověří SHA-256 archivu, sestaví nbmake ze zdrojového stromu,
oba cílové nástrojové řetězce Binutils a skutečný Clang ze zdrojů
projektu a vyžaduje úspěch nativních testů komponent a archivů. Nic
nestahuje, neinstaluje do hostitelského systému a nespouští cílové programy.
Překladač je společný oběma profilům IPC; nativní testy archivů samostatně
ověřují ELF32 a ELF64/IPC56 a IPC120. Výchozí profil vstupní operace je
56. Volitelně lze prostřednictvím `X86_LLVM_COMPARE_BIN` dodat ověřený
adresář s hostitelským LLVM pro nezávislé srovnání. FreeBSD vyžaduje
nejméně 15.2-RELEASE a GNU make pro Binutils; jeho nativní ověření je
samostatná etapa.

Operace **neodblokuje** běžné AMD64 `tools`, `build`, `release` ani
`target-check`. Produkční live-update VM a úplná instalace s následným
restartem vyžadují další ověření. CI #43 prošlo oběma izolovanými profily
přihlášení a shellu v QEMU; to není instalační médium.

Přísná hostitelská kontrola archivů ověřuje také nativní typy polí
plánovače. U diagnostického objektu AMD64 vyžaduje výpis bezprostředního
volajícího bez historického importu `get_bp` pro průchod řetězcem rámců.
Diagnostické rozhraní i386 zůstává stejné.

Aktualizovaná předběžná kontrola hostitelské kompatibility vyžaduje
skutečný instalovaný archiv libmthread pro AMD64 s 13 objekty včetně
nativního kooperativního kontextu a assemblerového přepínání a nezměněný
archiv s 11 objekty pro i386. Ověřuje uzavření nativních symbolů bez
historických kontextových importů libc a bez spouštění cílových kontextů.
Přemístěné částečné SDK kontroluje přesný obsah a odkazy: 715 běžných
hlaviček pro ELF32, 676 pro ELF64 a po 18 relativních odkazech. Stále
nejde o ověření úplného vydání systému ani všech ovladačů.
Obě souhrnné kontroly archivů vyžadují současných 15 exportovaných funkcí
jádra VM; dílčí test porovnává přesný seznam jmen i importů.

[CI nástrojového řetězce #2](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52701412357)
sestavilo skutečný Clang pro MINIX a ověřilo jeho hlavičku IPC pro ELF32.
Hlavička ELF64 následně neprošla přísnou kontrolou inicializace polí
starého překladače v existujícím kodéru zprávy RS/VM.
Všechna pole mají nyní explicitní inicializaci; rozložení zprávy ani
validace se nemění. Místní test navíc ověřuje vynulování rezervovaných
bajtů při opakovaném použití záznamu a nezměněný výstup při odmítnutí
vstupu. Úplná nativní kontrola skutečným překladačem musí projít,
než bude nástrojový řetězec kvalifikován.

[CI nástrojového řetězce #3](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52706031169)
poté skutečným překladačem ověřilo hlavičku ELF64 IPC56 a všech osm
objektů AHCI. Stejná diagnostika starého Clangu se následně objevila
u inicializace zprávy fork v nativním jádře. Odpovídající lokální agregáty
v nativním jádře, VM a VFS nyní používají explicitní vynulování bajtů;
dva pomocné evidenční typy inicializují každé pojmenované pole.
Pole IPC, velikosti datových modelů, životní cyklus, oprávnění i validace
zůstávají stejné. Jde o kompatibilitu překladače, nikoli důkaz kompletního
nástrojového řetězce či instalace na disk.

[CI nástrojového řetězce #4](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52709276303)
ověřilo nativní hlavičky, úložné ovladače a řadu objektů VM/jádra,
poté odmítlo explicitní mnemoniky FXSAVE64/FXRSTOR64 v produkčním
kontextu. Kontext nyní používá totožné kódování REX.W již ověřené
pro assemblerová primitiva, s pevnou adresou v RDI a úplnou paměťovou
vazbou překladače. Kontrola nativních archivů ověřuje všechny čtyři
produkční instrukce; vlastnictví FPU, validace MXCSR a pravidla kontextu
zůstávají stejné. Úplná kvalifikace překladače a instalace se ověřují zvlášť.

[CI nástrojového řetězce #5](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52717259373)
prošlo úplnou kvalifikací skutečného cílového překladače a produkčních
archivů. [Runcom CI #45](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52717259255)
dosáhlo skutečného přihlašovacího shellu v obou profilech IPC.

Další krok úložiště sdílí původní definice PCI registrů AMD/Intel/SiS/VIA
pro x86, zachovává jejich hodnoty i původní cesty hlaviček i386. Veřejná
hlavička libpci z NetBSD se instaluje existujícím pravidlem sestavení.
Služba PCI má jednu definici tabulky ACL místo dvou a původní 32bitový
fyzický offset se převádí přes uintptr_t bez změny ABI nebo přidělování
dalších oprávnění. Produkční test NBMake překládá všech sedm objektů PCI
včetně dvou převzatých souborů NetBSD a spojí je do relokovatelného
objektu s jedinou tabulkou ACL a skutečnými systémovými importy.
Testy i386/AMD64 a UP/SMP neaktivují zařízení PCI, neprovádějí
hardwarové příkazy a neověřují zápis na disk, instalaci ani obrazy vydání.

AMD64 doplňuje chybějící nativní pomocné čekání na podmínku přes běžný
uptime jádra a GET_HZ, s konzervativním zaokrouhlením a bezpečným
přetečením tiků. Nulový timeout stále dovolí jednu kontrolu; nedostupná
nebo neplatná kalibrace čekání ukončí, nikoli nasimuluje čas.
Nevzniká nová kalibrace TSC ani další hardwarové oprávnění. Sestavení
runcom nyní navíc linkuje skutečné statické ELF64 programy PCI a AHCI
v produkčním pořadí knihoven (libacpi, libchardriver, libblockdriver,
libsys a existující částečná cílová libc/CSU). V obou profilech IPC musí
být bez nevyřešených silných importů. Nejsou spuštěny ani přidány do
plánu bootu; skutečné SATA I/O a úplné vydání zůstávají dalšími etapami.

[Runcom CI #46](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52722887411)
prošlo v obou profilech IPC včetně kontroly statického linku PCI/AHCI.
[CI nástrojového řetězce #6](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52722887440)
ověřilo nativní hlavičky a začalo překládat nové skutečné objekty PCI;
historický Clang však vyžadoval předchozí prototyp vstupního bodu služby
ve freestanding režimu. PCI nyní explicitně deklaruje `int main(void)`;
kontrola varování zůstává zapnutá, ABI ani chování služby se nemění.
Kontrola zdrojů našla i nedeklarované vstupní body současných služeb
bootu AMD64 a navazujících služeb ACPI/AHCI. Mají nyní odpovídající
explicitní prototypy; test objektu AHCI zapíná kontrolu chybějících
prototypů. Hostitelské programy a neověřené ovladače nezapočítáváme
jako kvalifikované cílovým překladačem ve freestanding režimu.

### Kvalifikace šířky cílové architektury ACPICA (2026-12-30)

[Runcom CI #47](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52727391701)
a [CI nástrojového řetězce #7](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52727391722)
prošly po opravě deklarací vstupních bodů. Dalším předpokladem úložiště
je existující ovladač odvozený od Intel ACPICA. Jeho adaptace MINIXu
měla pevnou 32bitovou šířku; velikost, nativní celá čísla a typ fyzické
adresy musí odpovídat cíli. Výběr MINIXu má nyní přednost před makry
kompatibility hostitele, AMD64 používá existující nativní 64bitovou
aritmetiku ACPICA a i386 zachovává původní cestu. Pořadí hlaviček OSL
odstraňuje duplicitní definice booleovských konstant. Oprávnění zařízení
ani politika startu se nemění.

`releasetools/test_x86_native_acpica.sh NBMAKE STAGED_HEADERS` překládá
všech 151 produkčních překladových jednotek, ověřuje třídu a architekturu
ELF, šířky typů i pevný formát hlavičky firmwaru a spojuje objekty do
relokovatelného objektu. V hostitelském modelu běží pouze čistá nativní
celočíselná aritmetika. Oba profily IPC ověřují souhrnné hostitelské i
nativní testy. Jde o důkaz překladu/linku, nikoli živého ACPI, firmwaru,
PCI či SATA. Aktivace ACPI čeká na samostatnou kvalifikaci životního
cyklu a pravidel přístupu. Jde o datované úpravy existující adaptace
MINIXu odvozené od ACPICA, nikoli nahrazení upstream ACPICA.

[Runcom CI #48](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52736774948)
prošlo v obou profilech včetně nativního přihlašovacího shellu v CPL3.
[CI nástrojového řetězce #8](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52736774901)
došlo až ke kontrole celého ACPICA, kde historický Clang odmítl zkrácenou
nulovou inicializaci struktury při zpracování PCI směrování. Pojmenovaná
nulová inicializace zachovává původní stav i logiku směrování. Kontrola
zdrojů našla obdobnou inicializaci metadat baterie; explicitně používá
původní nulovou hodnotu neznámé jednotky. Kontrola chybějících položek
zůstává zapnutá. Jde o opravu překladu, nikoli aktivaci ACPI, PCI či disku.
