# Nativní 32bitový a 64bitový MINIX 3

[English](ARCHITECTURE.md) | **Čeština**

[Sestavení](BUILD.cs.md) · [Testování](TESTING.cs.md) · [README](../../README.cs.md)

## Výběr cíle

Dlouhodobým cílem jsou dvě nativní sestavení z jednoho zdrojového stromu:

| Výběr | Stroj / architektura | Jádro a služby | Stav |
|---|---|---|---|
| 32 | i386 / i386 | ELF32, 32bitové x86 | Stávající vývojový cíl; zachovat všechny testy CI |
| 64 | amd64 / x86_64 | ELF64, nativní 64bitové x86 | Dílčí port a izolovaná kvalifikace; plné sestavení se stále zastaví před spuštěním |

Asus Eee PC 1000H s Atomem N270 používá 32bitovou variantu. Stávající x64
EFI zavaděč je 64bitový program firmwaru, ale načítá ELF32 jádro MINIXu.
Nejde o nativní 64bitový MINIX.

Zachováváme existující POSIX shellový `build.sh` podle NetBSD. Parametry
`-m` a `-a` vyberou cílový stroj a procesorovou architekturu; skript
připraví bmake a cross-toolchain a poté sestavuje podle Makefilů.
Nevyužíváme žádný Python pro spouštění sestavení.

Z kořene zdrojů po přípravě závislostí dle [BUILD.cs.md](BUILD.cs.md):

```sh
sh build.sh -m i386 -a i386 target-check
sh build.sh -U -u -m i386 -a i386 -O ../obj.i386 \
  -D ../obj.i386/destdir.i386 -j 2 -V USE_JEMALLOC=no -V HAVE_GOLD=no tools
sh build.sh -U -u -m i386 -a i386 -O ../obj.i386 \
  -D ../obj.i386/destdir.i386 -j 2 -V USE_JEMALLOC=no -V HAVE_GOLD=no release
```

Architektura se vybírá explicitně (parametr `-a` se zpravidla odvodí
z `-m`). Nativní port AMD64 se vyvíjí odděleně od i386; původní větev
`arch/x86_64` je historická a aktuální vývoj návrhů navazuje na
`arch/x86_64-night-2026-12-24` s testy ve větvích `tests/minix-amd64-clang-*`.
Následující příkaz je kontrola připravenosti, nikoli sestavení:

```sh
sh build.sh -m amd64 -a x86_64 target-check
```

Dokud nebude nativní amd64 kvalifikován, `build.sh` vypíše nedokončené
části a zastaví požadavek na sestavení před bootstrapem bmake. Nikdy
potichu nesestaví i386 a nevytvoří falešný 64bitový artefakt. Až bude
port funkční, použijeme oddělené adresáře objektů, cíle, nástrojů a
release (např. `-O ../obj.amd64 -D ../obj.amd64/destdir.amd64
-T ../obj.amd64/tools -R ../obj.amd64/releasedir`). Stávající názvy
i386 obrazů ponecháme; `minix_x86_64` rezervujeme pro ověřené ELF64
sestavení. Izolované workflow architektury ověřuje kontrakt a známý EFI
payload; samostatné workflow hostitelského toolchainu Clang pro x86
sestavuje vybrané části nativního SDK a hostitelské cross nástroje.
Ani jedno nekvalifikuje nativní vydání AMD64. Viz
[ověřený experimentální stav](AMD64-BOOT-SMOKE.cs.md).

## Co je nutné portovat

V návrhu #411 výslovná kontrola připravenosti v `build.sh` stále hlásí
pět chybějících vstupů: nativní kernel `Makefile.inc` a `kernel.lds`,
VM `pagetable.h`, MINIX `ipcconst.h` a nativní syscall manifest libc
`sys/Makefile.inc`. Existence manifestů libsys/libc a adresáře strojových
hlaviček neprokazuje funkčnost celých implementací. Kvalifikační brána zůstává.

Kontrola zdrojů v `test/full-e2e` na commitu
[`cd7c692`](https://github.com/lukascernohorsky/minix3_upgrade/tree/cd7c6920fc27a23267151e4fa43a151d99d4845e)
tehdy ukázala, že části MINIXu pro jádro, VM, libc/libsys a strojové hlavičky
měly i386 a ARM, nikoli x86_64. Strom NetBSD obsahuje některé libc rutiny
pro x86_64 a build.sh zná dvojici amd64/x86_64, ale `sys/arch/amd64` chyběl
a pojmenování MINIX toolchainu bylo pevně elf32. Převzaté části jsou vhodný
základ, nikoli sestavitelný 64bitový port.

IPC zpráva má výslovně definováno 64 B, hlavičku 8 B a payload 56 B.
Statické kontroly nově ověřují také šířku a offset endpointu, typu zprávy
a payloadu, beze změny stávajícího i386 ABI. Hostitelský test překládá **skutečné definice datových struktur**
jako ELF32 i ELF64 objekty, bez běhu MINIXu či multilib knihoven:

| Struktura | i386 | x86_64 LP64 |
|---|---:|---:|
| mess_1 | 56 B | 56 B |
| mess_3 | 56 B | 64 B |
| mess_4 | 56 B | 56 B |
| mess_7 | 56 B | 56 B |
| mess_u64 | 56 B | 56 B |
| mess_9 | 56 B | 80 B |
| mess_10 | 56 B | 56 B |
| mess_vmmcp_reply | 56 B | 56 B |

Následující odstavce zaznamenávají historické etapy. Současný produkční
kompaktní experiment má 256/256 payloadů o velikosti 56 B pro i386 i AMD64; běh nativního IPC není ověřen.
Návrhy zbývajících pěti náhradních rozložení nejsou aktivovány.

První dílčí migrace využívá původní rezervované místo v pěti strukturách
pro nativní 64bitové ukazatele a typ long. Odlišné zarovnání je explicitní;
32bitové položky mají stejné offsety jako před změnou. Test kontroluje
velikosti, offsety a šířky vybraných položek v obou datových modelech a
překládá úplnou i386 IPC hlavičku. Zbývající typy (například mess_2,
mess_3 a mess_9) vyžadují další audit; rozhraní mezi 32bitovými a 64bitovými
procesy není podporováno.

Další dílčí migrace přenáší dvanáct nativních IPC struktur jádra a služeb:
účtování plánovače, SYS_FORK, SYS_TRACE, SYS_UMAP, požadavky blokových
ovladačů, PM exec, groups, itimer, mcontext, ptrace, rusage a signály.
Adresy, délky a hodnoty long zachovávají nativní šířku, endpointy, granty
a další pevně široké položky zachovávají původní šířku. Test kontroluje
offsety a šířky položek v obou datových modelech a stejné kontroly
překládá proti úplné produkční i386 hlavičce. Celkem test pokrývá
20 struktur (17 migrovaných, jednu již nezávislou na šířce slova a dvě
dosud nekompatibilní). Nejde ještě o kvalifikaci 64bitového IPC ani o
port samotných funkcí jádra.

Třetí etapa upravuje dalších šestnáct IPC struktur souborových systémů,
VFS, znakových a socketových ovladačů, gcov a VM cache. Velikosti
`size_t` a ukazatele jsou nativní, identifikátory grantů a endpointů
zůstávají 32bitové, čísla zařízení a inode 64bitová. Rozložení i386
zůstává totožné. Test nyní kontroluje 36 struktur (33 migrovaných,
jednu již šířkově nezávislou a dvě dosud nekompatibilní) a překládá
deset skutečných i386 zdrojových souborů používajících tato rozhraní.
Nativní LP64 kód služeb jednotlivě stále vyžaduje kontrolu; například
mess_vm_vfs_mmap s explicitně 32bitovými adresami zatím neměníme.

Nejde o zkoušku 64bitového jádra. V této revizi je 256 kontrolovaných typů
IPC payloadu; projít všechny jejich položky a uživatele protokolu, zejména
ukazatele a velikosti. Statické kontroly se nesmí odstranit ani adresy
zkracovat na 32 bitů pouze proto, aby překlad prošel.

## První strojové hlavičky amd64

Adresář `sys/arch/amd64/include` má nyní dílčí nativní hlavičky C/ABI
odvozené od existujících NetBSD hlaviček: ANSI typy, limity, celé typy,
pořadí bajtů a virtuální/fyzické adresy. Ověřujeme skutečné hlavičky
`sys/types.h` a `sys/stdint.h` jako ELF32 i ELF64 s přísnými varováními,
včetně odmítnutí použití amd64 hlaviček s 32bitovým překladačem. Testy
36 IPC rozložení nově používají skutečné cílové typy obou architektur,
ne ruční náhrady základních typedefů. Úplná hlavička IPC pro LP64,
strojové rozhraní jádra, kontext procesoru, zavádění a překlad celého
systému dosud chybí; ochrana v `build.sh` zůstává aktivní.

Doplněny jsou také nativní formáty `inttypes.h` pro GCC i překladače
s formátovacími makry, metadata ELF64 a sdílené x86 hlavičky pro
plovoucí desetinnou čárku. Hostitelská kontrola ověřuje formáty
printf/scanf s `-Wformat=2 -Werror`, reálné velikosti ELF struktur,
třídu a stroj přeložených objektů a všech 38 čísel relokací z existující
LLVM tabulky. Jde o popis formátu objektů, nikoli implementaci
zavaděče, linkeru nebo podporu 32bitových procesů pod 64bitovým jádrem.

Společné nativní adresní a vektorové ABI je nyní v
`<minix/addr_types.h>`, nezávisle na historických hlavičkách Multiboot
a přerušení. Veřejná hlavička `<minix/type.h>` jej nadále zahrnuje.
Překlad ověřuje skutečnou hlavičku pro oba cíle, šířky endpointů a
grantů, kopírovací, mapovací a I/O vektory, jejich velikosti a offsety.
Historické počty stránek (clicks) zůstávají 32bitové do auditu VM;
nejde o hotový nativní VM ani běh ovladačů amd64.

Nativní amd64 hlavičky pro plovoucí desetinnou čárku používají sdílené
x86 definice matematiky a IEEE a 32bajtové prostředí x87/SSE očekávané
existující x86-64 libm. Skutečná implementace fenv se překládá do
ELF64 s přísnými varováními a hostitelský test ověřuje režimy
zaokrouhlení, příznaky výjimek a obnovu prostředí. Kontroluje se i
rozložení ELF32; nejde zatím o sestavení cílové libm ani ověření
přepínání FPU kontextu jádrem.

První amd64 ELF assemblerová hlavička poskytuje nativní direktivy
pro symboly, zarovnání a aliasy uživatelského prostoru. Dvacet dva
existujících x86-64 libc assemblerových zdrojů pro aritmetiku, řetězce
a pořadí bajtů se překládá do skutečných ELF64 objektů; hostitelský
test ověřuje vybrané funkce a LP64 aritmetiku. i386 assembler se
nemění a jeho existující `abs.S` se rovněž překládá. Jádro, standalone
a profilování jsou výslovně odmítnuty do samostatného portování;
nejde o implementaci systémových volání nebo vstupu do jádra.

Úplné společné MINIX hlavičky `type.h` a `const.h` se nyní
překládají pro oba datové modely. Historické připojení Multiboot a
interrupt hlaviček se zachovává pro dosavadní architektury, ale
nativní amd64 společné deklarace je nepřejímají. Instalační cíl
MINIX hlavičky amd64 dodává konfiguraci x86 tick a dosavadní jednotku
click 4 KiB. Převod click na bajty se pro nativní cíl rozšiřuje před
posunem; testy ověřují běžnou adresu nad 4 GiB, nativní rozložení
machine/signal/kernel info a historické offsety hodin. Vlastní
stránkování, časovač, přerušení, signály a boot zůstávají k portování.

Patnáct dalších payloadů libc→VFS (souborové I/O, metadata, cesty
odkazů, fcntl/ioctl, statvfs a odpojení) používá nativní adresy a délky.
Zůstávají 32bitové deskriptory, příznaky a ID, 64bitové souborové
offsety/zařízení i všechny offsety i386. Celkem se kontroluje 51
skutečných rozložení (48 migrovaných, jedno dříve nativní, dvě dosud
nekompatibilní) a překlad 24 i386 produkčních klientů. Mount a zprávy
s vloženou cestou vyžadují zvláštní návrh protokolu; celá nativní
hlavička IPC dosud není kvalifikována.

Deset dalších payloadů pokrývá select a socketové operace, informace
o procesu, požadavky na čas, wait4, službu RTC a svrctl. Nativní adresy,
délky a hodnoty long mají šířku LP64; pevná ID, deskriptory, příznaky
a délky socketových adres zůstávají 32bitové. Hostitelské kontroly
pokrývají 61 skutečných rozložení (58 migrovaných, jedno dříve nativní,
dvě nekompatibilní) a překlad 35 i386 produkčních klientů. Staré i386
rozložení je zachováno; nejde o kvalifikaci smíšeného ABI ani běhu
nativních služeb.

Deset dalších payloadů pokrývá System V semafory a sdílenou paměť,
brk, odmapování sdílené paměti a systémové informace. Nativní key_t,
ukazatele a délky v bajtech odpovídají datovému modelu cíle; původní
32bitová ID, příznaky a počet operací semaforu zachovávají šířku.
Poslední položka ještě vyžaduje samostatnou kontrolu volajících a
sémantiky před kvalifikací nativního běhu. Všechny offsety i386 zůstávají
stejné. Hostitelské kontroly pokrývají 71 skutečných rozložení
(68 migrovaných, jedno dříve nativní, dvě nekompatibilní) a 46
produkčních i386 klientů. Nativní běh služeb a kvalifikace celého ABI
zpráv zůstávají otevřené.

Nativní hlavičku libc jump-bufferu amd64 nyní instaluje manifest
strojových hlaviček. Definice vycházejí z připnutého zdroje NetBSD 11
(sys/arch/amd64/include/setjmp.h, commit
654655e59c0a07a220db08a3e12954e2dd33b064), s podmínkou nativního LP64.
Skutečné veřejné deklarace jump-bufferu se překládají v obou modelech
a existující rutina amd64 bez ukládání signálů prošla hostitelskými
testy při -O0 i -O2. Obnova kontextu a signálové varianty ještě nejsou
kvalifikovány. Dále se překládá sedm skutečných zdrojů libc na každé
architektuře pro klasifikaci a konstanty rozšířené přesnosti; hostitelský
test amd64 kontroluje konečné hodnoty, znaménko nuly, subnormální
hodnoty, nekonečno a NaN. Jde o hostitelské testy uživatelského prostoru,
nikoli o kvalifikaci vlastní libc ani boot MINIXu.

Sedm dalších nativních IPC rozložení se týká požadavků a odpovědí
hodin, souborových časů, odpovědí a informací sysctl a využití prostředků
VM. LP64 adresy, délky, stav se znaménkem i nativní long mají plnou
šířku; sekundy zůstávají 64bitové, zatímco granty, endpointy,
deskriptory souborů a příznaky zůstávají 32bitové. Všechny offsety i386
jsou nezměněny. Hostitelské testy nyní kontrolují 78 skutečných
rozložení (75 migrovaných, jedno dříve nativní, dvě nekompatibilní) a
překládají 62 produkčních klientů i386. Tím není kvalifikován běh
nativních služeb ani rozšířena existující pole protokolu s pevnou šířkou.

Nativní hlavička disklabel amd64 nyní vychází z připnutého NetBSD 11
(sys/arch/amd64/include/disklabel.h, commit
654655e59c0a07a220db08a3e12954e2dd33b064), s podmínkou nativního LP64 a
stávající výjimkou pro hostitelské nástroje. Testy překládají skutečné
veřejné definice disklabel pro ELF32/ELF64, kontrolují nezměněný
404bajtový rozsah metadat oddílů i offsety položek a rozlišují
historické minor číslování i386 od nativního amd64. Nativní struktura
má čtyři koncové výplňové bajty, které nejsou trvalými metadaty.
Původní implementace kontrolního součtu libutil se překládá pro oba
cíle a amd64 hostitelský test používá pouze běžný platný štítek v paměti.
Nejde o kvalifikaci diskového I/O, instalace ani ovladačů úložišť amd64.

Existující společný nativní assembler libc amd64 nyní implementuje
osmibitové a šestnáctibitové atomické porovnání a záměnu deklarované
ve veřejné uživatelské hlavičce. Nové vstupní body jsou pouze pro
uživatelský prostor; kód i386 a jaderné cesty zůstávají nezměněny.
Skutečné zdroje atomických operací se překládají s fatálními varováními
pro ELF32 i ELF64. Testy na hostiteli amd64 ověřují běžné operace
porovnání a záměny v 8/16/32/64 bitech, sčítání, záměnu nativní long
a paměťové bariéry. Nejde o kvalifikaci jaderných atomických operací,
startu cílové libc ani běhu služeb MINIX.

Existující nativní assembler amd64 pro skoky ukládající signálovou masku
se nyní překládá s ELF PIC makrem volání a před voláním funkce pro masku
zarovnává zásobník volajícího. Skutečné zdroje i386 a amd64 se překládají
jako objekty ELF32/ELF64. Nativní hostitelské testy ověřují běžné
setjmp/longjmp a sigsetjmp/siglongjmp s uložením masky i bez něj při
-O0/-O2 vůči lokální ABI testovací hranici ověřující zarovnání volání
a vyvážené uložení a obnovu masky. Nejde o nativní signálovou cestu PM
MINIXu: skutečné doručování signálů, obnova kontextu jádrem a start
nativní libc ještě vyžadují kvalifikaci.

Sedm dalších nativních IPC rozložení nyní zachovává LP64 adresy a délky
pro mmap, informační dotazy VM a jeho referencí, informace endpointu,
socketovou cestu a požadavky profilování. Původní i386 offsety a šířky,
64bitový souborový offset, 32bitové položky endpointů, grantů a
deskriptorů i rozsah payloadu 56 bajtů jsou beze změny. Testy nyní
kontrolují 85 skutečných rozložení (82 migrovaných, jedno dříve nativní,
dvě nekompatibilní) a 70 produkčních klientů i386. Samostatný protokol
mmap mezi VM a VFS nadále obsahuje explicitně 32bitová adresní pole;
tento protokol a chování nativních služeb vyžadují další práci před
kvalifikací mmap na amd64, zejména pro adresy nad 4 GiB.

Nativní veřejné deklarace signálů a úložiště strojového kontextu amd64
nyní umožňují překlad běžného kódu signálových množin libc se skutečnými
cílovými hlavičkami. Datové definice vycházejí z připnutého NetBSD 11
amd64 mcontext.h, signal.h a frame_regs.h (commit
654655e59c0a07a220db08a3e12954e2dd33b064), ale nepřejímají kontextové
příznaky NetBSD, jaderné rámce, sémantiku XSAVE ani historický MINIX
sigreturn. Výslovné podmínky pro uživatelský prostor odmítají jádro
a nesprávný datový model. Skutečné deklarace a libc sigsetops.c se
překládají pro ELF32/ELF64; hostitelský test amd64 provádí jen běžné
operace signálových množin v lokální paměti. Dnešní kontext MINIX i386
má 784 bajtů včetně stávajících magic/flags, nikoli historických
776 NetBSD; stejný celkový rozsah amd64 neznamená kompatibilitu ABI.
Nativní doručování signálů a obnova kontextu jádrem ještě vyžadují
samostatně kvalifikovaný protokol.

Šest dalších požadavků VFS→souborový systém nyní zachovává LP64 délky
bajtů a cest pro blokové čtení/zápis, create, getdents, link, mkdir a
mknod. Stávající šířky ID zařízení/inode, grantů, mode a uid/gid i
všechny offsety i386 zůstávají stejné; upraven byl pouze nevyužitý
datový prostor a zarovnání LP64. Payload lookup vyžaduje samostatný
návrh protokolu, protože jeho nativní položky se nevejdou do 56 bajtů
ani bez výplně. Nyní je 91 vybraných kontrol rozložení/offsetů
(88 migrovaných, jedno dříve nativní, dvě nekompatibilní) a 71 překladů
skutečných produkčních klientů i386.

Samostatná úplná kontrola velikostí prověřuje všech 256 skutečných
deklarací payloadů pro ELF32/ELF64: 256/256 se vejde pro i386,
216/256 pro amd64 a 40 zatím překračuje velikost payloadu. Každá
zbývající výjimka má explicitní přesnou očekávanou velikost v
regresním skriptu. Dočasná kontrola nahrazuje aserce jen ve vygenerovaném
testu; produkční aserce 56bajtového payloadu i test celé i386 hlavičky
jsou nezměněny. Samotné dodržení velikosti neznamená kvalifikaci všech
položek a volajících a celé nativní ABI zprávy zbývá kvalifikovat.

Deset dalších běžných IPC definic paměťových operací nyní používá
nativní šířku adres a bajtových délek pro mapování/odmapování/remapování
VM, adresní dotazy, skalární/vektorové kopírování a požadavky na
vyplnění/mapování paměti. Stávající ID endpointů a grantů i explicitně
pevně široké čítače zůstávají 32bitové; všechny offsety i386 se zachovaly.
Jde pouze o migraci datového rozložení; autorizace jádra, sémantika
správy paměti, DMA ani chování cílových služeb se nemění a těmito
hostitelskými kontrolami nejsou kvalifikovány. Trvalý census nyní
eviduje 256/256 vyhovujících 56bajtových payloadů i386, 226/256
vyhovujících amd64 a 30 přesně sledovaných velikostních výjimek.
Celkem je 101 vybraných kontrol rozložení/offsetů (98 migrovaných,
jedno dříve nativní, dvě nekompatibilní) a 80 překladů skutečných
produkčních klientů i386.

Dalších devět payloadů signálového kontextu a životního cyklu služeb
zachovává offsety i386 a pevné identifikátory. Nativní adresy a ukazatele
se vejdou do 56 bajtů amd64 využitím původní nevyužité výplně. Produkční
velikostní aserce zůstávají beze změny. Úplný census eviduje 256/256
vyhovujících payloadů i386 a 235/256 amd64, s 21 přesnými velikostními
výjimkami. Celkem je 110 vybraných kontrol rozložení (107 migrovaných,
jedno dříve nativní, dvě nekompatibilní) a 94 překladů skutečných klientů
i386. Tyto kontroly nekvalifikují nativní obnovení kontextu, restart
služby, smíšené IPC ani nativní boot.

Další čtyři informační a diagnostické payloady mají ověřené nativní
rozložení: informace o firmwaru, diagnostický buffer, systémové informace
a metadata PCI BAR. Offsety i386 a pevné šířky polí se nemění, včetně
32bitové základny BAR a příznaků; tato změna nepřidává 64bitové adresování
BAR ani nekvalifikuje běh firmwaru, diagnostiky či PCI. Úplný census
obsahuje 239/256 vyhovujících 56bajtových payloadů amd64, 17 přesných
výjimek a 256/256 vyhovujících i386. Celkem je 114 vybraných kontrol
rozložení (111 migrovaných, jedno dříve nativní, dvě nekompatibilní)
a 99 překladů skutečných klientů i386.

Dvě další datová rozložení I/O ovladačů se vejdou do nativního
56bajtového payloadu, se zachováním všech offsetů i386 a pevných šířek
polí požadavku, endpointu a počtu vektorů. Tato změna nepřidává I/O
operace ani přístupová oprávnění a nekvalifikuje běh hardwaru. Úplný
census eviduje 241/256 vyhovujících payloadů amd64 a 256/256 i386,
s 15 přesnými nativními výjimkami. Celkem je 116 vybraných kontrol
rozložení (113 migrovaných, jedno dříve nativní, dvě nekompatibilní)
a 106 překladů skutečných klientských zdrojů i386.

Další tři payloady se vejdou nativně: spuštění procesu, vzdálené
předávání MIB a registrace ovladače. Poslední dva mají pole nativní
šířky na začátku pouze v LP64, se zachováním všech identifikátorů,
délek, verzí a osmi domén ovladače. Offsety a typy i386 se nemění.
Census eviduje 244/256 vyhovujících payloadů amd64 a 256/256 i386,
12 přesných výjimek, 119 vybraných kontrol rozložení (116 migrovaných,
jedno dříve nativní, dvě nekompatibilní) a 109 překladů skutečných
klientů i386.

Sedm zbývajících payloadů obsahuje více než 56 bajtů skutečných polí
i bez zarovnání: tři generická historická rozložení 2, 3 a 9, sysctl,
mount, cesta a filesystem lookup. Budoucí návrh musí zvolit nativní
protokol pro rozsáhlejší data bez zúžení ukazatelů, odstranění
významových polí či změny i386. Změny nativního odesílatele a příjemce
se musí koordinovat a před zapnutím ABI ověřit kompatibilitu i běžný
provoz v cíli. Ostatních pět výjimek zůstává explicitně sledováno pro
samostatnou kontrolu. Datové změny nekvalifikují nativní spuštění procesu,
předávání MIB ani registraci ovladače za běhu.

Posledních pět payloadů, jejichž stávající pole se vejdou, prošlo
kontrolou rozložení pouze změnou výplně LP64. Původní oprávnění,
význam požadavků, endpointy, šířky polí a offsety i386 se nemění;
překlady nevykonávají žádné řídicí či diagnostické operace. Census
eviduje 249/256 vyhovujících payloadů amd64 a 256/256 i386, sedm
přesných velikostních výjimek, 124 vybraných kontrol rozložení (121
migrovaných, jedno dříve nativní, dvě nekompatibilní) a 117 překladů
skutečných klientských zdrojů i386.

Pro sedm skutečně nadměrných rozložení je upřednostněným návrhem
k posouzení zachování 64bajtové obálky IPC a zavedení explicitně
verzované nativní reprezentace větších dat s využitím stávajícího
kontrolovaného mechanismu přenosu dat, kde je vhodný. Posouzení
jednotlivých zpráv musí stanovit potřebné šířky, vlastnictví objektů,
životnost, dokončení a běžné zpracování chyb, ověřit nativní příjemce
i odesílatele a zachovat ABI i386. Alternativní nová obálka by
vyžadovala samostatné posouzení ABI celého systému. Ani jeden návrh
zde není implementován. Produkční velikostní aserce zůstávají platné
a kompletní nativní IPC ani běh nejsou kvalifikovány.

Prvním kandidátem pouze k posouzení je nadměrný payload cesty.
Stávající odesílatel zachovává adresu i u cesty vložené do zprávy,
proto navržený pevný 64bajtový datový záznam zachovává plnou 64bitovou
adresu a délku, 32bitové příznaky a režim a všech 40 vložených bajtů.
Samostatný 56bajtový deskriptor obsahuje verzi a velikost záznamu;
referenční pole zůstává rezervované bez přiděleného významu. Testovací
fixture ověřuje přesné offsety ve skutečných objektech ELF32 a ELF64
a zachování bajtů na hostiteli x86-64 bez dereference jakékoliv hodnoty.
Produkční deklarace, číslo zprávy, odesílatel ani příjemce se nemění.
Původní zpráva cesty má stále 56 bajtů i386 a 64 amd64; její vybrané
kontroly offsetů zvyšují celkový počet na 125 (121 migrovaných, jedno
dříve nativní, tři nekompatibilní) a překlady skutečných klientů i386
na 124. Census zůstává 249/256 amd64. Nativní transport, vlastnictví
a životnost záznamu, stávající oprávnění a zpracování chyb příjemcem
se musejí společně posoudit a ověřit před aktivací za běhu. Smíšené
IPC zůstává nepodporované.

Druhý kandidát pouze k posouzení pokrývá metadata mount. Jeho pevný
72bajtový záznam zachovává 32bitové příznaky, čtyři plné 64bitové
délky a čtyři plné 64bitové hodnoty adres. Samostatný 56bajtový
deskriptor má stejný návrh verze a velikosti, reference zůstává
rezervovaná bez přiděleného významu. Obě testovací fixture se
překládají proti skutečným cílovým hlavičkám jako ELF32 a ELF64
a procházejí hostitelským testem zachování bajtů; žádná adresa
není dereferencována ani prováděna operace souborového systému.
Ověřené offsety původního payloadu mount (56 bajtů i386, 96 amd64)
zvyšují počet vybraných kontrol na 126 (121 migrovaných, jedno
dříve nativní, čtyři nekompatibilní) a počet překladů skutečných
klientů i386 na 125. Produkční census zůstává 249/256 amd64,
256/256 i386; dvě ze sedmi nadměrných struktur mají pouze návrh
reprezentace, nikoli produkční migraci.

Před aktivací transportu mount je nutné posoudit vlastnictví
a životnost záznamu při dokončení i chybách, zachování významu
všech původních dat a stávajících oprávnění a koordinaci nativního
odesílatele s příjemcem. Číslo protokolu ani význam reference
nelze přidělit před tímto posouzením a následnými izolovanými
testy v cíli. ABI i386 a omezení běhu zůstávají nezměněny.

Ověřený stabilní i386 commit CI #103 d7c50d99ba10e271c847ea8fd411e12
je nyní součástí nezávislé integrační historie amd64, beze změny
stabilní větve i386. Převzaté hostitelské testy RNG, konzole, USB2 a ALE
běží v izolovaném workflow; dalších sedm přenositelných produkčních
ovladačových jader se překládá do skutečných ELF32 a ELF64 objektů s
hlavičkami příslušného cíle. Překlad objektů ani CPU-only testy
nekvalifikují nativní běh zařízení, DMA, IRQ, IPC služeb ani aktivaci
hardwaru. Ochrana plného nativního release zůstává v platnosti.

Třetí kandidát pouze k posouzení pokrývá metadata vyhledávání
v souborovém systému. Pevný 72bajtový záznam zachovává dva původní
64bitové identifikátory inode, všechny tři nativní délky v 64bitové
šířce, příznaky, identifikátory grantů, uživatele a skupiny v jejich
skutečných pevných šířkách a všech osm vložených bajtů. Referenční
pole 56bajtového deskriptoru zůstává rezervované bez přiděleného
významu. Test používá skutečné typy identifikátorů MINIXu, překládá
se jako ELF32 a ELF64 a ověřuje zachování bajtů na hostiteli.
Číselné vzorky nepředstavují žádná oprávnění; neprovádí se
vyhledávání, práce s identitou, grant ani přenos dat. Původní
payload vyhledávání má stále 56 bajtů i386 a 72 amd64, explicitní
kontroly offsetů zvyšují celkový počet na 127 (121 migrovaných, jedno
dříve nativní, pět nekompatibilních). Oba původní klienti i386 se
již překládají v sadě 125 klientů.

Před aktivací nativního protokolu vyhledávání je nutné posoudit
zachování původního významu dat a oprávnění, vlastnictví a životnost,
dokončení i chyby a koordinaci nativních účastníků. Testovací
rozložení nedefinuje žádný protokol za běhu ani význam reference.
Tři ze sedmi nadměrných rozložení nyní mají návrh reprezentace;
produkční census zůstává 249/256 amd64 a 256/256 i386.

Čtvrtý kandidát pouze k posouzení pokrývá metadata systémových
informací (sysctl). Navržený pevný 80bajtový záznam zachovává tři
plné 64bitové hodnoty adres, obě plné 64bitové délky, 32bitový
počet prvků názvu a všech osm původních 32bitových vložených
prvků názvu se znaménkem. Reference v 56bajtovém deskriptoru
verze a velikosti zůstává rezervovaná bez přiděleného významu.
Skutečné produkční konstanty CTL_SHORTNAME a obálky řídí regresi
ELF32/ELF64 a hostitelskou kontrolu zachování bajtů. Neprovádí
se dotaz, změna, dereference ani přenos dat. Původní payload
sysctl má stále 56 bajtů i386 a 80 amd64; explicitní kontroly
offsetů zvyšují celkový počet na 128 (121 migrovaných, jedno
dříve nativní, šest nekompatibilních). Stávající klient libc
i MIB se již překládají v sadě 125 klientů.

Před aktivací nativního transportu systémových informací je
nutné posoudit stávající význam dat a oprávnění, vlastnictví
a životnost záznamu, dokončení i chyby a koordinaci nativních
účastníků. Nebyl přidělen protokol za běhu ani význam reference.
Čtyři ze sedmi nadměrných rozložení nyní mají návrh pouze k
posouzení; produkční census zůstává 249/256 amd64 a 256/256 i386.

Pátý kandidát pouze k posouzení pokrývá generický historický typ 3.
Pevný 64bajtový datový záznam zachovává obě 32bitové hodnoty
se znaménkem, plnou 64bitovou hodnotu ukazatele a všech 44
vložených bajtů. Tvar 56bajtového deskriptoru má rezervovanou
referenci bez přiděleného významu. Fixture ověřuje skutečné
rozložení ELF32 a ELF64 i zachování bajtů na hostiteli bez
dereference jakékoliv hodnoty. Původní typ má stále 56 bajtů
i386 a 64 amd64, již počítané rozložení má nyní explicitně
ověřené offsety a šířky polí. Stávající alias IPC pro jméno
registrace USB vede ke skutečnému zdroji libusb i386, který
se také překládá; sada tak obsahuje 126 klientů. Neaktivuje se
žádná operace USB, nový protokol, produkční rozložení ani oprávnění.

Před volbou nativní reprezentace tohoto generického typu je
nutné posoudit všechna skutečná pojmenovaná použití včetně aliasů
a upřednostnit význam konkrétní zprávy před jediným významem
všech generických polí. U konkrétního odesílatele a příjemce
se posoudí vlastnictví, životnost, stávající oprávnění, dokončení
a chyby. Pět ze sedmi nadměrných typů má návrh pouze k posouzení,
nikoli produkční migraci: census zůstává 249/256 amd64 a 256/256
i386; 128 vybraných kontrol rozložení a 126 klientů i386.

Šestý kandidát pouze k posouzení pokrývá generický historický
typ 9. Pevný 64bajtový datový záznam zachovává obě 64bitová
pole bez znaménka, všech pět nativních long v podepsané
64bitové šířce a všechna čtyři 16bitová pole se znaménkem.
Samostatný 56bajtový deskriptor verze a velikosti má
rezervovanou referenci bez přiděleného významu. Skutečné
rozložení ELF32 a ELF64 i zachování bajtů na hostiteli
jsou ověřeny pouze číselnými vzorky; neprovádí se žádná
operace VM, přenos ani jiná operace. Původní typ má stále
56 bajtů i386 a 80 amd64; explicitně se ověřují původní
offsety a šířky všech polí. Stávající pojmenované aliasy
identifikují tři skutečné klienty i386 v knihovně, VFS
a VM, které jsou nyní také syntakticky překládány bez
provádění operací. Sada obsahuje 129 klientů.

Před volbou nativní reprezentace generického typu 9 je
nutné posoudit jednotlivá skutečná pojmenovaná použití,
význam dat, stávající oprávnění, vlastnictví a životnost,
koordinaci nativních účastníků, dokončení a chyby. Číslo
protokolu ani význam reference nebyly přiděleny. Šest ze
sedmi nadměrných typů má návrh pouze k posouzení, nikoli
produkční migraci; census zůstává 249/256 amd64 a 256/256
i386, 128 vybraných rozložení a 129 klientů i386.

Sedmý kandidát pouze k posouzení pokrývá generický historický
typ 2. Pevný 64bajtový datový záznam zachovává podepsanou
64bitovou hodnotu, obě nativní hodnoty long v podepsané
64bitové šířce, plnou 64bitovou hodnotu ukazatele, celé
skutečné 16bajtové úložiště množiny signálů, všechna tři
32bitová celá čísla se znaménkem i podepsané 16bitové
pole. Samostatný 56bajtový deskriptor má rezervovanou
referenci bez přiděleného významu. Skutečné objekty ELF32
a ELF64 ověřují navržené rozložení a skutečný typ množiny
signálů; hostitelský test ověřuje každé datové pole i
všechny bajty množiny jako neprůhledná data. Nedochází
k dereferenci ukazatele, doručování signálu ani operaci
zařízení. Původní typ má stále 56 bajtů i386 a 72 amd64,
jsou ověřeny offsety a šířky každého původního datového
pole; celkem je 129 vybraných rozložení. Šest skutečných
zdrojů knihovny PCI i386 s původními aliasy se nyní
syntakticky překládá, sada obsahuje 135 klientů i386.

Všech sedm nadměrných typů nyní má návrhy pouze
k posouzení, nikoli produkční migraci. Census zůstává
249/256 amd64 a 256/256 i386; sedm původních produkčních
velikostních asercí zůstává platných. Před aktivací je
nutné určit jednotlivé skutečné pojmenované zprávy a
zúčastněné nativní odesílatele a příjemce, posoudit
původní význam dat a oprávnění, vlastnictví a životnost
záznamu, dokončení a chyby a poté ověřit běžný izolovaný
provoz v cíli. Čísla protokolů ani význam referencí
deskriptorů nejsou přiděleny, smíšené IPC ani celé
nativní jádro nejsou kvalifikovány.

Nativní veřejná hlavička `machine/param.h` nyní poskytuje
chybějící identitu architektury uživatelského prostoru, jednotku
stránky 4 KiB, zarovnání zásobníku 16 bajtů a stávající
převodní jednotku disku 512 bajtů pro společná makra
`sys/param.h`. Referencí je amd64 param.h NetBSD 11 v revizi
654655e59c0a07a220db08a3e12954e2dd33b064; nepřenášejí se
adresy jádra NetBSD, limity CPU ani předpoklady rozložení VM.
Hlavička výslovně odmítá režim překladače i386, jádro
a samostatné prostředí; původní hlavička i ABI i386 se nemění.
Skutečné stávající zdroje libc `basename.c` a `dirname.c`
se překládají jako ELF32 a ELF64 s cílovými hlavičkami
a jejich nativní objekty procházejí hostitelskými čistě
textovými testy prázdného řetězce, kořene, jediné složky
a koncových lomítek. Neprovádí se přístup k souborům, IPC
ani cílový běh. Nativní převody jednotek stránek a disku
nad 4 GiB jsou ověřeny bez zúžení. Produkční census IPC,
všech sedm návrhů i omezení běhu zůstávají nezměněny.

Stávající implementace třídění v libc nyní ověřuje zarovnání
pro výměnu prvků pomocí nativního celočíselného typu adresy
bez znaménka `uintptr_t` namísto odečítání nulového ukazatele.
Běžné třídění zarovnaných prvků a bajtových záznamů i veřejné
ABI i386 zůstává stejné. Skutečné optimalizované zdroje
`qsort.c` a `bsearch.c` se překládají s cílovými hlavičkami
jako ELF32 a ELF64. Hostitelská kontrola spojuje skutečné
objekty ELF64 a třídí podepsané nativní hodnoty long nad
a pod 32bitovými mezemi, včetně duplicit, i tříbajtové
záznamy se zachováním souvisejících bajtů; ověřuje běžné
úspěšné a neúspěšné vyhledávání. Neprovádí přístup k
souborům, cílové IPC, operaci s oprávněními ani jádrem.
Kvalifikuje běžné knihovní objekty, nikoli celé nativní
libc nebo nativní vydání. Census IPC a omezení běhu se
nemění.

Stávající převody čísel radix-64 knihovny libc `a64l`, `l64a`
a `l64a_r` nyní výslovně používají 32bitovou vnitřní
reprezentaci místo nativní šířky long. Odpovídají tak
[rozhraní POSIX a64l/l64a](https://pubs.opengroup.org/onlinepubs/9699919799/functions/a64l.html):
kódování ignoruje bity nad pozicí 31 a dekódování rozšiřuje
znaménko 32bitového výsledku do nativní šířky long. Veřejné
signatury funkcí i ABI i386 se nemění. Skutečné optimalizované
zdroje libc se překládají s cílovými hlavičkami jako ELF32
a ELF64. Hostitelská kontrola spojuje skutečné objekty ELF64
a ověřuje běžné převody nuly, jednotlivých i více číslic,
podepsané 32bitové meze, vyšší bity nativního long a
reentrantní výstupní funkci. Neprovádí přístup k souborům,
IPC ani privilegované operace. Manuál nyní vysvětluje pevnou
reprezentaci. Census IPC a omezení běhu se nemění.

Veřejná hlavička `strings.h` nyní deklaruje stávající
funkce knihovny `ffsl` a `ffsll` pod stejnou podmínkou
zdroje NetBSD a XSI jako připnutá hlavička NetBSD 11
(654655e59c0a07a220db08a3e12954e2dd33b064). Nemění se žádná
signatura funkce ani ABI i386. Skutečné optimalizované
zdroje libc `ffs`, `ffsl`, `ffsll`, `popcount32`
a `popcount64` se překládají s cílovými hlavičkami jako
ELF32 a ELF64. Veřejné nativní typy funkcí se překládají
v obou modelech včetně viditelnosti X/Open 800; nativní
hostitelský test volá skutečné funkce ELF64 bez nahrazení
vestavěnými funkcemi překladače, ověřuje běžné hodnoty
nad bitem 31, nejvyšší bit se znaménkem, nulu, počty
bitů v plné šířce a nativní aliasy. Test nepředpokládá
ani neprovádí ověření dostupnosti hardwarových instrukcí,
cílového IPC, oprávnění či běhu jádra. Produkční census
IPC a omezení běhu se nemění.

Veřejné hlavičky `string.h` a `wchar.h` nyní zpřístupňují
již sestavovaná rozhraní libc `mempcpy`, `strchrnul` a
`wmempcpy` podle připnutých deklarací NetBSD 11
(654655e59c0a07a220db08a3e12954e2dd33b064). Žádná stávající
signatura ani ABI i386 se nemění. Skutečné optimalizované
zdroje `mempcpy.c`, `strchrnul.c`, `wmemcpy.c` a
`wmempcpy.c` se překládají s cílovými hlavičkami jako
ELF32 a ELF64 s fatálními varováními a kontrolou prototypů.
Hostitelský test spojuje skutečné nativní objekty i nativní
implementaci memcpy a ověřuje běžné kopírování bajtů a
širokých znaků, ukazatele na konec, kopírování nulové
délky a hledání znaku.

Stejný vstupní test navíc spouští volitelný analyzátor
překladače nad 15 skutečnými běžnými zdroji libc pro každý
model: současné řetězcové funkce a dřívější skupiny
textových cest, třídění, hledání, radix-64 a bitových
operací. Překlad s analyzátorem GCC používá fatální
varování, žádné nahrazení vestavěnými funkcemi a ověřuje
každou třídu ELF. S GCC 14 prošlo 30 překladů analyzátorem
bez diagnostiky. Překladač bez této volitelné kontroly
musí nadále projít přísným běžným překladem
a hostitelskými testy. Jde o vymezenou analýzu knihovny,
nikoli statickou kontrolu celého systému nebo kvalifikaci
běhu v cíli. Produkční census IPC a omezení běhu se nemění.

Veřejná hlavička `stdlib.h` nyní deklaruje stávající
kontextová rozhraní `qsort_r` a `mergesort_r`, se stejnou
viditelností a pořadím argumentů callbacku jako připnutá
hlavička NetBSD 11 (654655e59c0a07a220db08a3e12954e2dd33b064).
Stávající výpočty zarovnání mergesort nyní používají
`uintptr_t` namísto odečítání nulového ukazatele. Běžné
platné chování x86 i ABI i386 se nemění. Skutečné
optimalizované objekty qsort a mergesort se překládají
s cílovými hlavičkami, fatálními varováními a kontrolou
prototypů jako ELF32 a ELF64. Veřejná deklarace qsort_r
se překládá také v režimu POSIX.1-2024. Nativní hostitelský
test spojuje skutečné objekty ELF64, používá oddělené
kontexty a vzestupné i sestupné řazení podepsaných hodnot
long nad hranicemi 32 bitů a ověřuje stabilní pořadí
shodných klíčů u mergesort. Používá běžnou hostitelskou
alokaci, nikoli cílovou alokaci nebo IPC. Vymezená skupina
analyzátoru GCC se rozšiřuje na 16 běžných zdrojů libc
pro každý model; všech 32 překladů analyzátorem prošlo
bez diagnostiky s GCC 14. Produkční census IPC a omezení
běhu se nemění.

Uživatelské rozhraní `heapsort_r` nyní sdílí existující algoritmus
heapsort a odpovídá veřejné signatuře NetBSD 11. Původní ABI předává
komparátor přes typovaný kontext; jádro, standalone a hostitelské
nástroje si ponechávají původní signaturu. Ověřujeme skutečné objekty
ELF32/ELF64, veřejné prototypy, běžné řazení klíčů typu long přes 32 bitů
a původní komparátor. Analyzer pokrývá 17 běžných skutečných zdrojů libc
na každý model. Jde o hostitelskou kontrolu, ne běh cílového systému.

## Postup implementace

1. **Cíl a ABI:** zachovat i386 sestavení i výstupy; doplnit chybějící
   x86_64 hlavičky a cíl toolchainu. Definovat nativní IPC payloady s
   přesnými šířkami položek, zachovat pokud možno 64B zprávu a pro větší
   data použít granty. Zachovat přesné i386 rozložení a sémantiku
   endpointů a grantů. Diskové a síťové formáty kontrolovat zvlášť;
   neměnit trvalé struktury pouhou změnou délky strojového slova.
2. **Zavedení jádra v long mode:** nativní EFI cesta pro ELF64, nový
   linker skript, GDT/TSS/IDT, rámce výjimek a přerušení, vstup/návrat
   systémového volání a zarovnání zásobníku. Jedno CPU a jasný sériový
   příznak jako první test. Úspěch ELF32 nepovažovat za důkaz ELF64.
3. **VM a IPC:** čtyřúrovňové stránkování, kanonické adresy, práva
   stránek a velikosti fyzických rámců; nahradit natvrdo 32bitové
   adresy v obecných cestách VM kontrolovanými adresními typy. Zprovoznit
   IPC, granty, VM, PM, VFS a RS při zachování izolace a obnovy služeb.
4. **Uživatelský prostor a ovladače:** C runtime, systémová volání,
   signály, přepínání kontextu, ELF64 exec/debug/linking, limity DMA a
   služby ovladačů. Ověřit 64bitový login a shell. Kompatibilita běhu
   32bitových aplikací *uvnitř 64bitového jádra* bude případná samostatná
   další etapa s překladačem IPC; samostatný i386 systém zůstává podporován.
5. **Plnohodnotné sestavení:** vytvořit oddělené ELF64 HDD/ISO/USB obrazy
   a kvalifikační CI. Nejdříve UEFI, poté samostatná BIOS cesta. Vyžadovat
   readelf kontrolu jádra a modulů, nativní přihlášení a paměť procesu
   nad 4 GiB, VM/granty, FS, bezpečnost instalátoru, RS restart, ACPI a
   SMP. Každé začlenění znovu prověřit i i386. Výběr 64 bitů povolit pro
   plný release až po splnění těchto podmínek.

Zdroje: [návod NetBSD k build.sh](https://netbsd.org/docs/guide/en/chap-build.html), [AMD64 systémová příručka](https://docs.amd.com/v/u/en-US/24593_3.44_APM_Vol2)
a [x86-64 System V ABI](https://gitlab.com/x86-psABIs/x86-64-ABI/-/tree/master).

### Společný produkční graf sestavení (26. prosince 2026)

Místo samostatného portování každé převzaté utility nyní kontrolujeme
skutečný graf sestavení pomocí nativního nbmake. Stejná kontrola se
spouští před sestavením hostitelského Clangu:

```sh
sh releasetools/test_x86_release_build_graph.sh /cesta/k/nbmake
```

Kontrola vyhodnocuje skutečné produkční Makefile pro obě dvojice
architektur v oddělených cestách objektů, cílového systému a nástrojů.
Ověřuje pořadí nástroje → adresáře distribuce → hlavičky → knihovny →
userland, seznam startovacích objektů se správnou velikostí ELF, pořadí
csu, libsys, libmthread, libc a dalších knihoven i společné pořadí
položek SUBDIR v bin, usr.bin, sbin, usr.sbin a libexec. Programy
nesestavuje ani nespouští.

Porovnání odhalilo zděděný výchozí parametr NetBSD MKZFS=yes pro amd64,
který do nekvalifikovaného sestavení MINIXu přidával šest knihoven
CDDL/ZFS. MINIX nyní používá MKZFS=no pro obě architektury; explicitní
MKZFS=yes zůstává pro budoucí kvalifikaci, původní výchozí nastavení
mimo MINIX zůstává zachováno. Pět knihoven dosud vybíraných pouze pro
i386 (libacpi, libhgfs, libvassert, libvboxfs, libvirtio) se na amd64
zatím nezapíná. Jde o výběr sestavení, nikoli implementaci ZFS či ovladačů.

Brána plného sestavení zůstává beze změny. Nejprve dokončíme chybějící
nativní architekturní vstupy jádra, VM, IPC a syscall vrstvy libc uvedené
výše, následně kvalifikaci celé libc/libsys a startu programů. Až bude
toto rozhraní funkční, sestavíme a otestujeme společný userland jako
celek; jednotlivé utility upravíme jen při konkrétním prokázaném selhání.

### Produkční sestavení startovacích objektů

Skutečný cíl `all` v lib/csu odhalil další překážku sestavení:
crt0 i gcrt0 se vybírají i při MKPROFILE=no; překlad amd64 gcrt0
se zastavil na chybějícím machine/profile.h. Společný zdroj startu
makra mcount z této hlavičky nepoužívá. Úprava pouze pro amd64 zachovává
skutečná volání profilovacího runtime i nevyřešené odkazy linkeru; nic
nenahrazuje maketou ani nepřebírá i386 assembler. Povinný seznam souborů
release zůstává stejný.

Nová kontrola sestavuje všech osm objektů na každou architekturu
skutečnými produkčními recepty CSU včetně genassym, relokovatelného
linkování a objcopy. Ověřuje manifest, ELF třídu, startovací globální
proměnné, Minix identifikační note i povinné nevyřešené odkazy gcrt0
monstartup, _mcleanup, __eprol a __etext. Lokální překlad skutečných
zdrojů hostitelským GCC prošel všech šestnáct objektů; před opravou
prošla i386 a amd64 selhala na machine/profile.h. Kvalifikace nativním
cílovým Clangem je samostatná. Nejde o kvalifikaci profilování,
konečného spustitelného souboru ani jeho běhu v MINIXu.

### Produkční instalace veřejných hlaviček a další závislost libc

Obě architektury nyní používají skutečné recepty NBMake `includes`
pro vybrané architekturní hlavičky, sdílené x86 a sys hlavičky a
rekurzivní strom MINIX/veřejných/společných hlaviček do oddělených
dočasných DESTDIR. Hostitelská instalace provádí skutečné kopírování
souborů a čtení odkazů, nejde o konečný instalační toolchain release.
Kontrola provede instalaci dvakrát a porovná přesné soubory a cíle
symbolických odkazů s vyhodnocenými produkčními manifesty.

Lokálně ověřeno **645 běžných hlaviček i386 a 589 amd64** a
**17 odkazů pro každou architekturu**. Typovaný běžný klient byl
přeložen pouze proti instalovaným hlavičkám a builtin hlavičkám
překladače, bez fallbacku do zdrojového stromu. Zděděný odkaz
sys/soundcard.h je zaznamenán, jeho cíl v této části není přítomen;
ostatní kontrolované odkazy se vyřeší uvnitř stagingu. Nativní Clang
se ověřuje samostatně. Nejde o kompletní sysroot, IPC ani celou libc.

Další povinná knihovna skutečného grafu je libmthread (před libc,
vedle libsys). Pokus o skutečný NBMake překlad archivu odhalil dvě
překážky: hostitelský GCC hlásí při přísné kontrole prototypů zděděnou
deklaraci makecontext v ucontext.h pro obě architektury; pro amd64 navíc
došlo na explicitní chybu Unsupported platform v mthread_thread_init
a mthread_thread_reset. Diagnostiky nebyly potlačeny. Před plným
sestavením zbývá dokončit nativní správu kontextu vláken a systémové
rozhraní a provést samostatnou kvalifikaci. Chování i386 se nezměnilo.

### Spojený kvalifikační SDK

Nativní a hostitelské testy archivů nyní ve stejném dočasném sestavení
vyrobí CSU objekty, instalované veřejné hlavičky a ověřené komponenty
knihoven. Pro každou architekturu spojí osm startovacích objektů,
osm oddělených komponentových/runtime archivů a objekt pro
zaokrouhlování s instalovanými hlavičkami. Celý celek fyzicky přesune
a porovná obsah souborů i symbolické odkazy se vstupy. Žádný archiv
se nepřejmenovává na libc.a; klient nepoužívá fallback hlaviček ze
zdrojového stromu.

Typovaný běžný klient se nejprve relokovatelně propojí s komponentami
bez nevyřešených systémových importů. Druhé relokovatelné linkování
přidá skutečné startovací objekty v produkčním pořadí a ověří
startovací symboly, Minix identifikační note i vyřešení main.
Nezbytné nevyřešené odkazy _libc_init, _exit, exit a atexit
zůstávají viditelné. Další odkazy na linkerové symboly a volitelné
weak symboly nejsou počtem chybějících systémových volání.

Čerstvý lokální cyklus NBMake prošel 32 původních kontrol archivů
a šest nových kontrol CSU, instalace hlaviček a společného SDK.
Nativní Clang ověřujeme zvlášť. Jde o propojení skutečných
komponent, nikoli celou libc, kompletní nativní userland nebo boot.

### Integrita archivů a závislost libmthread

Další povinná knihovna odhalila dvě odlišné chyby sestavení. Skutečná
implementace MINIX libc deklaruje callback makecontext jako
`void (*)(void)`, zděděná veřejná hlavička ucontext.h však používala
neurčený seznam parametrů. Hlavička nyní pro MINIX odpovídá skutečné
definici, mimo MINIX zůstává původní deklarace. Implementace kontextu
ani zásobníku se nezměnila.

Po opravě produkční cíl i386 libmthread přeložil jedenáct objektů,
ale první hostitelský pokus vrátil úspěch s osmibajtovým prázdným
archivem: chyběl lorder a GNU tsort nezná BSD volbu -q. Původní
recept schoval selhání nástrojů do substituce příkazu. Recept MINIXu
nyní kontroluje úspěch lorder, úplný seznam uspořádaných objektů
před archivací a skutečný obsah archivu před přesunem do finální
cesty. lorder zachovává selhání vlastních nástrojů.
U produkčního toolchainu je nenulový status tsort chyba; pouze
v hostitelské variantě je status 1 tolerován s výslovnou diagnostikou,
pokud byl ověřen úplný seznam objektů (GNU tsort při cyklu vypisuje
úplné pořadí a vrací 1). Prázdný archiv při neprázdném vstupu,
chybějící nebo duplicitní objekty již nemohou projít.

Skutečný NBMake test ověřuje dvouobjektový archiv a odmítá sedm
chybných případů nástrojů, pořadí či obsahu. Produkční i386 libmthread
nyní obsahuje všech jedenáct ověřených ELF32 objektů a přísně typovaný
klient deklarace projde na obou architekturách. Čerstvá hostitelská
kvalifikace prošla i celou předchozí sadou komponent a SDK. AMD64
libmthread stále hlásí explicitní Unsupported platform při
inicializaci a resetu zásobníku vláken. Brány nebyly odstraněny,
logika kontextu se nezměnila a vlákna nebyla spuštěna. Kvalifikace
celého nativního release je samostatná.

### Produkční migrace IPC pathname a mount

Zkontrolovali jsme všech 181 sledovaných C/hlavičkových/assemblerových
souborů v adresářích libc syscall a VFS. Stávající odesílatel pathname
`_loadname` a příjemce vybírají inline cestu nebo adresu podle délky
včetně NUL. LP64 nyní ukládá alternativně všech 40 inline bajtů nebo
celou nativní adresu, bez zkrácení obou kapacit. Rozložení i386
se nemění, stále uchovává obě hodnoty.

Mount má čtyři nativní adresy a čtyři délky řetězců. Příjemce VFS
již omezuje vstupy přes PATH_MAX, LABEL_MAX a FSTYPE_MAX. Nativní
32bitová pole délek zachovávají všechny platné hodnoty; délky nad
UINT32_MAX se převádějí na nutně neplatný sentinel, nikoliv přetečením
na platnou délku či nulový požadavek bez zařízení. Produkční statická
kontrola potvrzuje, že všechny limity příjemce jsou pod sentinelem.
Stávající pořadí ověření oprávnění a zpracování zůstává stejné.
Adresy se nezkracují a ABI i386 se nemění.

Obě skutečné produkční struktury mají nyní 56 bajtů na ELF32 i ELF64.
Čisté helpery ověřují hranici pathname 40/41 bajtů, přechody mezi
reprezentacemi, 65 537 hodnot délek mount a sentinel. Skuteční i386
odesílatelé a příjemci projdou syntaktickým překladem. Úplná skutečná
AMD64 hlavička stále odmítá pět zbývajících nadlimitních struktur
(legacy 2/3/9, sysctl a lookup) a velikost celé zprávy. Neproběhlo
spuštění nativního mountu, operace souborového systému, změna oprávnění
ani běh služby AMD64. Nativní celý build a smíšené IPC nejsou hotové.

### Experiment kompaktního IPC pro AMD64

Všech 256 produkčních datových struktur má 56 B; celá zpráva 64 B a
asynchronní položka 80 B. Varianta je oddělená od experimentu 128 B
(120 B payloadu, PR #458). LOOKUP používá kontrolované omezené délky,
SYSCTL zachovává plné adresy a délky, první čtyři prvky názvu posílá přímo,
5–8 jako kopii na zásobníku synchronního volajícího a delší původním
ukazatelem. U historických typů 2, 3 a 9 nejsou v kompaktním AMD64
dostupná obecná pole sigset, m3_p1 a m9_s1–4; nepodporované použití
selže při překladu místo tichého přepsání nebo oříznutí dat. Plný původní
i386 formát beze změny. Chybějící operace vyžaduje typovanou zprávu.
Nativní IPC, boot a výkon zatím nejsou ověřeny. Při volbě 56/120 B
v konfiguraci sestavení je nutné oddělit objekty, instalaci a obrazy,
ověřit ABI a nikdy nemíchat binární soubory obou variant. i386 zachovává
56 B dat. Viz [testy migrace](TESTING.cs.md).

Experiment společného selektoru vybírá z jednoho zdrojového stromu skutečnou
konfiguraci instalovaného SDK; původní oddělené větve zůstávají dostupné.

### Společné systémové služby AMD64

Po oddělení počtu bootovacích procesů od Multiboot/kinfo a společné
hlavičky služeb od hardwarových přerušení se VFS, libfsdriver a MIB
mohou překládat bez vymyšlených architekturních deklarací. Opraven je
výpočet nativních adres argumentů při exec, lokální ukazatel fsdriver a
shoda stavových typů blokových požadavků, nativní šířka formátování dev_t
a identifikace amd64/x86_64 v MIB. Test skutečných zdrojů kontroluje
47/47 objektů i386 a 42/47 AMD64 v obou IPC profilech. Zbývá pět nativních
závislostí hlaviček stackframe, ptrace, partition, archtypes a lock.
Nejde dosud o slinkovaný a nastartovaný systém.

Další společný krok sjednotil beze změny původní MBR datové rozložení
i386/ARM a oddělil existující 77položkovou strukturu statistik UVM od
hlaviček jádra. MIB kern.c a vm.c nyní projdou skutečným překladem AMD64.
Výsledek je 44/47, zbývají coredump, VFS misc (ptrace) a MIB proc
(nativní tvar procesu). Běh služeb ještě není kvalifikován.

Další krok odstranil z VFS nepoužívanou hlavičku ptrace a opravil typy
diagnostiky zařízení/inodu. AMD64 překlad nyní pokrývá 45/47 zdrojů
v obou IPC profilech. Společný konstruktor ELF metadat používá velikost
pole podle ELF třídy; hostitelský test ověřuje velikosti a offsety nad
4 GiB. Kompletní core dump a MIB tabulka procesů stále vyžadují skutečné
nativní kernelové rozhraní uložených registrů a záznamu procesu.

Předpoklady nativních služeb nyní zahrnují 115/117 objektů libsys AMD64
a 135/135 i386 a oba objekty libexec. Zbývají skutečná kernelová metadata
SEF a VMCTL. Zavaděč ELF64 nepoužívá nepotřebnou hlavičku i386 memory
a tabulka programových hlaviček může přesáhnout sektor, původní mez pro
ELF32 zůstává.

Typované VMCTL a úzký kernelový požadavek SEF na adresu stavové tabulky
odstranily poslední dva blokátory překladu libsys. Původní ABI zůstává.
Všech 117 produkčních objektů AMD64 libsys se překládá v obou profilech;
nativní kernel, VM a provedení live-update stále potřebují procesní a
trap backend.

Nativní MIB získává skutečný společný účetní záznam kernelu se striktní
velikostí a veřejnými poli, nikoli celý interní procesní rámec. Nyní
se překládá 46/47 skutečných zdrojů služeb AMD64. Poslední VFS core dump
stále vyžaduje autentické nativní uložené registry.

AMD64 obecný rámec registrů je konkrétní 160B záznam C/assembleru:
15 GPR a pět hardwarových návratových položek. Skutečné makro save/restore
se ověřuje běžnou hostitelskou zkouškou. Hranice user-origin přerušení
bez kódu chyby se překládá; skutečný dispatcher a zkontrolovaný návrat
stále zůstávají nezapojené importy. VFS core dump se už překládá.
Celý sledovaný graf AMD64 47/47 služeb, 117/117 libsys a 2/2 libexec
je přeložitelný. Před bootem zbývá TSS/IDT, GS, obsluha všech trapů,
zkontrolovaný návrat, nativní procesní a VM backend.

Další kernelový krok definuje skutečné long-mode deskriptory, fyzický
CR3 a ukazatel na 64bitové položky stránkové tabulky, FS/GS báze a
zarovnaný FXSAVE64 včetně všech 16 XMM registrů. Skutečný společný
`struct proc` se překládá s nativními typy a genassym generuje 30
ověřených offsetů. Payload 56 B znamená záznam 784/800 B (UP/SMP),
payload 120 B 976/992 B. Tři vložené zprávy přidávají 192 B na proces,
50 112 B pro 261 slotů. Jde o změřenou velikost, nikoli benchmark IPC.
FXSAVE64/FXRSTOR64 prošly běžnou hostitelskou zkouškou, zatím nejsou
zapojeny do nativního plánovače.
