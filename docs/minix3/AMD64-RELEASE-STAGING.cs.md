# Nativní AMD64 userland: ověření přípravy instalace

[English](AMD64-RELEASE-STAGING.md)

Nativní AMD64 port zůstává za kvalifikační kontrolou vydání v `build.sh`.
Následující postup představuje lokální předpoklad pro instalační médium,
nikoli obecné vydání, úspěšný boot ani fyzickou instalaci. Nespouští
připravované cílové programy a nezapisuje na diskové zařízení.

Nástroj pro přípravu kořenového souborového systému ověřuje jeden přesný
záznam IPC profilu (payload 56/120 bajtů) a odmítne explicitně vyžádaný
odlišný profil. Každý vstup i odsymbolizovaný výstup musí být běžný soubor
ELF64 little-endian AMD64, statický spustitelný program s identifikační
poznámkou MINIX a úplnými načítanými segmenty. Odstranění symbolů zachovává
tabulku programových hlaviček, vstupní adresu a mapované bajty, kromě polí
adresáře sekcí ELF. Tyto kontroly samy o sobě neprokazují IPC ABI každého
samostatně dodaného souboru: používejte userland z jednoho odpovídajícího
buildu, nikoli smíšenou sadu.

Příprava probíhá v soukromém sousedním adresáři se zámkem a na `install`
se přejmenuje až po dokončení všech kontrol. Selhání nástroje či ověření
nezanechá neúplný instalační adresář a odstraní vlastní zámek. Existující
adresář `install` se nepřepisuje. Volající musí během přípravy zajistit
neměnnost vstupního adresáře. Zámek po násilném ukončení procesu vyžaduje
kontrolu operátora; neodstraňujte zámek při aktivní přípravě.

Pro dříve sestavený odpovídající userland IPC56 a IPC120 z kvalifikace
nativního startu, obsahující všech 21 běžných ELF souborů:

```sh
sh releasetools/test_stage_amd64_shell_root.sh /build/amd64-56 /build/amd64-120
```

Test skutečně odstraní symboly na hostiteli, zkontroluje výstupy obou
profilů a odmítne opačný profil, poškozené či cizí ELF soubory, symbolické
odkazy, nejednoznačný profil, souběžnou přípravu a běžné selhání nástroje.
Původní verze při stejném selhání zanechala neúplný výstup. Hostitelská
kontrola skutečného libexec dále mapuje všech 21 odsymbolizovaných obrazů
v obou profilech, včetně dvanácti startovacích nástrojů. Matice x86 přiděluje
volitelné startovací nástroje pouze AMD64, i386 a minimální obraz zachovávají
původní vstupy. Testy přípravy a loaderu nepotřebují údaje přihlašovacích účtů.

Izolované CI AMD64 #39 v obou IPC profilech prokázalo běžné přihlášení
do nativního shellu a nezávislý výsledek `id -u` 1001. Šlo o dočasný
připravený obraz, nikoli vydanou instalaci.

Úplná nativní distribuce `build.sh`, UEFI boot z instalačního média k interaktivnímu
přihlášení, instalace z připraveného ISO/IMG na čistý virtuální SATA disk
a restart z nainstalovaného disku dosud vyžadují samostatnou kvalifikaci.

## Nativní diagnostické příkazy ve volitelném startovacím obrazu

Původní aplikace `id`, `uname` a `fmt` převzaté z NetBSD se nyní překládají
ze skutečných zdrojů určených Makefile, linkují s nativním prefixem CSU a
libc archivu a instalují jako `/usr/bin/id`, `/usr/bin/uname` a `/usr/bin/fmt`.
Poslední z nich zároveň poskytuje formátovač pro výpis chyb rc. Sdílený zdroj
pro zpracování hlaviček pošty při překladu fmt používá vlastní `def.h`, místo
aby se při chybějící specifické hlavičce mailu náhodně našla nesouvisející
POSIX `glob.h`. Větev mailového programu zůstává nezměněna. Strojový kód
běžného parseru je v ověřených datových modelech i386 i obou AMD64 stejný.

Rozšířený kvalifikační obraz vyžaduje 128 inodů (dva bloky jejich tabulky)
a zachovává rezervu 16 datových bloků. Nezávislá kontrola souborového systému
ověřuje přesné umístění, přístupová práva a bajtový obsah nových aplikací
včetně všech jedenácti kontrol záměny startovacích souborů. Oba IPC profily
lokálně vytvořily deterministické obrazy o velikosti 3 870 720 bajtů se
syntetickým testovacím záznamem formátu účtu, který nebyl použit k ověřování
identity. Původní malý obraz má stále 524 288 bajtů a obraz přihlášení bez
volitelných nástrojů má v tomto lokálním sestavení 2 387 968 bajtů. Skutečné
zdrojové ELF32 objekty `id`, `uname` a `fmt` se překládají také s původním
profilem; běh hostovaného systému zůstává samostatnou kontrolou.

Po skutečném přihlášení musí další kvalifikační test ověřit, že `id -u`
vrátí očekávané UID přihlášeného uživatele, `uname -a` vypíše MINIX a jeho
nativní architekturu a `fmt` správně zformátuje běžný text. Ze statického
linkování, kontroly obrazu či mapovacího modelu libexec na hostiteli nelze
odvozovat běh hostovaného systému, přihlášení ani úspěšné vydání.

Rozšířený kořen byl rovněž vložen do skutečného kvalifikačního programu
MEMORY a ověřen s dvanácti skutečnými bootovacími obrazy. Lokální plán
loaderu využil 3 372/3 584 stránek při IPC56 a 3 492/3 584 při IPC120,
včetně 352 stránek tabulek služeb. Současná rezerva nebyla zvětšena;
zbývajících 212 a 92 stránek je nutné znovu ověřit při každém dalším
společném sestavení. Jde o výsledky lokálního plánu loaderu, nikoli běhu.

Ve společném kandidátu s opravami MFS a fork VM využila opakovaná skutečná
kontrola loaderu rozšířeného kořene 3 366/3 584 a 3 486/3 584 stránek
(zbývá 218 a 98 stránek). Předchozí izolované hodnoty ponecháváme pro
porovnání.

### Nativní nástroj sysctl

Volitelná startovací sada AMD64 obsahuje původní aplikaci `/sbin/sysctl`
převzatou z NetBSD a její nativní zdroj host-ops, se stávajícím rozhraním
libc/MIB MINIXu. Dočasný pohled na hlavičky používá společné konstanty x86
a původní síťové deklarace, nikoli hlavičky hostitele nebo náhradní výsledky.
Doplňující funkce libc pro kontrolovaný řetězec a převod unsigned se překládají
ze skutečných zdrojů. Nezávislá kontrola obrazu ověřuje `/sbin/sysctl` včetně
skutečných bajtů programu; starší varianty obrazu mají původní rozložení.
Dostupnost jednotlivých uzlů MIB a běh programu se musí ověřit v hostujícím
systému. Výchozí postup při nedostupnosti `kern.boothowto` se nemění.

Lokální sestavení IPC56 i IPC120 spojilo nativní `sysctl` bez
nevyřešených symbolů. Příprava a nezávislá kontrola plánů načtení
ověřily všech 21 programů; oba rozšířené obrazy MFS mají 4 046 848
bajtů včetně zachované rezervy 16 bloků a prošlo všech dvanáct
běžných kontrol záměny startovacích souborů. Jde o výsledky sestavení
či kontroly obrazu s testovacími účty, nikoli o skutečný běh sysctl
nebo úspěšný start hostovaného systému. Kontrola dokončení zůstává
přísná.

## Instalované architekturní předpoklady

Příprava veřejných hlaviček AMD64 instaluje nativní `machine/ipcconst.h`
a `machine/memory.h` s přesnými položkami instalační sady. Konstanty
přerušení IPC pocházejí z architekturní hlavičky, nikoli z duplikátu
ve společné hlavičce IPC. Paměťové konstanty pouze popisují tradiční
I/O a nízké fyzické adresy PC; nezajišťují přístup ani dostupnost BIOSu.
Horní mez fyzické paměti i386 se na AMD64 záměrně nepřebírá. Skutečná
šířka fyzické adresy a dostupná paměť se určují za běhu. Kvalifikační
kontrola vydání zůstává aktivní.

## Deterministický soupis instalačních vstupů

Každá publikovaná příprava kořenového obrazu obsahuje `inventory.sha256`
vytvořený z přesného záznamu profilu a jednotlivých ELF po odstranění
symbolů. Záznam obsahuje SHA-256, počet bajtů a pevný název souboru;
programy jsou seřazeny v prostředí C. Příprava ověřuje soupis před
publikací; kontrola zavaděče a sestavení kvalifikačního ramdisku jej znovu
vytvářejí z očekávaných seznamů programů před použitím vstupu. Chybějící
nebo neshodný soupis je chyba. Opakování ze stejných neměnných vstupů
vytváří totožný soupis. Jde o kontrolu neúmyslné změny vstupů, nikoli
podpis vydavatele nebo důkaz ABI jednotlivých binárek. Nejde o ověření
plného vydání ani instalace SATA.

Pro dříve sestavené běžné vstupy přihlašovacího kořene IPC56 a IPC120
bez volitelných startovacích programů:

```sh
sh releasetools/test_amd64_shell_stage_inventory.sh /build/amd64-56 /build/amd64-120
```

Produkční sestavení runcom záměrně vytváří mezilehlý ramdisk se třemi
programy z úplné přípravy 33 programů. Profil publikované přípravy je nyní
předáván nezávisle na výběru programů kořenového obrazu. Oba spotřebitelé
ověřují všechny publikované programy a odmítnou změněný či chybějící
soubor mimo malou podmnožinu. Hostitelská zkouška profilů používá inertní
bajty, nikoli spustitelné programy nebo důkaz funkčního hosta.

## Oddělené nativní instalační nástroje

Společný skript setup volí adresář média podle výsledku nativního MIB
`uname -m`. Přijímá přesně hodnoty `i386` a `amd64`, vybírá sady
z `/<machine>/binary/sets` a odpovídající obraz ESP. Nepřechází na
médium jiné architektury. Dokud není kvalifikována nativní cesta AMD64
přes BIOS, instalátor vyžaduje explicitní režim UEFI (`-E`, `-G` nebo
`-U`) a nekopíruje původní zaváděcí program i386 pro BIOS. Jde o
dočasné omezení implementace a kvalifikace, nikoli požadavek architektury
AMD64 na firmware.
Nejde o povolení produkčního vydání AMD64. Kontroly připojených a
prázdných disků, rozložení, potvrzení, kontrolních součtů archivů
a zpětného čtení ESP zůstávají beze změny.

Volba `X86_INSTALL_UTILITIES=yes` při kvalifikačním sestavení startup
userlandu navíc kompiluje a staticky linkuje skutečné zdrojové soubory
pěti programů vybraných jejich původními Makefile: `devsize`,
`partition`, `repartition`, `gptsetup` a MFS V3 `mkfs.mfsv3`.
Doplňuje skutečné funkce libc `strtoull`, `fgetc` a MINIX
`minix_sizeup`. Dvě diagnostiky mkfs formátují čísla inodů přes
`uintmax_t`, korektně pro oba datové modely. Těchto pět nástrojů
záměrně není přidáno do omezeného kvalifikačního RAM rootu
a kvalifikace je nespouští nad žádným diskovým zařízením.

Po sestavení se samostatné instalační vstupy připraví stejnou
transakční kontrolou ELF a inventáře:

```sh
sh releasetools/stage_amd64_shell_root.sh --installer /build/userland
sh releasetools/test_amd64_install_stage.sh /build/userland
sh releasetools/test_amd64_userland_loader.sh --installer /build/sdk /build/userland/install-tools
```

Adresář `install-tools` obsahuje jedenáct ověřených ELF vstupů a profil
ABI/inventář. Nejedná se o kompletní instalovaný strom, sadu release
ani instalační ISO. Běžný adresář `install` má nezměněný seznam
programů RAM rootu. Původní Makefile instalují první čtyři programy
do `/usr/bin`, mkfs do `/usr/sbin/mkfs.mfsv3` s odkazy
`/sbin/mkfs.mfs` a `/usr/sbin/newfs_mfs`.

Nezávislá hostitelská kontrola instalovaného disku přijímá také
`--iso --arch amd64 INSTALLED_SATA_IMAGE RELEASE_ISO` pro porovnání
ESP v odpovídající cestě Rock Ridge. Původní výchozí i386 a všechny
kontroly rozložení, MFS a celého obsahu ESP zůstávají zachovány.
Testy zahrnují odmítnutí nesprávné architektury, chybějící cesty
a odlišných bajtů ESP. Kontrola je nadále určena pro stávající čistou
4GiB instalaci MBR, nikoli libovolné rozložení ani instalaci GPT.

Samostatnou kvalifikaci stále vyžaduje provoz privilegovaných služeb,
přidělení SATA/DMA, kořen na disku, kompletní release přes build.sh,
instalační médium a restart z instalovaného disku. Tato etapa
neimplementuje nativní live update VM (`pt_ptmap`) ani dynamický
fork služeb RS.

Lokální ověření: skutečné objektové recepty NBMake a cílové instalační
cesty prošly pro ELF32/IPC56, ELF64/IPC56 a ELF64/IPC120. Všech pět
skutečných ELF64 programů nemá nevyřešené silné symboly a v obou IPC
profilech prošlo kontrolou konstruktorů a segmentů, samostatným
deterministickým stagingem a hostitelskou kontrolou plánu nativního
libexec loaderu. Prošly běžné kontroly ochrany instalátoru a 55 kontrol
4GiB obrazu, včetně tří souborových systémů MFS vytvořených skutečným
hostitelským mkfs. Protokol vyjmutí z ISO je místně ověřen jen pomocí
neaktivní makety, protože chybí xorriso. Nejde o vytvoření ISO
ani boot instalovaného hostovaného systému.

## Kvalifikace AMD64 pro BIOS i UEFI

Cílem obou cest firmwaru je stejný nativní systém AMD64. Existující
zaváděcí řetězec BIOS odvozený z NetBSD předává řízení vstupu Multiboot
ve 32bitovém chráněném režimu; samostatná nativní cesta AMD64 přes EFI
vytváří verzovaný `amd64_native_handoff` a vstupuje do 64bitového jádra.
Cesta BIOS používá adaptér nativního předání řízení, nikoli jádro nebo
userland i386. Samostatný `bootloader/Makefile.bios` přes NBMake linkuje
nativní zavaděč se skutečnými paměťovými funkcemi NetBSD a poté zabalí
nízký vstup do přenosové obálky ELF32/Multiboot. Pouze počáteční vstup
běží v 32bitovém chráněném režimu; po kontrole CPU přejde do Long Mode
s NX. Dočasné identické mapování je pouze pro supervisor, kód je
spustitelný jen pro čtení, zapisovatelná data mají NX. Společný ELF64
loader vytváří konečné mapování s obvyklými právy RX/R/RW.

BIOS adaptér čte původní záznamy Multiboot E820 s prefixem velikosti,
které vytváří existující BIOS loader NetBSD, nikoli nativní LP64
strukturu Multiboot. Odmítá zkrácené, nejednoznačné, překrývající se
či mimorozsahové mapy a intervaly vlastnictví. Dostupné jsou jen celé
RAM stránky nad 1 MiB; neznámé typy a částečné stránky se vynechávají.
ACPI reclaim a NVS zůstávají typované a vyloučené z alokace. Explicitní
nepřekrývající se intervaly vlastnictví musejí být celé uvnitř ověřené
RAM. Obsazený modul, tabulka nebo cílové stránky jádra nemohou být
zaměněny za neobsazenou RAM. Po zkopírování potřebných seznamů se
původní metadata zavaděče nepoužívají. Nejde o předstírání mapy EFI
ani výsledku ExitBootServices.

Lokální přímý Multiboot test v QEMU se SeaBIOS prošel kontrolami
skutečného vstupu v Long Mode, vlastněného nativního kořene, CR3,
zásobníku a BSS pro IPC56 a IPC120. Obě místně sestavená
**neinstrumentovaná** produkční jádra z NBMake s dvanácti skutečnými
nativními službami a předchozím kvalifikovaným RAM userlandem dosáhla
výzvy `Minix/amd64 ... login:`. Jde o více než linkování ELF nebo sondu
předání řízení, ale nikoli důkaz autentizovaného BIOS loginu produkčního
jádra, instalačního média ani bootu ze SATA. Nová kontrola runcom navíc
vyžaduje skutečné přihlášení jednorázového účtu bootqa, UID, `uname -m`,
výhradní vytvoření, přečtení a odstranění souboru v RAM domově přes
samostatné UART a lokální roury; heslo se neuchovává v logu. Hostitelské
kontroly detektoru a rour prošly. Skutečná autentizace hosta potřebuje
vlastní výsledek CI. Stávající EFI test běží nezávisle i při selhání BIOS.

V obou bězích produkčního jádra přetrvávají hlášení RS `srv_fork`
ENOTSUP, náhradní datum RTC, nedostupné události devmand, chyba oprávnění
`init.root` a chyby evidence utmpx. Nativní BIOS vyhledání a ověření
kořene ACPI, bezpečná aktivace PCI/AHCI, kompletní instalace MFS na disk,
vytvoření release médií a boot z instalovaného disku jsou další
samostatné blokátory. Pro budoucí skutečné médium využít stávající BIOS
loader disku/MFS z NetBSD. Ochrana nekvalifikovaného BIOS instalátoru
zůstává zachována.

Nový BIOS loader kvalifikovat samostatně: v QEMU se SeaBIOS zavést
instalační médium, nainstalovat na nový prázdný virtuální SATA disk,
vypnout stroj, odpojit instalační médium, spustit instalovaný disk až
k přihlášení, ověřit nativní architekturu a persistenci souborů a
vyzkoušet ukončení a restart. Opakovat pro IPC payload 56 a 120 B,
zachovat regresní testy UEFI i i386. Až poté povolit AMD64 instalátor
v režimu BIOS a publikovat zaveditelné produkční médium AMD64 pro BIOS.
Tento záznam netvrdí úspěšný boot AMD64 přes BIOS z instalačního média
ani z instalovaného disku.

### 31. prosince: kvalifikace vývojových médií a překladače

Runcom CI #70 prošlo v obou IPC profilech na `c7f3571f8869`: vývojové
UEFI USB a El Torito ISO dosáhly přihlášení z RAM root; samostatný přímý
SeaBIOS Multiboot ověřil přihlášení jednorázového účtu, nativní architekturu
a čtení zapsaného souboru v RAM. Nejde o instalaci na SATA ani o BIOS
boot z instalačního média. Cross-toolchain CI #14 zastavilo varování
starého Clangu o inicializaci struktury v `native_bios_map.c`. Explicitní
inicializátor `.count = 0` zachovává nulovou inicializaci ostatních členů
podle C a nemění pravidla mapy. Zdroj je nyní výslovným spouštěčem
kvalifikačního workflow. Kontrola připravenosti běžného release zůstává
beze změny do skutečné kvalifikace instalovaného disku.

CI #71 prošlo v obou runcom profilech. Cross-toolchain CI #15 překonalo
inicializátor BIOS a zastavilo na stejném varování starého Clangu u dvou
struktur v EFI testech. Oba pojmenované inicializátory i odpovídající
fixture boot paměti zachovávají vynulování všech členů. Testy jsou
výslovné spouštěče kvalifikace; produkční chování ani kontroly se nemění.

### 31. prosince: pomocné nástroje přenosu a ověření instalace

Po synchronizaci prošlo AMD64 CI #73 pro oba IPC profily i nativní
cross-toolchain CI #17. Instalátor používá `dd`, `cmp` a
`stat -f %z` pro kopírování, porovnání a kontrolu velikostí.
Původní produkční zdroje a seznamy objektů jsou součástí samostatné
kvalifikace ELF vstupů instalátoru; zachován je i odkaz `readlink`
na `stat`. MINIXová pásková hlavička zachovává dosavadní kódování
příkazů bez ohledu na pořadí include; provoz páskové jednotky není ověřen.
Přímá výměna dvojic bajtů v `dd` již nepoužívá překrývající se
argumenty `swab` s restrict. `stat` kopíruje nekódovaný prefix
jen do délky skutečného textu a velikost pole ID odpovídá původnímu
formátu na obou šířkách. Nejde o aktivaci ovladače ani instalaci na disk.
Inventář a kontrola loaderu zůstávají samostatné, RAM root i podmínka
připravenosti release jsou nezměněny.

### 31. prosince: ověřované ukončení PM/VFS

PM před zastavením INIT a ukončením uživatelských procesů požádá VFS
o synchronizaci připojených souborových systémů. Odpovědi přípravné
i závěrečné fáze nesou endpoint žadatele a skutečný stav VFS; souběžný,
nesouhlasící ani přerušený požadavek nemůže spustit destruktivní fázi.
PM kontroluje skutečný výsledek zastavení INIT. VFS kontroluje každou
další synchronizaci a opakuje odpojování obsazených nadřazených
souborových systémů jen při dosaženém pokroku. Neodpojený systém
nebo chyba souborového systému se vrací PM; nepřevádí se na panic
či úspěšný restart. RTC vypnutí se vyžádá až po úspěšné závěrečné
odpovědi VFS.

Neúspěšná příprava vrátí chybu volajícímu. Při chybě v závěrečné fázi
zůstane částečně zastavený systém pro diagnostiku a neresetuje se.
Obnova po destruktivní fázi a nezpracované chyby uzavření surových
blokových zařízení ještě vyžadují kvalifikaci. Kontroly nativního
zastavení INIT a kernelového abortu ani ACPI S5 se touto změnou
neuvolňují; restart ze skutečně instalovaného disku není ověřen.
Hostitelský regresní test prověřuje skutečný řídicí tok PM/VFS
s vkládanými výsledky IPC a I/O, nikoli fyzický či virtuální restart.
Změněné překladové jednotky PM/VFS se překládají v obou AMD64 IPC
profilech i standardním ABI i386.

### Publikace služeb RS a stav správce zařízení

Běžný start služby nyní odkládá existující synchronizaci PM/VFS
po fork až za zveřejnění náhradního endpointu v DS. Zachovává se tím
zamýšlené pořadí při obnově nefunkčního ovladače, aniž by se směla
služba spustit nebo mapovat před úspěchem synchronizace. Nezveřejněné
repliky zachovávají původní synchronizační bod. Chyba přidělení
oprávnění či synchronizace se vrací ve skutečné podobě. RS rozlišuje
úspěch transportu DEVMAN od úspěchu připojení/odpojení zařízení,
ověřuje typ odpovědi a nativní hodnotu long před konverzí a před
potvrzením ukončení služby předává chyby odpublikování. Cílený
hostitelský test používá skutečné publikační funkce s řízenými
výsledky jejich komunikačních hranic.

Tato změna nepovoluje nativní privilegovaný fork, neuvolňuje pravidla
PCI/DMA/IRQ ani nekvalifikuje vazbu na správce zařízení nebo restart
ovladače v QEMU. Nativní transakce vytváření služeb VM/PM/RS a
aktivace SATA zůstávají samostatnými předpoklady.

Při rollbacku nebo běžném ukončení služby se nezávisle provádí odhlášení
z DS, PCI a DEVMAN; všechny kroky se provedou a zachová se první hlášená
chyba. Pozdější chyba PCI nesmí přepsat předchozí chybu DS a neúspěšné
odhlášení nesmí vypsat zprávu o úspěchu. Dosavadní pravidla pro vypínání
systému se nemění. Hostitelský test kontroluje všech osm kombinací
výsledků běžného odhlášení a dva případy vypínání; nejde o kvalifikaci
nativního vytváření služeb ani provozu zařízení.

Kvalifikace nativního spuštění služeb zůstává oddělená od historické cesty RS:

- Odmítnuté spuštění ponechá původní službu a volné sloty beze změny.
- Neúspěšná výměna obrazu zachová vlastnictví původního adresního prostoru
  nebo ověřeně dokončí ukončení; nesmí potvrdit úspěšný start.
- Služba nesmí začít běžet před dosažením konzistence obrazu, registrace
  a nezbytných stávajících oprávnění služby.
- Selhání úklidu zůstává viditelné a nesmí se považovat za důkaz ukončení
  ani za povolení k novému použití prostředků.
- Kvalifikace musí pokrýt běžný životní cyklus i jednotlivé fáze selhání,
  oba AMD64 IPC profily a stávající ABI i386. Kvalifikace úložiště navíc
  vyžaduje skutečné SATA I/O a samostatný start z instalovaného disku.

Současný nativní VM fork odmítá uzavřený zaváděcí adresní prostor RS.
Zavaděč obrazu RS dosud používá historickou posloupnost VM
clear/allocate/copy a PM exec restart, zatímco VFS používá nativní
transakci s připraveným obrazem. Odmítnutí proto zůstává v platnosti.
Úspěch hostitelských kontrol životního cyklu není důvodem ke změně této
politiky ani potvrzením připravenosti instalátoru.

Volitelná instalační sada navíc sestavuje původní zdroje `cp` a
`ln` pod `/bin`. Nativní userland používá skutečné poskytovatele
metadat a symbolických odkazů ze stromu zdrojů, nikoli náhrady
hostitele nebo přístup k zařízení. Statické sestavení a staging
nezakládají kvalifikaci kopírování, symbolického odkazu či instalace
v běžícím systému.

Nativní AMD64 `cp` čte do uživatelského statického bufferu
(`BUFSIZ` pro AMD64 MINIX, původní velikost jinde), nevyžaduje tak
kernelovou definici MAXPHYS. Link kvalifikace zahrnuje skutečné
`strncat`, `mkfifo`, `symlink`, `utimensat`, `utimens` a existující
MINIX kompatibilní recept `lchown`. Produkční NBMake recepty všech
deseti nástrojů prošly ELF32/IPC56 a ELF64/IPC56 i IPC120. Oba ELF64
profily se staticky slinkovaly bez nevyřešených silných importů a prošly
kontrolou segmentů, konstruktorů, hostitelským libexec preflight a
odděleným stagingem dvanácti souborů (deseti ELF, profilu a inventáře).
Běžný 33položkový RAM root oba nové nástroje neobsahuje.
Ochrana připravenosti vydání a kvalifikace instalovaného disku zůstává.

Další instalační utilita je skutečný `/bin/pax` se všemi 19 produkčními
zdroji, včetně společných zdrojů mtree/mknod a původních knihovních
providerů. Opravena obsluha zděděných ignorovaných signálů bez aliasu
bufferů sigaction, jediná nativní definice globální proměnné a přesné
dvoubajtové pole verze ustar bez NUL. NBMake objekty jedenácti nástrojů
prošly ELF32 IPC56 i ELF64 IPC56/120; oba ELF64 profily jsou slinkované
bez nevyřešených silných symbolů a samostatný staging má 13 souborů
(včetně profilu a inventáře). Hostitelský nbpax ověřuje běžný lokální
nekomprimovaný i komprimovaný archiv (hostitelský gzip), obsah, hardlinky
a režim; symlink zvlášť bez nepodporované změny jeho metadat. Běžný
33aplikační RAM root pax neobsahuje. Nativní běh pax/gzip v hostu,
vybalení release, SATA I/O, instalace a restart stále nejsou kvalifikovány.
Ochrany release zůstávají beze změny.

Úplné produkční manifesty komprese nyní vyžadují i 69členný archiv
liblzma z původního NBMake receptu XZ vedle zlib (15) a bzip2 (7),
v ELF32 i ELF64. Běžný klient XZ SHA256 používá skutečné providery libc
SHA2 a bswap64; rozměry polí ve finalizaci SHA2 odpovídají instalovaným
deklaracím beze změny ABI. Přesné zbývající importy alokátoru jsou
`calloc`, `free` a `malloc`; při vynechání liblzma musejí požadované
funkce XZ zůstat nevyřešené. Explicitní režim `--host-model` používá
cílové hlavičky a nástroje hostitele, nepřerušuje kompilaci pouze kvůli
zděděným fallthrough varováním v tomto režimu. Lokální běh ELF64 na
hostiteli ověřil kompresi/dekompresi XZ s SHA256 a odmítnutí zkráceného i
poškozeného proudu bez linkování hostitelské liblzma. Kvalifikace nativním
MINIX Clang/binutils zůstává samostatnou povinnou kontrolou. Nejde o
instalovanou utilitu gzip ani instalaci ze SATA v běžícím MINIXu.

Další volitelnou instalační utilitou je `/usr/bin/gzip` s kompletním
produkčním receptem `gzip.c` a všemi třemi skutečnými kompresními archivy.
Nepoužívá zmenšenou variantu, vypnuté dekompresory, kompresní knihovny
hostitele ani náhradu stdio. Produkční recepty kompresních knihoven jsou
kvalifikovány pro oba datové modely s kompaktními hlavičkami (bez IPC
importů); gzip i jeho libc používají zvolený IPC profil. Samostatný
instalační staging vyžaduje dvanáct ELF64 programů a čtrnáct souborů
včetně profilu a inventáře; běžný 33aplikační RAM root se nemění. Staging
nedokládá běh v MINIXu ani instalaci na SATA.
Lokální produkční NBMake kompilace objektů prošla pro ELF32/IPC56 a
ELF64/IPC56 i IPC120. Oba statické ELF64 programy z hostitelského modelu
nemají nevyřešené symboly a prošly skutečným libexec preflight (95 stránek
včetně testovacího stacku, čtyři segmenty LOAD), kontrolou samostatného
inventáře a reprodukovatelnosti. Ořezaný gzip má v tomto hostitelském
modelu pro oba profily 302688 bajtů; běžný staging RAM rootu a negativní
kontroly stagingu prošly beze změny.

Autentizovaná kvalifikační varianta volitelně přidá do plného RAM rootu
samostatný adresář `/archiveqa`, jen s ověřenými instalačními binárkami
gzip a pax a pevným skriptem. Výchozí 33aplikační staging a inventář
dvanácti instalačních nástrojů zůstávají beze změny. Běžný účet bootqa
(UID 1001) ve svém RAM domově vytvoří soukromý adresář, zapíše známý text,
vytvoří archiv ustar, komprimuje, ověří a dekomprimuje gzipem, vybalí
obyčejný i komprimovaný archiv paxem, ověří text i počet bajtů a uklidí
své soubory. Kontrola sériového výstupu vyžaduje přesný výsledek až po
běžném ověření nativní identity a RAM souborů. Modelové testy roury
ověřily pořadí výsledků a nezapisování testovacího hesla; lokální
prostředí neumožňuje AF_UNIX sockety, původní CI kontrola zůstává povinná.

Lokální sestavení skutečného MFS v hostitelském modelu, kontrola bajtů,
negativní substituce souborů a preflight MEMORY/loaderu prošly pro oba
profily: IPC56 8826880 bajtů, 4877/5120 celkových stránek; IPC120
8847360 bajtů, 5003/5120 stránek. MEMORY včetně původních 64 stránek
haldy vyžaduje 2267 a 2283 stránek, v nezměněném limitu 2304. Původní
větší fixture překročila limit, proto jsme ji zmenšili, nikoli zvýšili
rozpočet. Skutečný běh archivačního testu v izolovaném nativním BIOS
hostu ještě musí projít CI; nejde o instalovaný SATA systém, vydání ani
fyzický boot.

CI #82 sestavila obě paměťově omezené fixture a v obou IPC profilech
prošla běžným EFI přihlášením bootqa. Nezávislá BIOS autentizace a kontrola
archivu však před timeoutem nezískala konečný očekávaný výsledek; běh
archivu v hostu není potvrzen. Surový výstup po zadání hesla se nadále
nezaznamenává. Zkouška nyní pošle původní příkaz identity a RAM beze změny,
vyčká na jeho potvrzení a nový shell prompt a teprve poté pošle oddělený
krátký příkaz archivu. Ukládají se pouze přesné pevně definované výstupy
jednotlivých etap a případná pevná chybová značka, nikoli libovolný text
a hesla. Úspěch stále vyžaduje všechny etapy ve správném pořadí a konečnou
značku. Skript se vejde do stejného jednoho MFS bloku; paměťové limity a
předchozí kontroly firmware, identity i rollbacku se nemění. Hostitelské
zkoušky roury a scanneru prošly včetně odmítnutí předčasné značky.

CI #83 v obou IPC profilech skutečně potvrdila běžné BIOS přihlášení,
UID/architekturu i zápis a úklid souboru v RAM, poté dosáhla
`ARCHIVEQA_HOME_OK`, ale selhala před `ARCHIVEQA_TAR_OK`. EFI přihlášení
prošlo. Další fixture ověřuje fyzický pracovní adresář a známý obsah souboru
samostatně před spuštěním pax, používá soukromý dočasný adresář a zaznamená
výhradně pevně vyjmenované příčiny selhání, ne surový výstup programu.
Po chybové značce se již žádná pozdější značka úspěchu neuzná. Revize
skutečné MINIX libc našla samostatnou chybu při přesunu cesty na začátek
bufferu: `strcpy` kopírovalo překrývající se oblasti. ASan ji zachytil na
běžném vnořeném adresáři se čtyřmi volnými bajty; nyní se používá `memmove`.
Běžná hostitelská a UBSan zkouška skutečné funkce prošla pro přesný, překrytý
i velký buffer, malý buffer a obnovu pracovního adresáře. Plná ASan/UBSan
kontrola zůstává povinná v CI (lokálně se LeakSanitizer nemůže dokončit v
omezeném prostředí). Souvislost této chyby se selháním pax v hostu zatím
není prokázána a nejde o ověření instalace na SATA.

CI #84 potvrdila obě hostitelské zkoušky getcwd (včetně ASan/UBSan s běžnou
kontrolou úniků), běžné EFI/BIOS přihlášení i práci se souborem v RAM.
Pevná značka `ARCHIVEQA_CAUSE_PAYLOAD` prokázala selhání ještě před
spuštěním pax, při vytváření nebo čtení formátovaného souboru. Nejde tedy
o potvrzenou chybu pax. Fixture nyní vytvoří přesný 29bajtový obsah již
ověřenou cestou echo, samostatně zkontroluje délku a čtení shellem a po
úplném nativním archivačním cyklu povinně ověří i původní printf/cat.
Selhání printf se tedy nepromíjí a bez značky `ARCHIVEQA_PRINTF_OK` nelze
uznat konečný úspěch. Hostitelská roura tuto podmínku ověřuje. Obě skutečné
MFS/VM hostitelské sestavy prošly se stejnými počty 4877/5003 stránek a
limitem 5120, skript je nadále v jednom bloku. Skutečný běh v hostu a
instalace ze SATA ještě čekají.

Nezávislá revize produkčního printf našla další skutečnou chybu vestavěného
příkazu: statický návratový stav přežíval jednotlivá volání ve stejném
shellu, včetně chyby číselné konverze a zastavení výstupu pomocí `\\c`.
Původní skutečný parser s opakovaně volaným builtin vstupem na hostiteli
selže při následném platném volání. Stav se nyní při vstupu vždy obnoví.
Regrese ověřuje přesné bajty a stav po číselné chybě, platném řetězci,
zastavení výstupu a opět platném řetězci v jediném procesu. Běžný hostitelský
běh i UBSan prošly; hostovaná kontrola ASan/UBSan zůstává povinná. Nelze
zatím tvrdit, že právě tato chyba způsobila selhání archivační fixture.
Stejná povinná hostovaná zkouška printf nyní ověřuje i běžnou neplatnou
číselnou konverzi, přesné čtyři bajty před zastavením výstupu a následný
platný soubor; syrový chybový výstup se nezaznamenává. Hostitelská zkouška
parseru tuto kontrolu skutečného hosta nenahrazuje.

CI #85 prošla stávajícími kontrolami přihlášení, RAM a getcwd, ale oba
nativní BIOS hosté skončili `ARCHIVEQA_CAUSE_PAYLOAD_CREATE` ještě před pax,
tentokrát i bez formátovaného výstupu. Chyba vytváření souboru v novém
podadresáři tedy zatím zůstává nezávislá na ověřené chybě parseru printf.
Další fixture nejprve ověřuje právo zápisu do pracovního adresáře a běžné
uložení/obnovu deskriptoru, poté odděluje otevření relativní cesty od zápisu.
Při selhání relativního otevření slouží samostatná absolutní běžná a
exkluzivní/no-clobber zkouška výhradně ke klasifikaci; nemůže nahradit
povinnou relativní cestu ani archivační výsledky. Zapisují se jen pevné
chybové značky a nemění se žádná oprávnění ani omezení kernelu.

Revize rovněž potvrdila samostatnou chybu VFS u běžného názvu bez lomítka:
`last_dir` po zpracování tohoto případu porovnával relačně NULL ukazatel
oddělovače s bufferem cesty. Skutečný fragment kódu u názvu `payload`
selže v hostitelské ASan kontrole dvojic ukazatelů. Smyčka odstraňující
koncová lomítka nyní výslovně přeskočí chybějící oddělovač; běžná i UBSan
zkouška projde pro jednoduché, relativní, opakované i absolutní lomítko,
kořen a příliš dlouhý název. Hostovaná kontrola adres, ukazatelů a úniků
zůstává povinná (lokální finalizace LeakSanitizer není dostupná). Jde o
prokazatelnou opravu beze změny přístupových kontrol, nikoli zatím o důkaz
příčinné souvislosti se selháním vytvoření souboru v hostu.

Obě IPC větve CI #86 prošly běžnými i hostovanými instrumentovanými
regresemi getcwd, printf a názvů VFS; skutečný host navíc překonal vytvoření
relativního souboru (`true > payload`) a selhal až s pevnou značkou
`ARCHIVEQA_CAUSE_PAYLOAD_WRITE`. Je nutné rozlišit zkrácení existujícího
souboru od následného zápisu. Revize potvrdila dvě samostatné chyby VFS:
`common_open` ignoroval chybu `truncate_vnode` a při již existující cestě
úklidu neúspěšného otevření nevymazal dříve nastavenou značku close-on-exec.
Regrese skutečného zdrojového kódu nejprve selže na běžné simulované chybě
filesystemu a po pouhé opravě zkrácení na ponechané značce. Nyní se předává
chyba stávajícím úklidem a značka se maže jen při běžném nesuspendovaném
neúspěchu; kontrola přístupu, úspěšné i suspendované deskriptory se nemění.
Běžná i UBSan zkouška prochází. Povinná skutečná hostovaná fixture odděluje
zkrácení prázdného souboru, přidání přesné délky a přepsání s přesným čtením.
Příčinná souvislost s chybou zápisu v hostu dosud není prokázána.

#### Omezená nativní bootovací rezerva po zavedení žurnálu

CI148 (`4efb84f9`) naměřilo 5029/5120 celkových stránek přihlašovacího
obrazu v IPC56 a skutečnou potřebu 5152 stránek v IPC120, kde rezerva 5120
správně odmítla plán dvanácti obrazů. Instalační varianta IPC56 potřebovala
4968 stránek a dospěla k nezměněné kontrole souborového mmap. Produkční BIOS
i EFI loader nyní požadují omezený pool 5376 stránek (21 MiB), tedy o 1 MiB
více než dřívější rezerva. Nadále se ověřuje skutečná rezervace fyzické paměti,
nepřekrývání, maximum 16384 stránek i celkové a dílčí limity obrazů. Nové
potvrzovací struktury a přesný IPC120 instalační obraz vyžadují skutečné
ověření; větší reálná rezerva neznamená úspěch souborového mmap ani SATA.
