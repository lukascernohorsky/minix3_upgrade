# Experimentální test ukončení EFI a vstupu do ELF64 payloadu amd64

[English](AMD64-BOOT-SMOKE.md)

Izolovaný vývojový test je záměrně malý krok k nativnímu bootu MINIXu na
amd64. Nejde o jádro, release ani instalátor. Nemění kvalifikační podmínku
amd64 v `build.sh`, sestavení ani zavaděč i386.

## Ověřený stav vývoje

Dřívější ověřený společný experimentální bod je [AMD64 CI #119 (2/2 úlohy)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51541607260) na commitu `8fd330805b14c88492feeb497d326cec6db046e0`. Obsahuje stabilní i386 [CI #108 (19/19 úloh)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51468138953), `a205a772c9cadf370f7eb378e0774d555815cc0f`.

- Samostatné bmake kontroly ověřují 18 existujících přenositelných zdrojů ovladačů pro každý cílový model, deterministické archivy a typované linkování.
- Ověřené knihovní skupiny zahrnují bitové operace, řetězce/radix64, řazení, klasifikaci rozšířené přesnosti, disklabel, délky širokých/úzkých řetězců, vyhledávání a porovnávání širokých znaků a `swab`. Jde o sestavení/linkování a vybrané hostitelské funkční testy, nikoli úplný běh guestu.
- QEMU potvrdilo všech 11 sériových etap známého experimentálního obrazu. Plný nativní boot, userland, IPC a instalátor AMD64 ještě nejsou kvalifikovány.

Současný kandidát synchronizace je [CI hostitelského toolchainu AMD64 #9 (1/1)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51681405349), ověřující sloučený vývojový strom se stabilním i386 [CI #109 (19/19)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606). Master i386 a stabilní větev mají commit `490ccdcb0e064fd5860063495665ec00a3d06b6b`. AMD64 tím nebylo povýšeno do masteru. Samostatný [CI #21 (1/1)](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51753204601) na commitu `9053b4eb8532a5bfec768b30e3e626dde44a5724` ověřuje hostitelský překladač a nativní SDK až po libasyn; nejde o dvouúlohový QEMU EFI smoke test. SDK sestavuje skutečné archivy libtimers, libz, libm, libbz2, libexpat, libintl a libasyn pro ELF32/ELF64 s vybranými hostitelskými funkčními testy. Následující návrh ([PR #411](https://github.com/lukascernohorsky/minix3_upgrade/pull/411)) prošel lokálně 36/36 kontrol v běžné konfiguraci i se simulovanými distribučními SSP/FORTIFY, včetně kompletního libmthread i386 a pouze tří přenositelných objektů AMD64. Úplná knihovna libmthread AMD64, jádro, VM, IPC, cílový userland, boot ani instalátor nejsou kvalifikovány.

**Historický neúspěšný kandidát:** [AMD64 CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464381971) ověřuje commit `19ce0427de4ff71fa27df136292631a4cca04a40` na Ubuntu 24.04, včetně skupin `abs/labs/llabs/imaxabs` a `div/ldiv/lldiv/imaxdiv`. Široké dělení na i386 bylo dosud ověřeno jen překladem. Na Ubuntu 24.04 se EFI úloha zastavila při linkování s chybou `payload exceeds one page`; ke spuštění QEMU nedošlo. Úloha architecture-contract prošla; celý běh skončil s 1 úspěšnou úlohou ze 2. Následující běhy #108 a #109 na Ubuntu 24.04 oba prošly se zachovaným striktním limitem velikosti. i386 [#107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) je nezávislý běh. Nativní 64bitový systém nelze považovat za stabilní vydání na základě těchto izolovaných testů.

## Spuštění

S GCC pro x86-64 a GNU binutils (emulace ELF x86-64 a i386pep):

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-only
```

Vytvoří samostatný nativní freestanding ELF64 payload nezávislý na umístění,
s jedním segmentem pro čtení a spouštění, bez interpreteru, dynamických
relokací a nevyřešených importů. Tento *známý testovací obraz* vloží do
objektu EFI zavaděče, který zlinkuje jako ELF64 i PE32+ (formát x64 UEFI).
Ověří formáty, vstupní bod EFI a relokaci DIR64. To samo neprokazuje běh.

Pro test běhu je potřeba `qemu-system-x86_64` a OVMF bez Secure Boot,
včetně odpovídajícího obrazu proměnných. V Debianu/Ubuntu poskytují tyto
závislosti balíčky `qemu-system-x86` a `ovmf`. Spuštění:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu
```

Původní samostatný test běží na Q35 s 256 MiB. Rozšířenou matici,
kterou používá izolované CI amd64, lze spustit příkazem:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu-matrix
```

Matice postupně spouští pět případů: Q35/256 MiB, i440fx
(`pc`)/512 MiB, Q35/2 GiB, Q35/6 GiB a opakovaný Q35/256 MiB.
Stejnou známou EFI aplikaci sestaví pouze jednou; pro každý případ ji
zkopíruje na samostatný dočasný EFI svazek a vytvoří čerstvou kopii
proměnných OVMF. Kód firmwaru zůstává pouze ke čtení. Všechny případy
zachovávají TCG s jedním vCPU a původní 90sekundový požadavek na řádky
výstupu. Selhání libovolného případu znamená selhání matice. Největší
případ vyžaduje paměť hostitele pro 6GiB virtuální stroj, proto vždy
běží pouze jeden VM. Test nekvalifikuje skutečné jádro ani fyzický stroj.

Pokud dvojice obrazů firmwaru není ve standardním umístění, použijeme
`OVMF_CODE` a `OVMF_VARS` (obě proměnné musí být zadány). Proměnnou `QEMU`
lze vybrat jinou binárku. Test používá TCG a jedno vCPU; nepřistupuje ke
skutečnému disku ani síti a uklidí vlastní dočasný EFI svazek, kopii proměnných
firmwaru i QEMU proces. Do 90 sekund musí zachytit tyto řádky v tomto pořadí:

```text
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 EFI SMOKE: EXITED BOOT SERVICES
MINIX AMD64 ELF64 PAYLOAD: NATIVE ENTRY ABI
MINIX AMD64 ELF64 PAYLOAD: FIRMWARE MEMORY INVENTORY
MINIX AMD64 ELF64 PAYLOAD: NORMALIZED MEMORY REGIONS
MINIX AMD64 ELF64 PAYLOAD: OWNED REGION PLAN
MINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP
MINIX AMD64 ELF64 PAYLOAD: NATIVE CPU FEATURES
MINIX AMD64 ELF64 PAYLOAD: PHYSICAL MEMORY ACCOUNTING
MINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE
MINIX AMD64 ELF64 PAYLOAD: GDT IDT AND LOCAL INTERRUPT RETURN
```

Chybějící závislosti, neúspěšný build či chybějící řádky znamenají selhání.
Vstup EFI ověří hlavičku vloženého ELF a jeho jednostránkový segment.
Vyžádá přes EFI AllocatePages samostatnou oblast pro kód a pro data,
která obsahuje záznam handoff, omezenou oblast mapy paměti 64 KiB a zásobník
16 KiB, pevnou oblast 32 stránek pro tabulky a dvě stránky pro CPU deskriptory. Alokace předcházejí GetMemoryMap; ExitBootServices použije její klíč
při nejvýše třech pokusech bez nové alokace. Po úspěšném ukončení už nejsou
volány služby firmwaru. Přerušení zůstávají zakázána. Samostatný ELF64
payload běží na rezervovaném zásobníku SysV, zkontroluje jeho hranice a
potvrdí pokrytí rezervovaných rozsahů kódu a dat v mapě paměti, vypíše
řádek o vlastnictví. Poté vytvoří vlastní čtyřúrovňové identity tabulky pouze
pro rezervované stránky (kód RX, zásobník RW/NX, metadata a tabulky read-only/NX).
Hostitelský test ověřuje skutečný konstruktor tabulek a oprávnění bez aktivace.
Pouze v QEMU payload po kontrole režimu CPU zapne NX a supervisor write
protection, aktivuje vlastní tabulky, ověří CR3 a položky kódu a zásobníku,
vypíše řádek o přepnutí tabulek. Poté zavede vlastní minimální GDT a IDT,
ověří GDTR/IDTR a CS/SS, vyvolá jediný softwarový vektor v ring-0 a ověří
testovací hodnotu po návratu IRETQ. Teprve poté vypíše poslední řádek a zastaví se.
Hostitelský test ověřuje formát deskriptorů bez jejich instalace; jejich stránky
jsou po přepnutí tabulek read-only/NX. Neaktivují se hardwarová přerušení, TSS,
uživatelský režim ani obecné obsluhy výjimek. Nevrací se do firmwaru. Nemění paměťovou ochranu
firmwaru ani nepřijímá libovolné ELF soubory.

## Další kroky

Test zpočátku používá mapování ponechaná OVMF, pak jen vlastní omezené
identity tabulky. Nejde o tabulky VM MINIXu.
Prokazuje omezený přechod od firmwaru, předání mapy se zásobníkem a přepnutí
vlastního mapování a jeden lokální návrat z přerušení,
nikoli alokaci paměti či obsluhu přerušení MINIXem. Produkční zavaděč musí
zavést skutečné nativní ELF64 jádro MINIXu, předat správné boot informace
a inicializovat vlastní správu paměti a CPU. Poté zbývá VM, přerušení, kontexty,
nativní služby a IPC. Dosavadní zavaděč i386 EFI stále načítá původní ELF32
jádro. Ani úspěšný smoke test neznamená úspěšný boot nativního jádra MINIXu.
Experiment je určen pouze pro QEMU.

## Základ architektury jádra

Nativní formáty deskriptorů a jejich čisté konstruktory spolu s konstantami
čtyřúrovňového stránkování jsou nyní v
`minix/kernel/arch/x86_64/include/bootstrap_tables.h` a
`bootstrap_paging.h`. Experimentální program i hostitelské testy používají
stejné hlavičky; test deskriptoru ověřuje také syntetickou adresu nad 4 GiB,
aniž by ji dereferencoval nebo spouštěl. Vlastnictví paměti, pravidla
mapování, testovací obsluha a aktivace procesoru zůstávají součástí
experimentu. Produkční sestavení jádra zatím tyto hlavičky nepoužívá.

## Experimentální cíl sestavení architektury

Nativní vstup a linkerový skript jsou nyní v
`minix/kernel/arch/x86_64/experimental/`. Samostatný cíl vytvoří testovací
ELF bez konstrukce EFI obrazu:

```sh
out=$(mktemp -d)
sh minix/kernel/arch/x86_64/experimental/build_bootstrap.sh "$out"
readelf -h "$out/payload.elf"
```

Stávající EFI test používá stejný cíl. Sestavuje pouze známý kód repozitáře
a odmítá přepsat existující výstup. Linker vynucuje jednostránkový
spustitelný obraz bez zapisovatelných dat nebo BSS; sestavení ověří ELF64,
nevyřešené symboly, relokace a jediný zaváděný segment. Jde o nezávislý
experiment, nikoli odemčení produkčního cíle `build.sh`. Nepoužívá Python
ani GRUB.

## Nativní vstupní ABI

Experimentální ELF nyní vstupuje přes architekturní assemblerový symbol
`amd64_bootstrap_start`, který zachytí původní ukazatel zásobníku a příznaky,
zachová registr s předávací strukturou a zavolá nativní C bootstrap přes
SysV ABI. C bootstrap ověřuje zarovnání a vlastnictví zásobníku a očekávané
příznaky přerušení a směru před výpisem nového markeru `NATIVE ENTRY ABI`.
Hostitelské testy kontrolují architekturní kontrakt bez vstupu do
privilegovaného kódu; QEMU vyžaduje nový marker před ostatními markery
vlastnictví a tabulek CPU. Sestavení ověřuje, že vstupní adresa ELF odpovídá
tomuto symbolu. Stále nejde o produkční vstup jádra MINIX.

## Nativní inventář paměti firmwaru

Architekturní objekt `bootstrap_memory.c` nyní před přepnutím vlastních
stránkovacích tabulek provádí inventář mapy firmwaru pouze pro čtení.
Nativní formát deskriptoru sdílí zavaděč i architekturní objekt. Inventář
zohledňuje skutečný krok deskriptorů, potvrzuje pokrytí oblastí kódu a dat
vyhrazených zavaděčem a počítá deskriptory konvenční paměti i jejich stránky.
Marker `FIRMWARE MEMORY INVENTORY` vyžaduje ověření obou vlastněných oblastí
i neprázdný inventář konvenční paměti. Hostitelské testy používají kroky 40
a 48 bajtů a běžné adresy nad 4 GiB. Počty popisují deskriptory firmwaru,
nikoli stránky prokazatelně dostupné alokátoru MINIXu. Inventář žádnou paměť
nealokuje, nemapuje ani neuvolňuje. Produkční jádro a VM tento objekt
zatím nepoužívají.

## Normalizovaná metadata paměťových oblastí

Experimentální inventář nyní vytváří omezený seznam nejvýše 64 oblastí
konvenční paměti s polouzavřenými fyzickými rozsahy a zachovanými atributy
firmwaru. Řadí je podle fyzické adresy, odmítá překryv konvenčních oblastí
navzájem nebo s vlastněným kódem a daty, slučuje sousední oblasti jen při
shodných atributech a ověřuje, že normalizovaný počet stránek odpovídá
inventáři. QEMU vyžaduje samostatný marker `NORMALIZED MEMORY REGIONS`
a neprázdný výsledek. Hostitelské testy pokrývají neuspořádané deskriptory,
sousední oblasti se shodnými i různými atributy a mezery pro kroky 40 a 48
bajtů. Jedná se pouze o metadata: konvenční paměť firmwaru není automaticky
přidělena MINIXu a nové adresy nejsou dereferencovány, mapovány ani alokovány.

## Plán vlastněných oblastí bootstrapu

Experimentální architekturní objekt `bootstrap_owned_layout.c` poskytuje
jeden plán metadat pro známé oblasti vyhrazené prostřednictvím EFI. Sdílené
konstanty popisují současnou alokaci: jednu předávací stránku, 16 stránek
mapy, čtyři stránky zásobníku, dvě stránky tabulek deskriptorů a 32 stránek
stránkovacích tabulek. Zavaděč používá sdílené počty stránek; nativní vstup
ověřuje adresy mapy a zásobníku podle plánu a konstrukce vlastních tabulek
používá tento plán pro oblast tabulek i hranice zásobníku. Hostitelský test
ověřuje skutečné posuny oblastí a dosavadní oprávnění všech stránek. QEMU
nyní vyžaduje samostatný marker `OWNED REGION PLAN`. Plán nealokuje novou
paměť ani nevytváří mapování konvenční paměti firmwaru. Sjednocuje pouze
dříve vyhrazené experimentální oblasti, nikoli produkční rozložení VM.

## Detekce nativních schopností CPU

Architekturní objekt `bootstrap_cpu_features.c` provádí běžnou detekci CPUID
pouze pro čtení, odděleně od privilegované aktivace CPU. Potvrzuje podporu
dlouhého režimu a NX, zaznamenává fyzickou a lineární šířku adres a odvozuje
mez fyzických adres. Nativní vstup ověří, že se obě již vlastněné oblasti
vejdou do tohoto rozsahu, před vypsáním markeru `NATIVE CPU FEATURES`.
Aktivace vlastních stránkovacích tabulek zachovává dosavadní kontroly a
chování ve čtyřúrovňovém režimu. Hostitelské testy ověřují běžné popisy
48bitové a 57bitové lineární šířky, nepodporované konfigurace i skutečné
nativní CPUID. Test nezapíná další funkce CPU ani nemění kvalifikaci
produkčního sestavení jádra.

## Evidence fyzických adres

Nativní objekt `bootstrap_memory_accounting.c` porovnává normalizované oblasti
firmwaru s mezí fyzických adres získanou ze skutečného CPUID a počítá stránky
pod hranicí 4 GiB a od ní výše včetně oblasti, která ji překračuje. Součet
obou počtů musí odpovídat inventáři konvenční paměti před výpisem markeru
`PHYSICAL MEMORY ACCOUNTING`. Hostitelské testy pokrývají oblasti pod hranicí,
nad hranicí i přes hranici. Jde pouze o metadata; žádná oblast konvenční
paměti se nepřiděluje, nemapuje ani nedereferencuje. Izolovaný experimentální
ELF je kvůli novému objektu optimalizován na velikost, aby zachoval původní
přísný jednostránkový RX kontrakt linkeru i zavaděče. Nejde o nastavení
optimalizace produkčního jádra.

## Nativní geometrie stránkování

Sdílená architekturní hlavička `paging_math.h` definuje čisté výpočty pro
čtyřúrovňové virtuální adresy: kanoničnost, indexy jednotlivých úrovní tabulek,
složení kanonické adresy z indexů a posunu stránky a dosavadní pravidlo
zarovnaných rozsahů v dolní polovině adresního prostoru. Nativní plán
vlastněných oblastí a skutečná konstrukce i procházení vlastních identických
tabulek používají stejné společné funkce namísto opakování posunů a masek.
Hostitelské testy ověřují dolní i horní kanonické adresy jako celá čísla,
zpětné složení adres a konec dolní poloviny. Syntetické adresy se
nedereferencují ani nemapují. QEMU nadále mapuje pouze vlastní již
vyhrazené rozsahy v dolní polovině a vyžaduje dosavadní důkaz aktivace
tabulek a návratu z lokálního přerušení. Podpora výpočtů horní poloviny
neaktivuje žádná nová mapování.

## Plán počtu stránek nativních tabulek

Architekturní objekt `paging_budget.c` předpovídá přesný počet stránek
čtyřúrovňových stránkovacích tabulek pro známé rozložení: jednu stránku kódu
a souvislou oblast dat. Počítá odlišné prefixy na třech úrovních pod kořenem
a započítává samotnou kořenovou stránku, aniž čte jakékoli tabulky.
Skutečná konstrukce vlastních tabulek nyní předem kontroluje předpovězený
počet vůči již vyhrazené kapacitě a vyžaduje shodu skutečně spotřebovaného
počtu s předpovědí. Hostitelské testy pokrývají sdílené prefixy i běžná
překročení hranic 2 MiB, 1 GiB a 512 GiB jako celá čísla. Dosavadní QEMU
markery aktivace tabulek a návratu z přerušení nově vyžadují i tuto shodu.
Nevznikají nové alokace tabulek, mapování ani přístupy k vysokým adresám.
Přísný jednostránkový experimentální ELF zůstává zachován. Sériové
výpisy sdílejí shodný prefix a sufix při zachování bajtů, pořadí a kontrol
chyb; duplicitní kontroly velikosti a kroku mapy jsou soustředěny v objektu
inventáře, který je provádí před čtením známé vlastněné mapy.

## Nativní formát položek bootstrapu

Architekturní objekt `paging_entry.c` poskytuje čisté konstruktory pro
dosavadní odkazy tabulek v režimu jádra a tři pevné režimy koncových
položek: čtení a spouštění kódu, čtení nespustitelných metadat a čtení
a zápis nespustitelného zásobníku. Skutečná konstrukce vlastních tabulek
používá tyto konstruktory namísto opakovaného skládání bitů. Získání
adresního pole je nadále čistý číselný výpočet; dosavadní kontrola vlastnictví
omezuje každou dereferenci tabulky na již vyhrazený prostor. Hostitelské
testy ověřují přesné hodnoty položek a zpětné získání číselného rámce nad
4 GiB bez přístupu k této adrese. Dosavadní test tabulek kontroluje
nezměněná oprávnění všech skutečně mapovaných stránek a přesný počet
spotřebovaných tabulek. QEMU nadále vyžaduje všech jedenáct markerů.
Nevznikají nová mapování, adresy, alokace ani režimy přístupu.

## Plán vlastněných koncových položek a zpětná kontrola

Nativní objekt `bootstrap_owned_leaf.c` vypočítává přesnou očekávanou
koncovou položku pro stránku dříve vyhrazeného kódu či dat a mimo toto
rozložení žádnou položku neurčuje. Skutečná konstrukce tabulek využívá
stejný plán pro každou stránku kódu a dat a ihned přečte každou vytvořenou
položku dosavadním průchodem výhradně vlastněných tabulek před povolením
aktivace. Konstrukce nadále odmítá nahrazení již existující koncové položky
a vyžaduje přesný plánovaný počet stránek tabulek; hostitelský test
nezávisle ověřuje každé konečné mapování vůči jeho pevnému režimu přístupu.
Samostatný test metadat ověřuje všech 56 plánovaných stránek (jednu kódu a
55 dat) pro běžné číselné adresy nad 4 GiB, včetně známé mezery a koncové
hranice bez dereference. Původní jednostránkový ELF a všech jedenáct QEMU
markerů zůstávají povinné. Na velikost je laděn pouze experimentální
payload; nepřidává se nová alokace, mapování ani přístup.

Stejný nativní objekt nyní kromě počtu stránek pod a od hranice 4 GiB výše
uvádí počet stránek největší normalizované oblasti konvenční paměti. Jde o
předběžnou statistiku fragmentace: mezera nebo změna atributů firmwaru
zůstává hranicí oblasti. Experimentální payload před dosavadním markerem
ověřuje, že největší oblast není prázdná ani větší než celý inventář.
Hostitelské testy pokrývají obě strany hranice 4 GiB, její překročení a
sousední oblasti s různými atributy. Žádná oblast není vybrána pro alokaci,
mapována ani uvolňována; produkční jádro a alokátor VM tuto statistiku
zatím nepoužívají.

Samostatný nativní diagnostický objekt `bootstrap_memory_type.c` poskytuje
textové názvy patnácti typů paměti z EFI hlavičky v repozitáři a výslovný
název „unknown“ pro ostatní hodnoty. Vstupní smoke skript sestaví objekt
jako ELF32 i ELF64 a spustí hostitelský test proti skutečnému EFI enumu.
Diagnostický objekt se nelinkuje do jednostránkového payloadu a neurčuje,
které oblasti jsou dostupné, nemapuje, nerezervuje ani neuvolňuje je.
Jedenáct etap běhu i kvalifikační brána vydání zůstávají nezměněny.

### Samostatná diagnostika přes bmake

Původní přenositelné objekty popisu typu a statistiky paměti mají
samostatný cíl bmake. Shellový vstupní skript sestaví NetBSD make přímo
ze zdrojů repozitáře přes `tools/make/configure`; nepotřebuje systémový
bmake ani Python. Z kořene repozitáře:

```sh
mkdir -p ../obj.diagnostics
sh minix/kernel/arch/x86_64/experimental/build_diagnostics.sh 32 ../obj.diagnostics
sh minix/kernel/arch/x86_64/experimental/build_diagnostics.sh 64 ../obj.diagnostics
```

Alternativou je jednorázová volba `both` s novým externím adresářem.
Výstupy jsou oddělené `obj.i386` a `obj.amd64`, každý obsahuje dva
relokovatelné objekty se správným ELF class a typem procesoru. Existující
vybraný adresář skript odmítne přepsat. Překladač musí umět sestavit
freestanding objekty s `-m32` nebo `-m64`; hostitel potřebuje
`readelf`. Původní bootstrap make vyžaduje cesty bez mezer. Druhý
běh make se záměrně nefunkčním překladačem ověřuje, že objekty již jsou
aktuální. Původní EFI smoke spouští stejný postup pro oba cíle před
dosavadními hostitelskými testy a etapami QEMU. Nevzniká jádro ani nové
spustitelné programy pro hostovaný systém; kvalifikační brána vydání
zůstává nezměněna.

### Samostatné části ovladačů s cílovými hlavičkami

Kontrola přenositelných částí ovladačů používá jediný seznam zdrojů
bmake v `releasetools/Makefile.x86-driver-cores`. Chceme-li ponechat
relokovatelné objekty k prohlédnutí namísto dočasné kopie CI:

```sh
mkdir -p ../obj.driver-cores
sh releasetools/build_x86_driver_cores.sh 32 ../obj.driver-cores
sh releasetools/build_x86_driver_cores.sh 64 ../obj.driver-cores
```

Volba `both` sestaví oba modely jediným během v novém externím
adresáři. Hostitelský překladač (`HOST_CC`, výchozí cc) sestaví
nbmake ze zdrojů repozitáře. Překladač objektů (`CC`, výchozí cc)
použije cílové hlavičky MINIXu pro zvolený datový model a
`-nostdinc`, takže chybějící deklarace nenahradí hlavičky
hostitelské libc. Každá architektura má vlastní pohled hlaviček,
objekty s příponou modelu ELF a automaticky vytvořené závislosti na
C hlavičkách. Sestavení ověřuje relokovatelný ELF, jeho třídu a
typ procesoru, seznam výstupů a opakovaný make s nefunkčním překladačem
potvrzuje aktuálnost objektů. Dosavadní hostitelské funkční testy
zůstávají samostatné; tento cíl kompiluje pouze 18 původních
přenositelných částí pro každý model. Nelinkuje celý ovladač ani
neprovádí přístup k hardwaru, DMA, IRQ či IPC.
Kvalifikační brána jádra a vydání zůstává nezměněna.

Výstup bmake pro každý model nově obsahuje deterministický statický
archiv `libminix-x86-cores.32.a` nebo `libminix-x86-cores.64.a`.
Archiv vždy vzniká z jediného seznamu zdrojů znovu, aby v něm nezůstaly
staré členy. Sestavení porovnává pořadí a skutečný obsah členů archivu
s původními objekty, kontroluje úplný index externích symbolů
a provede relokovatelný link celého archivu
(`minix-x86-cores.32.rel` nebo `minix-x86-cores.64.rel`), aby ověřilo,
že sada definovaných symbolů zůstala zachována. Je třeba použít
GNU-kompatibilní ar, nm, ld a readelf. Druhý make nezměněných vstupů
nesmí spustit překladač ani archivátor.
Relokovatelný výstup není služba MINIXu ani spustitelný program;
tato kontrola nevyžaduje ani nekvalifikuje hardware či systémové služby.

Samostatný test spotřebitele nyní ověřuje také běžný výběr členů archivu,
nikoli pouze link všech členů. S cílovými hlavičkami sestaví dva typované
odkazy na stávající veřejná rozhraní převodu jednotek balloon a metadat
verze 9P. Běžný `ld -r` s testovacím objektem a archivem (bez volby
whole-archive) musí vyřešit právě tyto požadované odkazy a zachovat
definice ze dvou vybraných členů, bez exportů nesouvisejících členů.
Výstupy `consumer/core-consumer.32.rel` a
`consumer/core-consumer.64.rel` nemají vstupní bod. Nikdy se nespouštějí,
nevolají žádnou funkci, nezakládají relaci ani nespouštějí hardware;
zbývající závislosti cílových knihoven tím nejsou kvalifikovány.

### Samostatné cílové bitové funkce libc

Samostatný archiv bmake sestavuje stávající C implementace
`ffs`, `ffsl`, `ffsll`, `popcount32` a `popcount64` ze
společné libc bez hlaviček hostitele a bez startovacích objektů.
Používá stejný pohled cílových hlaviček jako přenositelné části
ovladačů. Z kořene repozitáře:

```sh
mkdir -p ../obj.libc-bits
sh releasetools/build_x86_libc_bits.sh 32 ../obj.libc-bits
sh releasetools/build_x86_libc_bits.sh 64 ../obj.libc-bits
```

Volba `both` jedním během sestaví oba nové externí adresáře modelů.
Pět relokovatelných objektů pro každý model je zabaleno do
`libminix-bits.32.a` a `libminix-bits.64.a`. Sestavení ověřuje
obsah členů, úplný index symbolů i příslušnost nativního aliasu
`popcountl` k 32bitové nebo 64bitové implementaci.
Typovaný test odkazuje na všech osm veřejných bitových funkcí.
Běžné relokovatelné linkování pouze z archivu nesmí ponechat žádný
nedefinovaný symbol; nepřipojuje libc hostitele ani startovací objekt.
Dosavadní numerický hostitelský test zůstává samostatný; nový test se
nespouští a nekvalifikuje celou nativní libc ani vydání.

### Samostatné cílové řetězcové a radix64 funkce libc

Stejná pravidla bmake sestavují stávající veřejná rozhraní `a64l`,
`l64a`, `l64a_r`, `strchrnul`, `mempcpy`, `wmemcpy` a
`wmempcpy`. Sedmým zdrojovým členem tohoto odděleného archivu je
společná přenositelná C implementace `memcpy`, nikoli symbol hostitele
ani náhrada architekturně specifického assembleru. Z kořene repozitáře:

```sh
mkdir -p ../obj.libc-strings
sh releasetools/build_x86_libc_strings.sh 32 ../obj.libc-strings
sh releasetools/build_x86_libc_strings.sh 64 ../obj.libc-strings
```

Stejně jako u bitových funkcí je pro nový externí adresář podporována
volba `both`. Pro každý model vzniká `libminix-strings.32.a` nebo
`libminix-strings.64.a` a samostatný typovaný test linku. Ten odkazuje
na sedm jmenovaných rozhraní, nikoli přímo na `memcpy`; objekty
kopírovacích funkcí je musí importovat a vlastní archiv musí závislost
poskytnout. Kontrola ověřuje přesný obsah členů, index symbolů,
typované veřejné importy a absenci nedefinovaných symbolů po
relokovatelném linku pouze z archivu. Nepoužívají se hlavičky ani
knihovny hostitele a test se nespouští. Nejde o náhradu
architekturně specifické produkční libc ani kvalifikaci celého
nativního userspace.

### Samostatné cílové řadicí a vyhledávací funkce libc

Rámec archivů podporuje také samostatnou skupinu funkcí bez závislosti
na alokátoru: `qsort`, `qsort_r` a `bsearch`, ze stávajících
zdrojů `qsort.c` a `bsearch.c`. Stávající implementace
`heapsort` a `mergesort` vyžadují pomocné alokace a jsou proto
záměrně vyloučeny. Z kořene repozitáře:

```sh
mkdir -p ../obj.libc-sort
sh releasetools/build_x86_libc_sort.sh 32 ../obj.libc-sort
sh releasetools/build_x86_libc_sort.sh 64 ../obj.libc-sort
```

Volba `both` sestaví oba nové externí adresáře modelů. Archivy
`libminix-sort.32.a` a `libminix-sort.64.a` obsahují dva
relokovatelné cílové objekty; sestavení ověří obsah členů, index
symbolů i to, že ani jeden objekt nemá nedefinovaný symbol.
Typovaný test kontroluje tři veřejná rozhraní včetně kontextového
parametru `qsort_r` a nativního `size_t` daného modelu.
Běžné relokovatelné linkování pouze z archivu vyřeší všechny tři
symboly bez knihovny hostitele či startovacího objektu a bez
zbývajících nedefinovaných odkazů. Test se nespouští; dosavadní
numerické a funkční hostitelské testy zůstávají samostatné a tento
krok nekvalifikuje celou nativní libc ani vydání.

### Samostatné cílové klasifikační funkce libc pro floating point

Společný rámec bmake sestavuje stávající nativní klasifikační
implementace s rozšířenou přesností `long double` (`__fpclassifyl`,
`__isfinitel`, `__isinfl`, `__isnanl` a `__signbitl`).
První čtyři vybírají skutečný C zdroj i386 nebo x86_64, pátá používá
obecnou IEEE implementaci již kontrolovanou v nativních testech typů.
Z kořene repozitáře:

```sh
mkdir -p ../obj.libc-fpclass
sh releasetools/build_x86_libc_fpclass.sh 32 ../obj.libc-fpclass
sh releasetools/build_x86_libc_fpclass.sh 64 ../obj.libc-fpclass
```

Volba `both` sestaví oba nové externí adresáře modelů. Archivy
`libminix-fpclass.32.a` a `libminix-fpclass.64.a` obsahují pět
cílových objektů; kontrolován je obsah členů, index symbolů i absence
externích závislostí. Typovaný test pouze pro link používá skutečné
cílové hlavičky math a machine/float, ověřuje 64bitovou mantisu a
uložení `long double` podle modelu (12 nebo 16 bajtů) a odkazuje na
všech pět funkcí. Běžné relokovatelné linkování pouze z archivu nesmí
ponechat nedefinované symboly a nepřipojuje knihovnu hostitele ani
startovací objekty. Test se nespouští ani nenastavuje prostředí
floating point; dosavadní numerický hostitelský test zůstává samostatný.
Tím není kvalifikována celá nativní libc.

### Samostatný cílový kontrolní součet metadat disklabel z libutil

Společný rámec archivů sestavuje existující C funkci
`lib/libutil/disklabel_dkcksum.c` pro kontrolní součet dat v paměti.
Jde o podmnožinu libutil, nikoli implementaci libc nebo diskovou
službu. Implementace množin signálů zde není součástí nezávislého
archivu, protože závisí na runtime rozhraní errno.
Z kořene repozitáře:

```sh
mkdir -p ../obj.libutil-disklabel
sh releasetools/build_x86_libutil_disklabel.sh 32 ../obj.libutil-disklabel
sh releasetools/build_x86_libutil_disklabel.sh 64 ../obj.libutil-disklabel
```

Volba `both` sestaví oba nové externí adresáře modelů. Archivy
`libminix-disklabel.32.a` a `libminix-disklabel.64.a` obsahují
jeden cílový objekt kontrolního součtu dat bez externích závislostí.
Typovaný test kontroluje skutečnou hlavičku libutil, již ověřené
404bajtové trvalé rozložení disklabel a nativní uložení struktury
404/408 bajtů včetně pevné pozice kontrolního součtu.
Běžné relokovatelné linkování pouze z archivu vyřeší typovaný odkaz
bez hlaviček či knihoven hostitele a bez startovacích objektů.
Nový test se nespouští; dosavadní hostitelské testy s platnými daty
disklabel v paměti zůstávají samostatné. Nejde o kvalifikaci diskového
I/O, instalátoru, souborového systému ani celého cílového libutil.

### Samostatné cílové délky běžných a širokých řetězců

Společný rámec bmake sestavuje existující C funkce `strnlen` a
`wcsnlen` proti skutečným cílovým hlavičkám. Veřejná deklarace již
implementované funkce `wcsnlen` je doplněna pod stávající podmínku
viditelnosti POSIX.1-2008.

```sh
mkdir -p ../obj.libc-length
sh releasetools/build_x86_libc_length.sh both ../obj.libc-length
sh releasetools/test_x86_libc_length.sh
```

Každý archiv obsahuje dva cílové objekty pro daný model. Typovaný link
vyřeší obě funkce bez knihovny hostitele a nedefinovaných odkazů.
Samostatný nativní hostitelský test amd64 využije již slinkované cílové
objekty pro běžné délky prázdných a neprázdných řetězců; hostitel
poskytne startovací kód procesu. Nejde o kvalifikaci guest userspace ani
celého nativního vydání libc. Sestavení a link ELF32 se ověřují samostatně.

### Samostatné cílové vyhledávání a porovnávání širokých znaků

Společný cíl bmake sestavuje existující C funkce `wcschr`, `wcsrchr`,
`wmemchr`, `wmemcmp`, `wcscmp`, `wcsncmp`, `wcslen`, `wcsspn`, `wcsstr`, `wcscspn` a `wcspbrk`
proti skutečným cílovým hlavičkám. Archiv obsahuje přenositelný C `memset`
a dalších pět existujících funkcí: `wcscpy`, `wcsncpy`, `wcscat`, `wcsncat`, `wmemset`.
Dále zahrnuje `wcslcpy`, `wcslcat`, `wmemmove` a přenositelný C `memmove`.
Řeší závislosti `wcslcat` na `wcslen`, `wmemmove` na `memmove` a `wcsstr` a `wcscspn` na `wcslen` a `wcspbrk` na `wcschr`.

```sh
mkdir -p ../obj.libc-wsearch
sh releasetools/build_x86_libc_wsearch.sh both ../obj.libc-wsearch
sh releasetools/test_x86_libc_wsearch.sh
```

Každý archiv obsahuje dvacet jedna cílových objektů pro daný model. Typovaný test
ověřuje cílové `size_t` a 32bitové `wchar_t`; relokovatelný link pouze
z archivu vyřeší všech dvacet jedna veřejných funkcí včetně přímo odkazovaného `memset`.
Překladač může nulování filtru vložit přímo nebo odkázat na `memset` z archivu;
nesouvisející importy jsou nadále zakázány. Ověřuje se také běžné kopírování,
zřetězení, nulová délka, doplnění nulami a přesun překrývajících se polí. Samostatný funkční test na hostiteli amd64
běžně vyhledává a porovnává široké řetězce a pole s již slinkovanou
cílovou implementací. Sestavení a link ELF32 se ověřují samostatně.
Nejde o kvalifikaci guest userspace ani celého vydání libc.

### Samostatný cílový převod dvojic bajtů

Existující C funkce `swab` se sestavuje do samostatného archivu
proti skutečným cílovým hlavičkám. Typovaný test ověřuje nativní
`ssize_t` daného modelu a vyřeší veřejný symbol relokovatelným
linkem pouze z archivu bez nedefinovaných odkazů.

```sh
mkdir -p ../obj.libc-swab
sh releasetools/build_x86_libc_swab.sh both ../obj.libc-swab
sh releasetools/test_x86_libc_swab.sh
```

Nativní hostitelský test amd64 kontroluje běžný převod dvojic bajtů
v nepřekrývajících se polích sudé a liché délky se slinkovanou
cílovou implementací. Model ELF32 je sestaven a slinkován samostatně.
Jde o kontrolu uživatelské knihovny, nikoli kvalifikaci guest či vydání.

### Samostatné cílové celočíselné absolutní hodnoty

Archiv sestavuje existující přenositelné C implementace funkcí `abs`,
`labs`, `llabs` a `imaxabs`. Typované odkazy používají skutečné
cílové hlavičky a ověřují 32bitový int, nativní long daného modelu
a 64bitový long long a intmax_t. Archiv se čtyřmi členy vyřeší všechny
čtyři veřejné symboly bez externích závislostí pro každý model.

```sh
mkdir -p ../obj.libc-magnitude
sh releasetools/build_x86_libc_magnitude.sh both ../obj.libc-magnitude
sh releasetools/test_x86_libc_magnitude.sh
```

Nativní hostitelský test amd64 volá slinkované cílové C implementace
pro běžné kladné, záporné i nulové hodnoty s reprezentovatelnou
absolutní hodnotou, včetně hodnot větších než 32 bitů pro širší typy.
Sestavení a link ELF32 se ověřují samostatně. Přenositelné C objekty
nenahrazují stávající produkční architekturní implementace ani
nekvalifikují celý nativní uživatelský prostor.

### Samostatné cílové celočíselné dělení a zbytek

Existující C funkce `div`, `ldiv`, `lldiv` a `imaxdiv` se
kontrolují proti skutečným cílovým hlavičkám včetně čtyř výsledkových
struktur a nativního long. Samostatný archiv linkuje `div` a `ldiv`
pro ELF32 a všechny čtyři funkce pro ELF64.

```sh
mkdir -p ../obj.libc-division
sh releasetools/build_x86_libc_division.sh both ../obj.libc-division
sh releasetools/test_x86_libc_division.sh
```

Test samostatně sestaví i širší dělení pro ELF32 a vypíše importy
z běhové podpory překladače. Ověřený GCC vyžaduje `__divmoddi4`;
jejich link ELF32 zatím není kvalifikován a nenahrazuje se
knihovnou hostitele. Nativní hostitelský test amd64 využívá slinkované
cílové C objekty pro běžné reprezentovatelné podíly a zbytky s nenulovým
dělitelem. Nejde o kvalifikaci celého nativního libc či guest runtime.

### Startovací objekty uživatelského prostoru

Původní architekturní `crt0.S` a společný `crt0-common.c` se
přeloží a relokovatelně spojí jako ELF32 i ELF64 proti cílovým
hlavičkám. Pro běžný MINIX amd64 není nutná dosud nepřipravená
profilovací hlavička; ostatní cíle a profilovací start zůstávají beze
změn. Ověřují se vstupní symboly, nativní šířka `environ`,
`__progname`, `__ps_strings` a skutečné zbývající odkazy na libc.
Původní i386 profilovací objekt se ověřuje samostatně.

`sh releasetools/test_x86_crt0.sh`

Jde o překlad a částečný link; nikoli spuštění nativního procesu,
profilovací variantu AMD64 nebo celý link programu v cílovém MINIXu.
Stejný test generuje nativní identifikační konstanty pomocí nástroje
genassym a manifestu CSU z repozitáře, překládá existující crti, crtn,
crtbegin, crtbeginS, crtend a sysident pro oba modely a částečně propojuje
obě běžné startovací varianty. Symboly init/fini a seznamu konstruktorů
se vyřeší interně, DSO handle má cílovou šířku ukazatele a skutečná
identifikační ELF poznámka MINIXu je přítomna. Test nespouští program
ani sdílenou knihovnu v cílovém systému.

Test dále překládá existující zdroje životního cyklu MINIX libc
`initfini.c`, `atexit.c`, `exit.c` a `getprogname.c` s produkčním
nastavením MINIX `_LIBC` a běžným testovacím programem v C. Částečný
link ELF32 a ELF64 propojí vstup programu, inicializaci libc,
registraci ukončovacích funkcí a zjištění názvu programu. U spojeného
objektu se znovu ověří nativní šířka startovacích proměnných a ELF
poznámka MINIXu. Alokace a ukončení procesu prostřednictvím jádra
zůstávají externími závislostmi. Hostitelská libc se nelinkuje; test
nevytváří ani nespouští spustitelný program a nekvalifikuje inicializaci
procesu ani celé libc.

Druhý běžný testovací program v C používá funkce `getopt` a
`getopt_long` z existujících zdrojů libc spolu s přenositelnými
implementacemi `strchr`, `strlen` a `strncmp` v C. Částečný link s již
ověřenými startovacími objekty a životním cyklem propojí obě funkce pro
zpracování voleb, jejich společný stav a tři řetězcové funkce v ELF32
i ELF64. Ukazatel `optarg` má šířku ukazatele daného cíle, čtyři
celočíselné stavové proměnné zůstávají 32bitové. ELF poznámka MINIXu
je přítomna. V tomto mezikroku linku zůstávají zjišťování proměnných
prostředí, diagnostický výstup a ukončení nativního procesu externími
odkazy. Jde o kontrolu
překladu a linku, nikoli běhu programu nebo celého nativního procesu.

Další částečný link přidává skutečné implementace `getenv.c` a
`_env.c`, jejich společný červeno-černý strom a závislosti pro
řetězce a paměť spolu s typovaným voláním `getenv` a `getenv_r`.
Propojí externí odkaz na prostředí z předchozího programu pro oba
modely ELF32 a ELF64. Ověří se i výběr nativního zdroje:
`strcspn.c` dodává funkci `strcspn` v ELF32, zatímco v ELF64 ji
dodává společná implementace ve `strspn.c`. Propojený objekt
zachovává ELF poznámku MINIXu a nativní šířku `environ` a
`optarg`. U dvou existujících zdrojů s nepoužitými parametry
zpětného volání či kontextu se vypíná pouze toto jednotlivé
varování, ostatní přísné kontroly zůstávají. V tomto linku prostředí
jsou alokace, errno, diagnostický výstup a ukončení procesu stále externí.
Kontrola překladu a linku nespouští žádnou operaci s prostředím
a nenahrazuje cílovou libc hostitelskou knihovnou.

Následující částečný link přidává skutečné nereentrantní objekty
MINIX libc pro errno (`_errno.c` a `errno.c`) a existující obálky
`reallocarr.c` a `reallocarray.c` spolu s typovaným voláním
veřejných rozhraní pro alokaci polí a errno. ELF32 i ELF64 propojily
přístup k errno a import obálky z implementace prostředí. Objekt
errno má nadále 32bitovou celočíselnou šířku, zatímco existující
`environ` a `optarg` používají šířku cílového ukazatele.
Znovu se ověřuje ELF poznámka MINIXu. V tomto linku obálek polí
zůstávají alokátor, diagnostický výstup a ukončení procesu externími odkazy.
Test kvalifikuje pouze překlad a částečný link; nealokuje paměť,
neověřuje běh errno v nativním procesu ani nespouští cílovou aplikaci.

Částečný link stdio přidává skutečné cílové implementace
`printf`, `fprintf`, `vfprintf`, `fputs`, `fputc`, `puts`,
`warnx` a `vwarnx`, existující tabulku standardních proudů
(`findfp.c`) a potřebné přenositelné řetězcové a paměťové funkce.
V ELF32 i ELF64 propojí běžné odkazy diagnostického výstupu z
předchozího programu. Typovaný testovací klient odkazuje na tato
veřejná rozhraní a slinkovaná tabulka standardních proudů musí mít
velikost přesně tří cílových objektů `FILE` podle skutečné cílové
hlavičky. Znovu se ověřují nativní šířky startovacích proměnných
a ELF poznámka MINIXu. V tomto linku stdio zůstávají obsluha
proudů, závislosti lokalizace a formátování čísel, alokátor a
ukončení procesu externími odkazy. Test nespouští inicializaci stdio ani skutečný
výstup a nelinkuje hostitelskou libc.

Následující krok přidává skutečné implementace zpětných volání
proudů, vyrovnávacích pamětí a vyprázdnění stdio
(`stdio.c`, `fvwrite.c`, `wsetup.c`, `wbuf.c`, `fflush.c`,
`makebuf.c` a `fwalk.c`) spolu s existujícími funkcemi
`setvbuf`, `setbuf`, `fileno`, `ferror`, `feof` a `clearerr`.
Dočasný pohled na cílové hlavičky odpovídá instalaci `fcntl.h`
podle `sys/sys/Makefile`. Částečný link u obou modelů propojí
předchozí odkazy na obsluhu proudů a vyrovnávacích pamětí.
Typovaný klient odkazuje na skutečné veřejné funkce místo stavových
maker; `off_t` zůstává 64bitový a `size_t` odpovídá šířce
cílového ukazatele. Znovu se ověří tabulka tří standardních proudů
a ELF poznámka MINIXu. Operace se soubory vyžadující nativní systém,
lokalizace a formátování čísel, alokace a ukončení procesu zůstávají
externími odkazy. Kontrola překladu a linku neotevírá proudy
ani neprovádí čtení, zápis či vyprázdnění.

Test proudů samostatně ověřuje i cílové aliasy funkce
`snprintf`. CI #136 na Ubuntu GCC 13.3 selhalo na původní
kontrole symbolu `_snprintf`: při výchozím nastavení fortify
překladač používá v `makebuf.c` veřejný import `snprintf`,
zatímco Debian GCC 14.2 interní alias `_snprintf`.
Opravený test přeloží skutečnou cílovou implementaci z
`vsnprintf.c` a ověří stejnou adresu a velikost kódu pro silný
interní symbol a slabý veřejný alias. Právě jeden z těchto
importů musí být v objektu vyrovnávací paměti a zůstat
nevyřešený v částečném linku proudů. Zachovává se nastavení
fortify překladače i ostatní kontroly symbolů, velikostí a ELF
poznámky; selhání nyní vypíše přesné hlášení. Test nelinkuje
implementaci, hostitelskou libc ani cílový spustitelný program.

Následující částečný link formátování přidává skutečné cílové
implementace `vsnprintf.c` a `vasprintf.c`. Propojuje dosud
externí závislost snprintf a ověřuje všech osm párů silného
interního symbolu a slabého veřejného aliasu běžných i
lokalizovaných rozhraní `snprintf`, `vsnprintf`, `asprintf`
a `vasprintf`. Typovaný klient odkazuje na čtyři běžná veřejná
rozhraní; relokovatelné objekty ELF32/ELF64 zachovávají nativní
šířky startovacích proměnných, typů offsetu a velikosti a ELF
poznámku MINIXu. Lokalizace, konverze čísel, alokátor, souborové
operace a ukončení procesu zůstávají externími závislostmi.
Test nespouští formátování ani alokaci v nativním hostovaném systému.

Další fáze locale dat propojuje s tímto programem skutečné objekty
`global_locale.c`, `localeconv.c` a `nl_langinfo.c`. Globální locale
a C locale musejí mít velikost cílové struktury `struct _locale`;
skutečná cache C locale odpovídá `struct _locale_cache_t`.
Typovaný klient importuje běžné i explicitní locale dotazy. Nativní
locale handle a existující startovací proměnné odpovídají šířce
cílového ukazatele. Konverze znaků, výchozí rune tabulka, chybové
texty, konverze čísel, alokátor a souborové operace zůstávají externí.
Jde o kontrolu překladu a linku, nikoli o běh locale v MINIXu.

Následující částečný link přidává skutečný uložený soubor
`lib/libc/gen/errlist.c` a typovaného klienta veřejné tabulky/počtu
chyb. Samostatný `sh releasetools/test_minix_errno_table.sh` ověřuje
shodu 96 standardních kladných hodnot errno s cílovou hlavičkou
a zachování historické tabulky 99 položek (včetně 0, 97 a 98).
Oba ELF modely ověří celočíselný počet, ukazatel, velikost tabulky,
externí nativní závislosti a ELF poznámku MINIXu. Kvalifikuje se
existující libc data, nikoli běh hostovaného systému ani nová
interpretace interních stavů služeb. Historický AWK generátor
používají i jiné sestavovací cesty; jejich regenerace a mapování
nejsou součástí tohoto částečného linku.

Následující částečný link přidává skutečný nativní výchozí rune objekt
z `runetable.c` a proměnné velikosti vícebajtových znaků z
`__mb_cur_max.c`. Typovaný klient importuje výchozí rune objekt
a standardní hodnotu `MB_CUR_MAX`. Oba ELF modely ověří jeho skrytou
viditelnost a velikost dle cílové deklarace `_RuneLocale`, nativní
šířky size_t obou proměnných, rozměry historické errno tabulky a MINIX
poznámku. Skutečný poskytovatel konverze citrus, znakové tabulky C,
konverze čísel, alokátor a souborové operace zůstávají externí.
Nejde o kvalifikaci běhu konverze znaků ani nativního hostovaného systému.

## Předpoklad plného buildu: strojová část libc MINIXu

Kontrola připravenosti stále odmítá plné sestavení nástrojů a systému
pro amd64, ale první chybějící architekturní manifest libc nyní obsahuje
skutečný nativní kód: `minix/lib/libc/arch/x86_64/Makefile.inc`.
Jednotka `cpu_helpers.c` poskytuje běžné uživatelské dotazy CPUID,
historickou třídu procesoru, příznaky procesoru a dvě 32bitové poloviny
čítače cyklů. Pomocná funkce rámce zásobníku vrací nativní šířku adresy.
Společná funkce čítače již nepotřebuje souborové hlavičky. Nevytváří
nativní vstup IPC, kontext signálu, volání jádra ani operaci zařízení.
Nativní implementace neoznamuje staré selektory vstupu i386. Rozšíření
VMware pro hostitelský čas zde není kvalifikováno.

`sh releasetools/test_amd64_machine_libc.sh` sestaví nebo použije
nativní hostitelský NetBSD make, vyhodnotí skutečný architekturní
manifest, přeloží ELF64 zdroje, vytvoří archiv a relokovatelný objekt
se šesti definovanými symboly. Zkontroluje i společnou hlavičku,
funkci čítače a diagnostický zdroj jako i386 ELF32 a spustí běžné
testy pozorování procesoru na hostiteli. Nejde o běh hostovaného
MINIXu, kompletní libc ani plný cílový toolchain.

Zbývá nativní manifest a linker skript jádra, hlavička stránkování
VM, IPC konstanty a manifest nativních systémových volání libc.
Architekturní manifest libsys nyní začíná společným modulem čítače níže. Pouhá přítomnost souborů nestačí pro
kvalifikaci. Kontrola plného buildu zůstává uzavřená, dokud nebude
skutečně ověřeno jádro, VM, IPC a uživatelský systém.

## Předpoklad plného buildu: společná část čítače x86 v libsys

Skutečný architekturní manifest libsys pro amd64 nyní vybírá stejný
zdroj výpočtů čítače jako i386. Nativní čtení čítače a rozdíl jeho
hodnot linkují s již sestavenými strojovými funkcemi libc.
Převod cyklů na mikrosekundy používá explicitně známou frekvenci;
stávající kalibrovaná obálka i386 používá tyto společné výpočty.
Není aktivována kalibrace přes jádro amd64, služba čekání, dotaz
na nečinnost, ovladače ani nativní IPC. Společné pomocné funkce
dělení a skládání 64bitových hodnot zachovávají historické
32bitové poloviny v LP64 i ILP32 beze změny veřejných signatur.

Společný test ověřuje skutečný seznam zdrojů libsys přes nbmake,
přeloží oba datové modely, relokovatelně propojí původní kalibrovanou
obálku i386 a nativní ELF64 archiv s již vytvořeným archivem libc.
Běžné hostitelské testy ověřují poloviny hodnot, rozdíl čítače
a převod se známou frekvencí. Ostatní nativní služby libsys a
plný build zatím nejsou kvalifikovány.

## Předpoklad plného buildu: oddělený x86 cross Binutils

Nativní konfigurace sestavení odlišuje `x86_64-elf64-minix` od
existujícího `i586-elf32-minix` (a ARM ELF32). Neověřené volby
zařízení amd64 mají explicitní vypnuté výchozí hodnoty, takže
make vyhodnotí architekturu bez výběru neportovaných funkcí.
Kontrola plného buildu `build.sh` se tím neotevírá.

Další patch Binutils 2.23.2 přidává nativní ELF64 BFD cíl a
emulaci linkeru `elf_x86_64_minix` s běžným x86-64 ELF formátem
a existující konvencí linkeru MINIXu. Clang má přípravu výběru
x86-64 MINIX target-info a ovladače assembleru/linkeru; samotné
sestavení Clangu a nové testy ovladače/předzpracování zůstávají
samostatnou kvalifikací.

Pro samostatnou sestavu cílových Binutils použijte ověřený lokální
originální archiv GNU:

```sh
JOBS=4 sh releasetools/build_x86_minix_binutils.sh 64 /path/binutils-2.23.2.tar.bz2 ../binutils-amd64
JOBS=4 sh releasetools/build_x86_minix_binutils.sh 32 /path/binutils-2.23.2.tar.bz2 ../binutils-i386
```

Skript ověří SHA-256 podepsaného archivu, aplikuje patche repozitáře
v pořadí a sestaví GAS, LD a binutils (nikoli Gold). Test provede
skutečný překlad ELF objektů, relokovatelný a statický link a
zkontroluje poznámku MINIXu z cílových hlaviček. Testovací spustitelný
soubor se **nespouští**. Nejde o kompletní Clang, dynamický linker,
jádro ani plné vydání systému.

Konfigurace LLVM nyní používá stejnou hodnotu `MACHINE_GNU_PLATFORM`
jako názvy cílových nástrojů. Dříve skutečná konfigurace LLVM stále volila
`x86_64-elf32-minix`. Nativní nbmake ověřuje trojici architektur a
skutečný argument `--host`. Pro tyto testy samotného hostitelského Clangu je
volitelný Gold plugin explicitně vypnut (výchozí sestavení nezměněno).
S hostitelským nbmake není potřeba archiv Binutils ani hlavička pluginu:

```sh
sh releasetools/test_x86_minix_llvm_config.sh /path/to/nbmake
JOBS=4 sh releasetools/test_x86_minix_clang_host.sh /path/to/nbmake ../clang-host-check
```

První test spouští skutečnou konfigurační úlohu LLVM pro amd64, i386 a ARM
a kontroluje vytvořené makro cíle i konfiguraci Clangu. Druhý sestavuje
skutečné knihovny LLVM Support, TableGen, Option a MC, oba generátory
TableGen, hlavičky a knihovny Clang Basic a Driver přes nativní nbmake.
Hostitelský test z těchto knihoven ověřuje identifikaci MINIXu, velikost
ukazatele a long a obvyklé plány příkazů assembleru a linkeru pro obě
x86 architektury. Výstupní adresář musí být nový. Plánované příkazy se
nespouštějí. Nativní runtime a plné vydání systému stále vyžadují kvalifikaci.

Pro pokus o sestavení kompletního hostitelského cross překladače (nikoli
vydání MINIXu) přidejte k témuž příkazu s novým výstupním adresářem `full`.
Sestaví se všechny knihovny požadované manifestem `tools/llvm-clang` a
skutečný Clang, kterým se ověří běžné ELF32 a ELF64 objekty. Delší sestavení
běží v oddělené CI úloze pro větev `tests/minix-amd64-clang-*`, mimo krátké
testy portu, bez spuštění cílových programů nebo otevření kontroly plného
vydání. [Plný CI hostitelského překladače #2](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51640039175)
prošel na `d572de77858bfac118742a69b9b3aee0335ec911`: skutečný Clang
vytvořil ELF32 i ELF64 objekty. Nejde o sestavení nativního systému.

Nativní startup link nově zahrnuje také oba skutečné zdroje libc pro převod
vícebajtových znaků (`multibyte_c90.c` a `multibyte_amd1.c`) z manifestu libc.
Typovaný klient s cílovými hlavičkami odkazuje na `mbrtowc`, `mbsinit` a
`wcrtomb`. Relokovatelný link ELF32/ELF64 ověřuje veřejná rozhraní C90 a
AMD1 včetně variant pro locale, identifikační poznámku MINIXu, 128bajtový
`mbstate_t` a čtyřbajtový `wchar_t`. Jde o kvalifikaci linku a ABI existující
statické cesty Citrus, nikoli spuštění nativního systému, dynamických
locale nebo kvalifikaci kompletní libc.

Samostatný plný build hostitelského překladače nově spouští kompletní
nativní test startup objektů a relokovatelného linku přímo nově sestaveným
Clangem s explicitními cíli MINIXu a jeho vlastními hlavičkami. Běžný
hostitelský překladač zůstává pro fixture spouštěné na hostiteli;
kontroly překladu, symbolů, velikostí ABI a poznámky MINIXu se zachovávají.
[CI #3](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51646611752)
prošel na `dc8e59177385a399e8c1479c03d1246cd49c9563` (39 kontrol startupu).

Další kvalifikace využívá dvě samostatně sestavené varianty MINIX Binutils
2.23.2. Nastavte obě proměnné `X86_BINUTILS32` a `X86_BINUTILS64` na jejich
adresáře sestavení; zadání jediné není povoleno. Test startupu používá
skutečnou emulaci linkeru MINIXu, cílové nástroje archivu a nezávislé
ověření ELF. Nativní objekty gdtoa vybírá linker z reálného archivu podle
požadovaných symbolů. Samostatný CI ověřuje SHA-256 stejného zdrojového
archivu před oběma sestaveními. Jde o kvalifikaci kombinace Clang + Binutils,
nikoli spuštění nativního systému. Brána plného vydání zůstává nezměněna.

## Předpoklad plného buildu: knihovna vláken MINIXu

Běžné pořadí sestavení vyžaduje `minix/lib/libmthread` před libc.
Kvalifikace nativního SDK využívá produkční Makefile přes nbmake
a kontroluje instalovanou veřejnou hlavičku. Pro i386 sestaví a nainstaluje
kompletní archiv (jedenáct objektů). Původní kvalifikace AMD64 sestavila
tři objekty; nyní sestaví deset produkčních cílů: `attribute.o`, `condition.o`,
`event.o`, `key.o`, `mutex.o`, `pthread_compat.o`, `queue.o`, `rwlock.o`, `misc.o` a `scheduler.o`.
Skupina je relokovatelně spojena bez instalace neúplného archivu.
Poslední dva objekty jsou pouze přeloženy a slinkovány, importy nativního kontextu zůstávají nevyřešené;
životní cyklus klíčů se neprovádí přes hostitelské ABI pthread. Test ověřuje třídu ELF
a architekturu, propojí běžnou kompatibilní obálku mutexu se skutečnou
implementací a klienta atributů vláken. Klient AMD64 používá běžné
alokační ABI C hostitele, nepřepíná kontext cílového vlákna.

Izolovanou kvalifikaci spusťte pomocí hostitelského nbmake:

```sh
sh releasetools/test_native_host_compat.sh /path/to/nbmake
```

Veřejné rozhraní `machine/vmparam.h` pro jednotky stránek AMD64 je nyní
instalováno (viz níže). Zbývá nativní vytvoření a uvolnění zásobníku
v `allocate.c` a následná kvalifikace nativních kontextových rozhraní
používaných plánovačem. Ty závisejí na cílovém VM a implementaci
kontextu v libc, nikoli na náhradě z hostitelského Linuxu. Kontroly
nepodporované platformy musí zůstat zachovány, dokud nebude možné tyto
části ověřit. Úplná knihovna musí před kvalifikací pro plné vydání projít
nativními testy běžného životního cyklu vlákna. Plné vydání AMD64 ani
boot nativního systému nejsou tímto testem ověřeny.

## Předpoklad nativního release: přenositelné formátování libutil

Test nativního SDK sestavuje produkční cíle `lib/libutil` `strpct.o`,
`snprintb.o` a generovaný `parsedate.o` pro obě třídy ELF. Ověřuje instalovanou veřejnou
hlavičku a záznam METALOG; běžného typovaného klienta pro formátování a datum relokovatelně
linkuje se skutečnými objekty. Hostitelská kompatibilní knihovna
nezávisle testuje stejný zdroj snprintb. Skutečný graf závislostí make
generuje parser data pomocí produkčního NetBSD BYACC sestaveného přes
`tools/yacc`. Nezávislý běžný parser vrací očekávaný výsledek aritmetiky;
`parsedate.o` se skutečně přeloží a relokovatelně spojí; nativní časové
importy zůstávají nevyřešené, cílový parser se na hostiteli nespouští a test neinstaluje
neúplný archiv libutil. Tato etapa nekvalifikuje zbytek knihovny ani
spuštění nativního systému MINIX.

## Předpoklad nativního release: běhová knihovna Flex

Běžný seznam cílových knihoven zahrnuje běhovou knihovnu Flex.
Test SDK sestavuje kompletní produkční `libl.a` pro oba cíle x86
a instaluje alias `libfl.a` původními pravidly nbmake. Ověřuje oba
objekty ELF v archivu a záznamy METALOG. Skutečný hostitelský Flex
vygeneruje běžný lexer slov a čísel, který se překládá s instalovanými
cílovými hlavičkami a relokovatelně linkuje s instalovanou knihovnou.
Nezávislé hostitelské sestavení spouští stejný zdroj prostřednictvím
skutečné hlavní smyčky knihovny a funkce pro konec vstupu. Je potřeba
hostitelský Flex; yacc je sestaven ze zdrojového stromu. Jde o kvalifikaci knihovny,
nikoli spuštění nativního systému MINIX AMD64.

## Předpoklad nativního release: veřejné jednotky stránek AMD64

Produkční manifest hlaviček AMD64 instaluje `machine/vmparam.h`
s veřejnými jednotkami stránek odvozenými z existujících strojových
parametrů (4096 bajtů). Nativní test SDK ověřuje instalovanou hlavičku
a METALOG, běžné zaokrouhlení v objektech ELF32 a ELF64 i širokou
aritmetiku AMD64 pomocí hostitelského ABI. Jádro ani standalone nejsou
touto hlavičkou kvalifikovány. Nejde o rozložení adres VM, stránkovací
tabulky ani implementaci kontextu vláken a brána native release zůstává.

## Předpoklad nativního release: hostitelský M4 a libelf

Test SDK sestaví původní NetBSD M4 přes `tools/m4` a provede běžnou
expanzi makra. Tímto skutečným generátorem vytvoří tři produkční cíle C
knihovny libelf pro oba datové modely, nainstaluje veřejné hlavičky
`libelf.h` a `gelf.h`, přeloží skutečný lexikální objekt
`elf_hash.o` s přísnými cílovými hlavičkami a relokovatelně spojí
typovaného klienta. Malý klient AMD64 pro hash názvu symbolu běží přes
hostitelské ABI C; cílový parser ani celá knihovna se nespouštějí.

Úplný produkční archiv libelf byl zkoušen, ale jeho sestavení stále
blokují diagnostiky kompilátoru v převzaté knihovně. Varování nebyla
potlačena a neúplný archiv nebyl instalován. Jde o předpoklad sestavení,
nikoli úplné nativní vydání systému.

Kontroly host SDK vyžadují úspěšný návrat nástroje před hodnocením výstupu.
Prázdný seznam nedefinovaných symbolů je platný pouze při úspěchu čtečky;
selhání či částečný výstup nemohou objekt kvalifikovat. Samostatný regresní
test ověřuje prázdný i neprázdný výstup a selhání. Jde o kontrolu testů,
nikoli o kvalifikaci kompletního nativního AMD64 systému.

Statická aritmetická kontrola compiler-rt vybírá 15 poskytovatelů pro každý
datový model ze skutečného manifestu libc (včetně vybraného assembleru i386).
Kontroluje třídu a architekturu ELF, překlad klienta, importy dělení i explicitní
volání posunů, násobení, porovnání, počítání bitů a podílu se zbytkem.
Výsledné spojení nesmí obsahovat nedefinované symboly. Na kompatibilním
x86-64 hostu navíc ověřuje výsledky výpočtů; nejde o spuštění MINIXu.

Další kvalifikace zahrnuje 28 ELF32 a 32 ELF64 aritmetických objektů bez
obsluhy přetečení z reálného manifestu. Ověřuje přesný obsah archivu, spojuje
celý archiv, kontroluje všechny očekávané symboly a žádné nedefinované symboly.
Hostitelský AMD64 test ověřuje výsledky běžných 32-, 64- a 128bitových výpočtů.
Produkční archiv libc, cílový Clang a nativní hostovaný MINIX zůstávají
samostatnými kvalifikačními kroky.

Hostitelská kvalifikace cross-kompilátoru nově sestavuje vybraný aritmetický
archiv také skutečným nativním NBMake a produkčním bsd.lib.mk, se zdroji
a individuálními přepínači z původního manifestu compiler-rt. Oba oddělené
archivy ELF32 i ELF64 musí obsahovat přesně kvalifikované členy se správnou
architekturou. Následné spojení celého archivu a hostitelské aritmetické
testy používají tento archiv z NBMake. Nejde o kompletní libc, kvalifikaci
cílového Clangu ani spustitelný nativní AMD64 MINIX.

Produkční manifest stdlib nyní uvádí imaxdiv.c právě jednou a nevylučuje
jej chybně v x86-64 (ldiv.S poskytuje ldiv, nikoli imaxdiv). Nativní NBMake
před opravou skutečně vybral imaxdiv.c dvakrát, duplicita narušila pravidlo
pro vyloučení zdroje. Opravený manifest sestaví třináct ELF32 a dvanáct ELF64
objektů pomocí produkčního bsd.lib.mk, včetně assemblerových abs/div/labs/ldiv
a i386 llabs. Doplňuje přenositelné BSD operace `qabs`, `qdiv`, `insque`
a `remque`. Kontroluje všech patnáct veřejných symbolů a uzavřený link s
kvalifikovaným archivem compiler-rt. Hostitelský AMD64 provádí běžné výpočty,
příklady qsort/qsort_r/bsearch a vložení či odebrání prvku z fronty. Nejde o
kompletní libc, cílový Clang ani nativní boot.

Samostatné workflow **MINIX production x86 host archives** používá
hostitelský kompilátor a nativní NBMake bez přepínačů cílového Clangu
a Binutils. Vyžaduje právě osm výstupních markerů: oba produkční archivy
compiler-rt, oba komponentové linky stdlib, oba linky komponenty string
a dva testy spuštění ELF64 přes hostitelské ABI. Uchovává skutečný log, checkout a tree. Výsledky jiné
cílové Clang větve se tak nezamění za produkční kvalifikaci NBMake.
Úspěch hostitelského workflow stále není nativní boot AMD64.

Nová produkční komponenta string používá skutečné cesty společných zdrojů,
manifest libc string, architekturní fragmenty a pravidlo výběru C/assembleru
v NBMake/bsd.lib.mk. Každý datový model sestaví 23 objektů (12 skutečně assemblerových
vybraných architekturou a 11 přenositelných C). Ověřuje přesný seznam zdrojů,
členů i skutečné vstupy překladače, všech 23 veřejných symbolů, třídu a architekturu ELF a uzavřený
link celého archivu. Hostitelský AMD64 provádí deset skupin běžných operací
s texty, hledáním a kopírováním. Dohromady tři rodiny komponent kvalifikují
131 objektů, nikoli kompletní libc nebo nativní MINIX. Host CI #3 odhalilo,
že NBMake vybral architekturní `memcmp.S` pro deklarovanou `memcmp.c` a
Ubuntu GCC do prostého klienta vložil odkaz na fortifikovanou `__strcat_chk`.
Kontrola nově vyžaduje skutečný vstup každého překladu; pouze běžný testovací
klient vypíná hostitelské makro fortifikace, přepínače archivu se nemění.
Fortifikované obálky libc vyžadují samostatnou kvalifikaci.

Další build rozšiřuje stejný produkční archiv string, nikoli nové umělé
knihovny: 58 skutečných objektů pro každou architekturu (13 assemblerových
a 45 přenositelných C), včetně 24 funkcí širokých znaků bez alokace a jedenácti
dalších běžných funkcí textových řetězců. Kontroluje skutečný vstup každého
překladu, všech 58 veřejných symbolů, přesné členy archivu, nativní 32bitový
`wchar_t` v obou datových modelech a uzavřený link celého archivu. Hostitelský
AMD64 klient provádí 29 skupin běžných testů včetně Unicode, tokenizace,
porovnání, kopírování, hledání, záměny bajtů a zobrazení režimu souboru.
Tři rodiny produkčních komponent tak obsahují 201 objektů (99 ELF32 a 102
ELF64). Alokační duplikace širokých řetězců a porovnání nezávislé na velikosti
písmen dle locale zůstávají mimo tuto komponentu. Souhrnný gate s osmi
markery zůstává, oba string archivy nově vyžadují 58 členů. Nejde o úplnou
libc ani nativní boot.

Další produkční archiv je stdio ve zděděném zdrojovém profilu `AUDIT`
(102 objektů pro každou architekturu; pět výslovně vyloučených historických
položek zůstává mimo kvalifikaci, běžný release výběr se nemění).
Skutečný NBMake/bsd.lib.mk přeloží každý vybraný zdroj s přísnou diagnostikou,
kontroluje skutečné vstupy, členy archivu, třídu a architekturu ELF a 26
běžných API/interních poskytovatelů streamů. Typovaný klient využívá cílové
hlavičky a spojuje celý archiv částečným linkem; skutečné velikosti `FILE`
jsou 88 B (i386), 152 B (amd64), tři streamy přesně s touto velikostí.
Klient se nespouští nad hostitelským stdio. Tři zděděné problémy překladu
byly opraveny bez vypínání varování: široký vstup používá typ API `wint_t`,
EOF callbacky výslovně označují nepoužívané parametry. Netvrdíme běhový test
scanneru. Skutečný dříve kvalifikovaný archiv string se uchová a spojí
se stdio; vyřeší přesně osm běžných importů textových funkcí, bez nových.
Zbývá 68 externích cílových importů v místním základním režimu nebo 69
při zapnutém hostitelském makru fortifikace. Jsou explicitně evidovány,
nenahrazujeme je hostitelskými stuby. Souhrnný gate s dvanácti markery
nyní pokrývá 405 reálných produkčních objektů čtyř rodin (201 ELF32 a 204
ELF64). Jde o předpoklad sestavení knihoven, nikoliv uzavřenou kompletní libc,
běhově kvalifikované nativní stdio ani bootovatelný AMD64 release.

Další blok číselných konverzí sestavuje 62 objektů pro každý datový model
skutečným NBMake/bsd.lib.mk s produkčními manifesty gdtoa, locale, stdlib
a gen. Obsahuje všech 19 objektů gdtoa vybraných pro MINIX, 24 běžných
narrow/wide číselných konverzí a 19 poskytovatelů klasifikace/konstant
plovoucí čárky. Kontrolují se produkční `Honor_FLT_ROUNDS`, nativní hlavičky
aritmetiky, skutečné vstupy překladače, přesný obsah, třída a architektura
ELF, symboly a typovaný cílový klient. Šablona neznaménkových širokých
konverzí nyní porovnává celočíselný výsledek s celočíselnou značkou stejně
jako znaménková varianta, čímž odstraní varování překladače; nemění algoritmus
ani výběr release, nejedná se o běhový test konverzí. Reálné archivy stdio,
string, numeric a compiler-rt se propojí částečným linkem bez hostitelských
stubů. Nové numeric řeší přesně 16 původních importů stdio/string;
čtyři nové 32bitové aritmetické importy řeší dříve sestavený compiler-rt.
Z nových tranzitivních importů zbývají pouze `fegetround` a `wcstombs_l`.
Místní link má 54 externích importů na architekturu (55 při předvoleném
hostitelském makru fortifikace), o 14 méně než předtím. Host workflow
se šestnácti markery obsahuje 529 reálných objektů (263 ELF32 a 266 ELF64).
Jde o skutečný předpoklad linku libc, ne kompletní nativní libc, běhový
locale ani celý AMD64 release.

Další produkční komponenta locale sestavuje pomocí NBMake/bsd.lib.mk
68 objektů pro každý datový model: 27 nečíselných položek manifestu locale
(devět číselných již tvoří součást archivu numeric), všech 23 položek
Citrus, sedm běžných poskytovatelů klasifikace znaků a chybových tabulek
a jedenáct poskytovatelů práce s textem, řazení, duplikace a chybových zpráv.
Zděděná statická konfigurace kódování MINIX zůstává beze změny; dynamické
načítání modulů ani parsování locale dat se nespouští a nově nezapíná.
Build kontroluje skutečné vstupy, všechny členy archivu a jejich ELF třídu
a architekturu, produkční `WITH_RUNE`, veřejné konverzní a klasifikační
symboly a typovaného cílového klienta. Přísný překlad odhalil zděděné
porovnání znaménkových/neznaménkových typů rune a nepoužité parametry
callbacků; přenositelné porovnání a explicitní označení parametrů opravují
varování bez jejich vypínání a bez změny chování modulů. Link skutečného
archivu locale s archivy numeric, stdio, string a compiler-rt vyřeší přesně
26 dřívějších importů a uzavře interní Citrus závislosti. Osm nových
tranzitivních importů zůstává; výsledek má 36 externích importů na model
místně nebo 37 při zapnuté fortifikaci hostitelského překladače (o 18 méně
než předtím). Bez hostitelských stubů a bez běhu cílového locale subsystému.
Host workflow s dvaceti markery zahrnuje 665 reálných objektů šesti rodin
(331 ELF32 a 334 ELF64). Nativní běh locale, kompletní libc a bootovatelný
nativní AMD64 MINIX stále vyžadují samostatnou kvalifikaci.

Následující integrační etapa zachovává šest dřívějších produkčních
archivů (včetně dříve samostatného stdlib), sestavuje pomocí
NBMake/bsd.lib.mk všech šest položek skutečného manifestu libc time a
vybírá a překládá architekturní fenv z produkčního manifestu libm.
Dále sestavuje 18 běžných utilit z manifestů gen a stdlib: zpracování
voleb, převody, řazení, části názvů cest, formátování množství, jméno
programu a diagnostické wrappery a existující API reallocarr/reallocarray
(nikoli implementaci alokátoru). Prázdná funkce setprogname explicitně
označuje nepoužitý parametr bez změny chování. Kontroluje se přesný
manifest, skutečné vstupy, ELF třída a architektura všech členů a
importy typovaných klientů i poskytované symboly. Oba modely řeší tři
dřívější importy (`_strftime_l`, `fegetround`, `_reallocarr`) a odhalují
tři nové (`__time50`, `access`, `__progname`). Počet zbývajících
závislostí je bez fortifikace stejný: 36. Při fortifikaci hostitelského
překladače přibývají dva běžné kontrolované importy `__memmove_chk` a
`__strcpy_chk`: celkem 39 namísto 37. Samostatný běhový test hostitelského ELF64
provádí pouze
skutečný difftime a fenv: kladný/záporný/nulový časový rozdíl, datum za
hranicí 32bitového času a dva režimy zaokrouhlování s obnovením původního.
Kombinovaný cílový archiv, locale/časová zóna a OS backendy se nespouštějí.
Workflow s 25 povinnými markery nyní zahrnuje 715 skutečných objektů
(356 ELF32 a 359 ELF64); nejde o kompletní nativní libc ani bootovatelný
AMD64 release.

Následující integrace SDK zachovává stejných 715 sestavených objektů,
nejde o navýšení počtu novou kompilací stejných zdrojů. Sedm ověřených
libc komponent spojuje do kvalifikačního archivu `libc-components-sdk.a`
(327 členů ELF32 / 326 ELF64), s odděleným skutečným compiler-rt
(28 / 32 členů) a jediným architekturním objektem zaokrouhlování libm.
Odmítá duplicity a neočekávané členy, ověřuje ELF třídu a architekturu
každého libc členu a porovnává každý člen byte po bytu s původním
archivem. Dvě sestavení archivu ze stejných objektů ve stejném
deterministickém pořadí musí být identická. Adresář knihoven fyzicky
přemístí, ověří přemístěné archivy a srovná skutečné symboly, typy,
velikosti a nevyřešené importy úplných částečných linků s původními
archivy. Typovaný klient pak používá standardní výběr členů statických
archivů linkerem z přemístěného adresáře. Musí najít správné knihovny,
být bez systémových importů a nepřitáhnout nepoužívané komponenty.
Vynechání libc nebo matematického archivu musí naopak odhalit očekávané
nevyřešené funkce. Hostitelský běhový test ELF64 ověřuje běžnou aritmetiku,
řazení, vyhledávání, textové funkce, rozdíl času a návrat režimu
zaokrouhlování; ELF32 je linkován, nikoli spuštěn. Stávající host workflow
vyžaduje všech 32 markerů. Jde o přemístitelné **komponentní** knihovní
SDK, nikoli o kompletní libc, systémový sysroot, cílový runtime nebo
nativní MINIX release.

Ochranná kontrola cíle v produkčním `build.sh` se nemění: v této etapě chybí
pět z osmi uvedených zdrojových předpokladů (nativní kernelový build a vstup
linkeru, architekturní hlavičky VM a IPC a nativní makefile fragment systémových
volání libc). Zděděné hlavičky NetBSD AMD64 a architekturní makefile soubory
MINIX libc/libsys jsou přítomny. Samotné doplnění souborů neprokazuje funkční
nativní systém; kontrola musí zůstat uzavřena až do úplné kvalifikace portu.

### Produkční archivní recepty s nativním cílovým překladačem

Plný workflow sestavení hostitelského Clangu navíc volí skutečný cílový
MINIX Clang, GNU MINIX linker, archiver a ranlib pro produkční NBMake
recepty komponent compiler-rt, stdlib a úzkých i širokých řetězců.
Identita cíle a šířka ukazatele se ověřují z maker překladače, nikoli
jejich podvržením do testu. Kandidát pokrývá dosavadních 28/32
aritmetických, 13/12 stdlib a 58/58 řetězcových členů archivů
(201 objektů v obou datových modelech). Kontroluje skutečné manifesty,
ELF třídy a stroje i uzavřený relokovatelný link bez nahrazení
nezávislých hostitelských kontrol. Vyžadují se čtyři samostatné markery;
cílové objekty se nespouštějí. Nativní větev musí nejprve projít CI.
Nejde o zpřístupnění plného sestavení AMD64.

Další etapa nativní kvalifikace sestavuje produkční komponenty stdio
AUDIT (102 členů na model), numeric/gdtoa (62) a locale/Citrus (68)
stejným skutečným překladačem a odpovídajícími MINIX binutils.
Společně s dříve kvalifikovanými komponentami runtime, stdlib a řetězců
jde o 665 objektů (331 ELF32 a 334 ELF64). Každý archiv se sestavuje
v novém adresáři; nativní závislosti musí obsahovat shodnou identitu
toolchainu. Nadále vyžadujeme přesné zdrojové a archivní manifesty,
ELF datový model, typované klienty a přesné změny závislostí.
Nativní workflow vyžaduje šestnáct samostatných markerů kontroly
komponent a linkování závislostí. Nezávislá hostitelská kvalifikace
GCC zůstává zachována. Skutečné [CI nativního Clangu #24](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51861693798)
prošlo všech šestnáct markerů na přesném stromu kandidáta.
Nativním Clangem bylo sestaveno 665 objektů; po etapě locale zůstalo
36 externích závislostí na model. Nejde o test spuštění, kompletní
cílovou libc ani otevření brány plného sestavení.

Další etapa používá stejné nativní nástroje a ověřený původ vstupů
pro šest produkčních časových objektů, provider zaokrouhlování dle
skutečného manifestu libm a 18 běžných pomocných objektů na model.
Příznak libm určený pouze GCC se nepředává Clangu.
Tři fyzicky přemístěné kvalifikační SDK archivy nyní vznikají cílovým
archiverem a linkerem; pro oba ELF modely se vyžaduje shoda bajtů
členů a inventáře symbolů, uzavřený typovaný klient bez externích
cílových závislostí i dvě nezávislé kontroly chybějících knihoven.
Nativní workflow vyžaduje 30 markerů pro 715 skutečných objektů
(356 ELF32 a 359 ELF64). Nativní časový ani SDK klient se nespouští,
oddělené hostitelské testy zůstávají. Skutečné [CI nativního Clangu #25](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51867917089)
prošlo všech 30 markerů na přesném stromu kandidáta, včetně obou
přemístěných SDK klientů a kontrol chybějících knihoven.
V úplném komponentním archivu zůstává 36 externích závislostí na model.

Další etapa sestavuje celé produkční statické `libm.a` přes jeho vlastní
Makefile a bsd.lib.mk stejným cílovým Clangem a MINIX binutils.
Pro každý model požaduje kompletní manifest 317 členů, skutečné
překlady, ELF třídu a stroj a bajtovou shodu archivních členů.
Běžný typovaný matematický klient se linkuje s touto libm a dříve
ověřenými archivy numeric a compiler-rt; kontroluje očekávané
symboly a nulové zbývající importy. Vynechání libm musí zachovat
osm matematických importů. Oba matematické archivy se částečně
překrývají s dosavadním SDK (například fenv); 634 členů tedy
neznamená 634 nových jedinečných zdrojů. Lokální kontrola manifestů
prošla, skutečné nativní sestavení čeká na CI. Cílové objekty se
nespouštějí a brána plného sestavení OS zůstává uzavřena.

[CI nativního Clangu #26](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51875053589)
prošlo všech 34 markerů včetně obou kompletních archivů libm,
uzavřených matematických klientů a kontrol chybějících knihoven.

Další nativní etapa doplňuje skutečné produkční statické kompresní
knihovny libz (15 členů) a libbz2 (7 členů) pro oba modely x86.
Vyžaduje úplné jedinečné manifesty, příkazy cílového kompilátoru,
ELF třídu a stroj a bajtovou shodu archivních členů. Běžní kompresní
klienti se linkují ze skutečných cílových archivů a ověřeného archivu
string. Zbývající importy libc jsou výslovně kontrolovány; vynechání
kompresní knihovny musí příslušné klientské importy ponechat nevyřešené.
Lokální kontrola manifestů prošla; nativní překlad, linkování a běh
na cíli zatím nejsou ověřeny. Nejde o kompletní sestavení OS.

[CI nativního Clangu #27](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51881006364)
selhalo při překladu gzip části zlib: zdrojový pohled hlaviček
neobsahoval veřejný alias fcntl.h definovaný v sys/sys/Makefile.
Kompresní etapa nyní ověřuje skutečný manifest aliasů NBMake
a přesnou cílovou hlavičku před překladem. Lokální produkční archivy
NBMake s hostitelským GCC (15 členů zlib a 7 bzip2 na model x86)
i přesné zbývající importy klientů s opravenými hlavičkami prošly.
Nativní Clang vyžaduje nové CI; cílový kód ani stav ověření běhu
na cíli se nezměnily.

[CI nativního Clangu #28](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51887879726)
prošlo všech 42 markerů, včetně obou kompletních archivů libm,
čtyř produkčních kompresních archivů a jejich linkovaných klientů.

Další etapa používá existující produkční NBMake recepty Expat (tři
členy) a libintl (sedm členů) pro oba modely x86. Kontroluje jedinečné
manifesty, původ nativního kompilátoru, ELF třídu/stroj a bajtovou shodu
každého archivního členu a skutečné typované klienty běžných XML
callbacků a textových domén. Linkování používá ověřené archivy string
a compiler-rt; aritmetická závislost 32bitového Expat se uzavře,
zbývající importy libc jsou výslovně kontrolovány, včetně vynechání
knihoven. Osm hostitelských kontrol GCC se skutečnými produkčními
recepty prošlo. Nativní Clang a běh na cíli jsou oddělené etapy;
nejde o kompletní nativní runtime ani vydání.

[Nativní Clang CI #29](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51894535697)
prošel všech 50 kontrol, včetně čtyř produkčních archivů Expat/libintl,
skutečných typovaných klientů a kontrol při vynechání knihoven.

Další etapa používá skutečné produkční Makefile s bsd.prog.mk pro
echo, basename, dirname a yes u obou modelů x86. Sestavuje osm ELF
relokovatelných objektů, ověřuje přesné zdroje, přímé importy,
skutečně nalezené komponenty a zbývající povinné i slabé importy,
včetně negativního linku bez komponent. V basename je opraveno
porovnání ukazatele s NULL a délky řetězců mají typ size_t místo int.
Osm objektových/linkovacích kontrol hostitelského GCC a sedm
funkčních případů basename s hostitelskou libc prošlo. Nejde o
hotové cílové binárky, nativní spuštění ani úplný release.

[Nativní Clang CI #30](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51899866764)
prošel předchozí etapy knihoven, ale odmítl main programu echo kvůli
-Wmissing-prototypes. Nová kontrola programů chybně použila freestanding
C místo hosted C produkčního userlandu. Opravený předpis zachovává
přísné diagnostiky a -fno-builtin, ověřuje __STDC_HOSTED__ a skutečně
vyhodnocené příznaky NBMake. Osm objektových/linkovacích kontrol GCC
a sedm hostitelských případů basename nadále prochází. Nativní Clang
ještě čeká na ověření.

### Úplný produkční graf libc

Kontrola grafu release nově zjišťuje `OBJS` přímo ze skutečného
produkčního Makefile `lib/libc` s odděleným nastavením `USETOOLS=yes`.
Nejde o další dílčí archiv. Původní dotaz i386 vrátil 1 018 položek;
`daemon.o` a `nsap_addr.o` byly uvedeny dvakrát. Společné fragmenty
MINIX `gen` a `net` nyní uvádějí každý zdroj jednou. Množina 1 016
odlišných objektových cílů zůstala přesně stejná, nejde o změnu funkcí.
Výběr mimo MINIX zůstává stejný. Produkční volby `RUMPRUN=no` a
`RUMPRUN=yes` zachovávají jeden `daemon.o` a jeden `nsap_addr.o`;
`_errno.o` je vybrán pouze při první volbě.

Dotaz AMD64 dojde do `minix/lib/libc/sys/Makefile.inc`, ale nelze jej
dokončit bez nativního fragmentu `arch/x86_64/sys/Makefile.inc`.
Kontrola grafu výslovně hlásí úplný manifest AMD64 libc jako
**neověřený**; po přidání nativního fragmentu ověří i jeho skutečný
manifest. Nepoužívá dílčí seznam ani náhradní systémová volání.
Nejde o sestavení libc.a či boot; podmínka plného release se nemění.

Pokus o celý i386 release [CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051)
potvrdil skutečné produkční nativní sestavení a instalaci `libsys.a`,
`libmthread.a`, `libc.a`, `libc_pic.a` a `libc.so.12.224`. Nová kontrola
archivního receptu i úplného seznamu objektů prošla. Release se zastavil
až u existujícího volání `makecontext` v DDEKit: Clang odmítl typovaný
callback proti úplné veřejné deklaraci. Změna zdrojového kódu obsahuje
pouze explicitní přetypování callbacku v tomto volání; funkce, počet a
hodnota argumentů zůstaly stejné. Porovnání překladu původního a opraveného
volání i386 prokázalo shodné `.text` i relokace. Skutečný volací výraz
ověřujeme kompilací obou modelů x86, bez spuštění cílového kontextu nebo
tvrzení o funkčnosti AMD64 kontextu. Celé ověření i386 opakujeme jako
[CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161).

### Přenositelné části libsys ze skutečného produkčního Makefile

Stabilní i386 [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161)
prošlo všemi 19 úlohami a jeho základ byl začleněn do vývojové větve AMD64.

Produkční Makefile `libsys` se standardními volbami release v
prohlédnutém stromu vybírá 132 odlišných objektových cílů i386 a 96
AMD64. Jde o manifest, nikoli sestavení archivu. Skutečný překlad
NBMake hostitelským modelem odhalil zbytečnou závislost běžného
parseru prostředí a celočíselné odmocniny na nedokončené hlavičce
AMD64 `machine/ipcconst.h`. `minix/utility_helpers.h` nyní poskytuje
stejné veřejné deklarace bez závislosti na IPC; `sysutil.h` je nadále
zahrnuje. Poskytovatel prostředí, funkce panic, aritmetika parseru
ani implementace IPC se nemění. Alias `u32_t` odpovídá `uint32_t`.

Oba modely ELF nyní překládají `env_parse.o`, `sqrt_approx.o`,
`optset.o` a `clock_core.o` skutečným produkčním Makefile s
instalovanými hlavičkami. Běžný typovaný klient se relokovatelně
sloučí se čtyřmi objekty; nutné importy `env_get_param`,
`env_panic` a `read_tsc_64` zůstávají. Původní i nové objekty i386
mají v lokálním porovnání shodný strojový kód i relokace.
Hostitelský model čisté celočíselné odmocniny prošel hranice všech
čtverců do 65535 včetně nuly a UINT32_MAX. Nativní Clang vyžaduje
samostatné ověření; nejde o úplný libsys, spuštění cíle ani boot.
### Nativní terminálové knihovny a sestavení shellu

[Nativní CI #38](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51955818812)
sestavilo úplné produkční archivy terminfo (9 objektů), curses (92),
lex (2) a edit (25) pro oba modely ELF skutečným MINIX Clangem
a Binutils. Následující
[CI #40](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51961703966)
přeložilo také všech 31 produkčních objektů shellu na každé architektuře
a úplné archivy form (14) a menu (7). Ověřilo devět generovaných
zdrojových souborů/hlaviček shellu, závislosti terminálových knihoven
a generování hlavičky verze curses v odděleném objektovém adresáři.
Sloučení objektů shellu je relokovatelné, nejde o spustitelný shell.

Poslední plně kvalifikovaný master i386 je
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
(19/19), commit `d09b02788905222dfb03b734664ea35222aa2b03`.
Byl začleněn do vývojového kandidáta AMD64 jako
`a6ed1d269211c349737e84b3731e6514c340fe42`; master MINIXu zůstává
kvalifikovaným i386 release. Běh #40 ověřoval předchozí strom AMD64.

### Úplný produkční archiv libtimers

Běžná knihovna časovačů MINIXu je společnou závislostí sestavení
vybranou skutečným `minix/lib/Makefile` pro obě architektury.
Regrese využívá její produkční cíl NBMake, překládá všechny tři
objekty proti instalovaným cílovým hlavičkám, kontroluje přesný
obsah archivu, shodu bajtů a třídu/stroj ELF a připojuje typovaného
klienta. Bez knihovny musí zůstat přesně tři nedefinované importy;
s knihovnou jsou vyřešeny. Jde pouze o ověření překladu/linkování,
nikoli běhový test časovačů. [Nativní CI #41](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51965661698)
prošlo pro oba ELF modely se skutečným MINIX Clangem a Binutils.

V etapě #41 úplné sestavení `libminc` blokoval chybějící nativní fragment
AMD64 a potřebné nativní assemblerové vstupy. Nepřidáváme náhradní
implementace; plný AMD64 release ani boot zatím nejsou kvalifikovány.

[Izolované boot CI #149](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51969623173)
prošlo v obou úlohách na synchronizovaném kandidátovi
`bd62d2f3b16a714d9b8b35fcb8a88db2d8efb292` (stejný zdrojový strom jako #41).
Všech pět samostatných případů QEMU EFI vypsalo jedenáct markerů v pořadí.
Jde o opětovné ověření experimentálního bootstrapu, nikoli produkčního
jádra, runtime IPC, VM či systémových služeb.
[Izolované CI #150](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51971270434)
rovněž prošlo v obou úlohách po opravách target-check a sestavení služeb.

### Společná část cest a vzorů

Produkční manifesty libc gen a regex vybírají 17 existujících objektů C:
pět objektů regulárních výrazů, fnmatch, glob a deset objektů práce
s adresáři/getcwd (včetně initdir, interní závislosti opendir). Test
používá zděděný příznak POSIX_MISTAKE a produkční pravidlo pro varování
o nepoužitých parametrech; ostatní zapnutá varování jsou fatální. Ověřuje
každý člen archivu, ELF model a linkování klienta s instalovanými hlavičkami:
bez archivu přesně 16 veřejných importů, s archivem jsou všechny vyřešené.
Běžné importy OS a alokátoru zůstávají nevyřešené. Oba modely prošly
hostitelským GCC; kvalifikace nativním MINIX Clangem je připravena.
Test nemění algoritmy, kontrolu FTS ani implementaci jádra/VM/IPC a
nespouští cílové programy.

### Připravenost produkčního sestavení jádra a služeb

Skutečný vstup `sh build.sh -m amd64 -a x86_64 target-check` již funguje
i bez dostupného dočasného adresáře. Oznamuje chybějící produkční
architekturní fragmenty jádra a VM, linkerový skript, strojové hlavičky ELF,
paměti a IPC, fragment systémových volání libc a (pokud chybí) architekturu libminc.
Nekvalifikovaný cíl stále odmítne před alokací pracovního adresáře sestavení.

Produkční závislosti linkování jádra nyní zahrnují libtimers, libexec a jeho
linkerový skript; VFS má závislost na libmthread. Pořadí linkování a běhový
kód se nemění. Kontroly skutečných manifestů NBMake prošly pro jádro i386,
všech 11 služeb i386 a deset manifestů služeb AMD64. V této etapě fragmenty
AMD64 jádra a VM chyběly a nebyly nahrazeny provizorním kódem. Staged SDK nově instaluje
skutečnou hlavičku libexec.h produkčním Makefile, kontroluje její položku
release setu a šířku polí adres pro oba modely. Skutečný archiv libexec však
dosud vyžaduje nativní strojové hlavičky a IPC; ověření hlavičky neprokazuje
funkční zavaděč programů ani běh služeb.

### Společný produkční x86 fragment libminc

Původní výběr architektury i386 je nyní společný s AMD64 bez změny
implementací. Skutečný produkční Makefile `libminc` lze vyhodnotit pro
x86_64: 138 objektů v nativním grafu a 269 položek v grafu bitcode, vše
bez duplicit. Původní graf i386 je bajtově totožný (141 nativních objektů,
272 položek bitcode). Společný fragment vybírá 17 existujících cílových
a přenositelných C/assemblerových poskytovatelů. Skutečné archivy NBMake
obsahují přesně všech 17 objektů ELF32/ELF64 a shodují se s přeloženými
bajty; obě varianty prošly hostitelským GCC. Kvalifikace nativním MINIX
Clangem je připravena. Jde o jeden dříve chybějící produkční soubor:
počet chybějících cest v kontrole připravenosti klesl z devíti na osm.
Úplný libminc stále vyžaduje nativní systémová volání/kontext; nepřidáváme
náhražky ani změny běhového ABI.

### Nativní strojová hlavička formátu ELF

AMD64 má nyní skutečnou hlavičku MINIX machine/elf.h, která vybírá ELFCLASS64,
EM_X86_64, little-endian data a aktuální verzi ELF. Produkční cíl includes
ji instaluje spolu s archconst.h; jejich přesné MINIX položky eviduje dílčí
seznam minix-comp pro AMD64. Klient přeložený výhradně proti instalovaným
cílovým hlavičkám ověřuje tyto konstanty vůči existujícím definicím NetBSD
elf_machdep i nezměněnému i386 kontraktu ELF32. Inventář SDK má 692/637
souborů a 18 odkazů na každý model. Kontrola hlavičky nemění ani neaktivuje
implementaci zavaděče, stránkování či IPC. Jde o druhou z devíti dříve
hlášených chybějících cest.

### Nativní produkční výběr zdrojů VM

Původní architekturní Makefile VM pro i386 obsahuje pouze společné x86
pravidlo výběru adresáře zdrojů. Oba x86 cíle nyní používají stejné
produkční pravidlo, přičemž MACHINE_ARCH vybírá vlastní adresář.
Skutečný NBMake vyhodnotí nezměněný graf 26 zdrojů/26 objektů VM pro
oba cíle; výchozí MKPAE a linkovací volby se nemění, kontroluje se
přesný architekturní adresář hlaviček. Všech jedenáct manifestů
linkovacích závislostí služeb nyní lze vyhodnotit pro AMD64 i i386.
Jde o třetí chybějící produkční vstup. V kontrole připravenosti nadále
chybí šest cest, mimo jiné skutečná AMD64 hlavička stránkování VM a
architekturní vstupy jádra. Tato kontrola nelinkuje ani nespouští VM/jádro.

[Nativní CI #43](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51973959658)
prošlo se skutečným MINIX Clangem a Binutils, včetně obou 17objektových
archivů libminc, instalovaných hlaviček formátu ELF a obou grafů VM
26 objektů / 11 služeb. Jde o kvalifikaci překladu a manifestů,
nikoli zlinkované jádro AMD64 či běžící službu VM.

### Produkční vstupy sestavení diagnostiky jádra

Tři skutečné hlavičky generované při sestavení jádra nyní závisejí na
skutečných vstupech: sys/sys/errno.h, callnr.h i com.h a rekurzivním seznamu
zdrojů C v libc/sys a libsys (včetně přidání/odstranění položek adresářů).
Kontrolované generátory publikují neprázdný výstup atomicky v objektovém
adresáři; neúspěšný generátor ponechá předchozí úplnou hlavičku. Nad přesným
stromem všech 271 zdrojů jsou výstupy bajtově totožné (114 identifikátorů
errno, 374 typů zpráv, 39 polí). Produkční regrese NBMake prověřuje první
a opakovaný build, změněné vstupy, přidání/odstranění vnořených souborů,
chybějící vstup a neúspěšnou publikaci na oddělených kopiích, bez spuštění
jádra.

Existující deklarace panic a stacktrace jsou nyní v diagnostic_helpers.h
nezávislé na IPC; sysutil.h ji zahrnuje. Skutečné objekty assert a stacktrace
nemusejí kvůli překladu vyžadovat cílovou IPC obálku. Oba modely ELF32/ELF64
přeloží čtyři produkční diagnostické objekty libsys (assert, stacktrace,
kputs, kprintf) proti instalovaným hlavičkám; skutečné odkazy na panic,
printf, get_bp a další poskytovatele zůstávají. i386 .text a přesné
relokační záznamy assert/stacktrace byly před a po změně totožné. Běhový
kód nebyl změněn ani spuštěn. SDK má nyní 693/638 souborů a 18 odkazů
na každý model. Kvalifikace nativním MINIX Clangem čeká; šest chybějících
architekturních cest stále zbývá a boot není kvalifikován.

### Experiment aktivace nativních deskriptorů (samostatný EFI payload)

Volitelný test používá skutečné nativní konstruktory AMD64 GDT/TSS
a přerušovací brány a privilegovaný assembler pro aktivaci a zpětné čtení,
nikoli původní třípoložkovou GDT. Formáty deskriptorů jsou v instalované
architekturní hlavičce descriptor.h (AMD64 657 souborů a 18 odkazů;
i386 beze změny). Test zachovává jedinou RX stránku ELF64, žádný
zapisovatelný segment, relokace ani nevyřešené symboly a stejné privátní
mapování pouze pro supervisor. K dodržení limitu jedné stránky využívá
GCC fat LTO, bez SIMD registrů. Původní payload zůstává samostatný.

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-native-tss
sh releasetools/test_amd64_efi_smoke.sh --qemu-native-tss
```

První příkaz ověřuje překlad a hostitelské testy, nikoli boot. Druhý
potřebuje QEMU/OVMF a spustí jednorázový guest s jedním vCPU, bez sítě
a fyzických disků. Jedenáct markerů v přesném pořadí vyžaduje ukončení
firmwaru, validaci vlastní paměti, vlastností CPU, aktivní privátní
stránkování, zpětné čtení GDTR/IDTR/CS/SS/TR (obsazená TSS na selektoru
0x28, RSP0 a vypnutá I/O mapa) a skutečný návrat z lokálního přerušení
v ring 0. Parser odmítá chybějící, duplicitní a přeházené markery.
Původní matice s jedenácti markery zůstává v téže CI úloze. Výpočet
fyzické paměti dále ověřuje původní matice a hostitelské testy, nový
payload tento samostatný marker nevydává. Ani jeden payload neaktivuje
uživatelské stránky, nespouští ring 3, systémové služby MINIXu ani
nekvalifikuje produkční boot AMD64. Lokální překlad není důkazem běhu
guestu; ověření v CI zatím čeká.

Každý payload se také linkuje z totožných skutečných vstupů na adresu
0x1000 a 0x100001000 (o 4 GiB výše), ověřuje se rozdíl vstupních adres,
absence zbývajících relokací/nevyřešených symbolů a porovnávají se úplné
bajty RX sekce .text. Nespouštěná negativní kontrola s absolutní adresou
nemá zbývající relokace ani v jednom ELF, ale musí mít rozdílné bajty.
Tím lze zachytit absolutní adresu, která by unikla pouhé kontrole relokací.
Oba lokální build-only profily prošly touto kontrolou; nejde o běh nad 4 GiB.

Izolované CI #158 prošlo původní pětipřípadovou EFI maticí a kontrolou
architektury. Guest s nativní TSS dosáhl vlastního stránkování, ale
nevydal TSS ACTIVE. Aktivace a návrat z přerušení nejsou potvrzeny.
Diagnostický payload nyní samostatně zaznamená přípravu, návrat z
aktivace, přečtení TR a přečtení registrů deskriptorů; při selhání
vypíše konec stopy výjimek a resetů virtuálního CPU (QEMU, nikoli
spuštění privilegovaných instrukcí na hostiteli). Tyto čtyři další
povinné markery nenahrazují TSS ACTIVE ani skutečný návrat z přerušení.

Diagnostické CI #159 odhalilo skutečnou stránkovou výjimku při zápisu
supervisoru (0x0003) do druhé CPU stránky s IDT ihned po přepnutí CR3.
Původní payload připravoval GDT/IDT před přepnutím a ponechával obě
CPU stránky jen pro čtení. Nativní payload se pokoušel nulovat IDT až
potom. Skutečné GDT/TSS a IDT se nyní připravují před přepnutím.
V nativním profilu je pouze první CPU stránka (GDT/TSS) supervisor RW/NX,
protože LTR zapisuje obsazený bit v GDT; IDT, mapa firmwaru a stránkovací
tabulky zůstávají supervisor RO/NX, kód RX a pouze dosavadní zásobníky
RW/NX. Původní profil má stále stejné ochrany. Hostitelská kontrola
skutečného walkeru ověřuje každou stránku obou profilů a nativní payload
po přepnutí CR3 ověřuje obě CPU stránky. Kompaktních sedm markerů
nativního profilu nyní slučuje důkaz vlastní paměti a vlastností CPU,
uvádí TSS PREPARED před přepnutím a stále vyžaduje TSS ACTIVE (všechny
kontroly registrů/TSS) a TSS INTERRUPT RETURN. Při chybě zůstává
diagnostická stopa výjimek QEMU. Ochrana zápisu ani limit jediné stránky
se nezměnily; lokální sestavení není důkaz spuštění guestu.

CI #160 skončilo dříve: původní payload na Ubuntu překročil nezměněný
linkerový limit jedné stránky. Nyní je překlad původního profilu úplně
oddělen od nových pomocných funkcí oprávnění (hostitelský test walkeru
stále překládá oba profily). Při lokálním porovnání GCC jsou celé RX bajty
původního payloadu totožné s již ověřeným profilem #159 (3912 bajtů,
SHA-256 88998b2d9477b064ccc3991c6a3f3bf7740c7f4d5133b195f2fdbf780d26e3b9).
Nativní payload má lokálně 4024 bajtů; oba profily prošly po 21 kontrolách
sestavení. Skutečný guest stále vyžaduje kvalifikaci.

CI #161 znovu prošlo všemi pěti původními guest testy, ale nativní RX
payload na překladači runneru stále překročil jednu stránku. Nativní
payload nyní vydává společný marker validace paměti, CPU a přípravy
deskriptorů. Skutečný walker ověřuje oprávnění všech CPU stránek
**před** přepnutím CR3; payload ověřuje zpětné čtení CR3 a stránky kódu
a zásobníku, následně skutečná aktivace TSS/IDT ověřuje obsazený bit,
registry tabulek a návrat přerušení. Neopakuje tutéž kontrolu CPU listů
po přepnutí. Vyžadováno zůstává šest markerů včetně OWNED MEMORY CPU TSS
PREPARED, PRIVATE PAGE TABLES ACTIVE, TSS ACTIVE a TSS INTERRUPT RETURN.
Lokální nativní ELF má nyní 3928 bajtů a původní je bajtově totožný;
oba kompletní build-only profily prošly po 21 kontrolách. Běh čeká.

### Izolovaný nativní profil CPL3

Samostatný profil `--build-native-user` / `--qemu-native-user`
rezervuje dvě supervisor RX stránky pro vlastní testovací jádro a tři
další stránky za tabulkami stránek: neměnný uživatelský kód RX,
uživatelský zásobník RW/NX a oddělený supervisor zásobník přerušení
RW/NX. Původní jednostránkové legacy a native-TSS payloady zůstávají
stejné. Nový profil kontroluje vlastnictví rozsahů, rozpočet
čtyřúrovňového stránkování a všechny listy; pouze dvě uživatelské
stránky mají U/S a příslušné nadřazené položky. Hostitelská kontrola
ověřuje i negativní případ odebrání U/S v nadřazené tabulce a překročení
hranic 2 MiB, 1 GiB a 512 GiB.

Dvě brány softwarového přerušení s DPL3 obsluhují krátký neměnný
relokovatelný testovací kód. Přechod do CPL3 používá IRETQ, test
zapisuje a čte vlastní zásobník, na samostatném TSS RSP0 zásobníku
kontroluje uložené CPL3 selektory, RIP, RSP a příznaky. První přerušení
se vrací přes IRETQ do CPL3, druhé kontrolovaně obnoví původní volání
z CPL0. Pouze přesně seřazená závěrečná značka
`CPL3 TSS STACK AND IRETQ RETURN` znamená skutečný úspěch v hostu QEMU.
Lokální sestavení a hostitelské kontroly nejsou důkazem běhového
přechodu. Nejde o obecné syscall rozhraní ani úplný boot kernelu,
VM/IPC a uživatelských služeb MINIXu.

Přesný kandidát #480 (`c8fec765f410fee5c08290b298f946313f3a296e`)
prošel [izolovaným CI #163](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52035481274),
2/2 úloh. Skutečný záznam QEMU obsahuje pět legacy bootů, návrat
nativního přerušení TSS a úplnou uspořádanou posloupnost značek
CPL3/TSS/RSP0/IRETQ. Je tím kvalifikován izolovaný přechod, nikoli
produkční nativní kernel ani reálný systémový proces.

### Nativní předání fyzické paměti při startu

Plánovač paměti jádra AMD64 převádí ověřený inventář konvenční paměti
firmwaru a explicitně zadané obsazené intervaly na nativní záznamy
`kinfo_t`, které přijímá VM. Vyhrazuje nultou stránku a všechny stránky
zasahující do obsazených intervalů a modulů. Vylučuje paměť chráněnou
proti čtení či zápisu, pouze pro čtení a runtime paměť. Neplatný nebo
nadměrný vstup odmítne bez změny cíle. Paměť od 4 GiB výše účtuje
odděleně: jde o omezení stávající bitmapy alokátoru VM, nikoliv AMD64.
Moduly zatím musí být pod touto hranicí. Volající musí předat všechny
obsazené intervaly a ověřené vlastnictví paměti firmwaru; paměť boot
služeb se automaticky neuvolňuje. `mem_high_phys` obsahuje výlučný konec
nejvyššího přijatého nízkého paměťového intervalu.

Profil `--qemu-native-user` nyní vyžaduje sériový marker
`NATIVE BOOT MEMORY PLAN` ve správném pořadí. Vytváří jej skutečný
plánovač z inventáře firmwaru a obsazených oblastí diagnostiky.
Publikování do `kinfo_t` a kontrola příjemce VM se navíc ověřují
oproti instalovaným hlavičkám. Jde o předání metadat a izolovanou
bootovací diagnostiku, ne o aktivní fyzický alokátor nebo spuštění
nativních systémových služeb.

### Předběžná kontrola nativního ELF64

Skutečný loader libexec nyní před destruktivním callbackem ověřuje
rozsahy segmentů a zásobníku: kanonické adresy dolní poloviny pro
čtyřúrovňové stránkování, velikost souboru, vstup v části s instrukcemi
ze souboru, nejvýše 256 hlaviček, přetečení, zarovnání, kolize se
zásobníkem, překryvy mapovaných stránek a segmenty W+X. Sdílenou stránku
dvou segmentů zatím odmítá, protože stávající callbacky mapují a čistí
segmenty nezávisle. Pro spustitelné segmenty předává callbacku mmap
`PROT_EXEC`. Čistý BSS nevolá mmap ani kopírování s nulovou délkou
souboru; chyba nulování či alokace zbytku vrací chybu a případně
provede úklid. Samotné mapování a vynucení W^X v nativním adresním
prostoru se tím ještě neaktivuje; zbývá změna práv anonymních map a
nativní VMCTL/TLB. Větev ELF32 je stejná, kromě čísel řádků asercí.

### Nativní lokální přepnutí kořene CR3

Objekt jádra kontroluje rozsah fyzických stránek vlastněný alokátorem,
šířku fyzických adres podle CPUID, očekávaný předchozí kořen a stav
čtyřúrovňového stránkování (PAE, NXE, ochrana zápisu supervisoru;
přerušení vypnuta, bez PCID, LA57 a globálních překladů).
Úspěšný zápis CR3 přepne lokální kořen a vyprázdní lokální překlady.
Vlastnictví tabulek a zachování živých mapování jádra musí zajistit
synchronizovaný volající. Nejde o SMP TLB protokol ani vazbu procesu VMCTL.

Izolovaný native-user payload zkopíruje druhý PML4 kořen do rezervované
stránky ještě před aktivací privátních tabulek. Skutečným objektem jádra
přepne CR3 na druhý kořen a zpět, v obou případech čte skutečný CR3
a poté pokračuje testem CPL3/TSS. Oba kořeny v diagnostice záměrně sdílejí
neměnné nižší tabulky; nejde zatím o oddělené adresní prostory procesů.
Sériový test vyžaduje značku `NATIVE CR3 ROOT SWITCH RETURN`.
Host ověřuje pouze čistou validační funkci, nikoli privilegované instrukce.
Překlad nativního objektu a skutečný běh QEMU se kvalifikují odděleně.

Nativní VM adaptér navíc ověřuje čtyři povinné druhy mapování první služby
(supervisor RX/RW-NX a user RX/RW-NX), volitelné nezapisovatelné oblasti,
přesné fyzické stránky, omezené délky a nepřekrývající se virtuální i
fyzické rozsahy. Na rozdíl od běžného WMF_VERIFY zde dočasně
nezapisovatelná COW stránka nesplňuje požadavek na zápis.
Pouze kompletně ověřené mapovací cesty zapečetí neaktivní strom a předají
fyzický kořen; chyba nemění stav ani výstup. Volající musí dodat všechna
živá mapování a zajistit další aliasy. Vazba VMCTL na proces a životní
cyklus aktivních tabulek, alokátoru a TLB zatím chybí.

### Nativní příprava obrazu zaváděné služby

Produkční `libexec_native_prepare_image` využívá skutečnou kontrolu ELF64
a vytváří omezený a plně validovaný plán segmentů a zásobníku. Odmítá
nezarovnanou hlavičku a relokační posun porušující zarovnání segmentu.
Plán obsahuje přesný rozsah dat ze souboru, nikoli zaokrouhlený posun.
Optimalizovaný kód ELF32 bez asercí zůstává bajtově totožný.

Graf sestavení AMD64 VM vybírá `pt64_vm_boot_image.c`. Loader ověří
kapacitu i všechny cílové stránky v neaktivním kořeni, zachová stávající
mapování jádra, vynuluje každou vlastněnou stránku včetně BSS a okrajů,
načte pouze příslušná data souboru, ukončí dočasný supervisor RW/NX alias
a až poté nastaví výsledná uživatelská práva RX, RO/NX nebo RW/NX.
Počáteční vynulovaný zásobník je RW/NX. Volající dodává oddělené důvěryhodné
alokátory tabulek a dat, neměnný boot modul, pracovní paměť (nejvýše 16384
stránek) a odstranění zapisovatelného aliasu. Při chybě načtení nebo alokace
se odpojí dříve mapované stránky a uvolní vlastněné rámce; při porušení
invariantů alokátoru se musí celý neaktivní strom zahodit. Neúplný obraz
se nepublikuje.

Skutečný host test propojuje produkční parser, loader i čtyřúrovňové jádro
mapování, ověřuje vysoké adresy, přesný obsah a práva RX/RO/RW/NX, nulový
zásobník, zachování map jádra, chybu čtení, nedostatek stránek a tabulek,
rollback a odmítnutí zapečetěného stromu. Ověření obou variant IPC.
Nadále chybí zapojení nativního alokátoru, vazba VMCTL
a aktivace služby; nejde o úplný boot ani funkční nativní VM službu.

### Počáteční zásobník nativní služby

Nativní VM nyní prostřednictvím `pt64_vm_load_boot_service` připravuje
statický startovní rámec pomocí stejného kódu libc jako execve. Explicitní
vrchol zásobníku nového procesu nahrazuje odvození z adresního prostoru
volajícího. Rozměr rámce je ověřen vůči pracovní paměti i skutečnému rozsahu
zásobníku; zůstává 16bajtové zarovnání, nativní argc/argv/envp, ps_strings
a nulové rezervované pomocné vektory/jméno. Libc vrací kladné errno, VM jej
převádí na zápornou konvenci systémové služby. Historický i386 zásobník
a optimalizovaný kód zůstávají beze změny.

Loader kopíruje průnik rámce s každou stránkou před ukončením zapisovatelného
aliasu a následným mapováním uživatelské stránky RW/NX. PC, SP, adresa
ps_strings a metadata obrazu se zveřejní pouze po úspěšném načtení.
Původní varianta s nulovým zásobníkem zůstává pro izolované testy obrazu.
Host test ověřuje rámec přes dvě stránky nad hranicí 4 GiB, nezávisle
dekóduje namapovaná argv/envp a ps_strings, kontroluje nulové okraje,
explicitní vrchol, kapacitu a rollback při pozdním selhání alokace.
Skutečné spuštění služby a úplný boot AMD64 zatím vyžadují propojení
s nativním procesem, VM a jádrem.

### Syntaxe skriptů raného startu

Kvalifikační kořen obsahuje původní `etc/rc`, `rc.subr`, `rc.conf`,
`rc.minix`, `defaults/rc.conf` a `rc.d/minixrc`. V prvním skriptu zůstalo
prázdné tělo podmínky po zakomentování výpisu času; záměrně tichou větev
zachovává prázdná operace shellu. Sestavení ramdisku nyní před vytvořením
obrazu kontroluje šest přesně připravených skriptů příkazem `sh -n`.
Jde pouze o syntaktickou kontrolu, ne o spuštění startovacích příkazů,
úspěšné načtení `/etc/rc` ani ověření přihlášení. Minimální obraz 512 KiB
startovací skripty neobsahuje a zůstává beze změny.
