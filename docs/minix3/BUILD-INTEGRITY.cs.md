# Integrita sestavení MINIX i386

[English](BUILD-INTEGRITY.md)

Tyto společné opravy sestavení byly převzaty z vývojové větve AMD64
a aplikovány samostatně na i386. Nemění jádro, IPC, virtuální paměť,
implementaci kontextu ani běhové ABI.

## Co se mění

- Veřejná deklarace callbacku funkce MINIX `makecontext` odpovídá
  nativní definici v libc (explicitní seznam parametrů `void`).
  Původní deklarace pro systémy mimo MINIX zůstává zachována.
- Pravidlo pro statické archivy MINIX kontroluje kompletní seřazený
  seznam objektů, skutečný obsah archivu a návratové kódy nástrojů
  před zveřejněním souboru. Po neúspěšném sestavení nezůstane zdánlivě
  úspěšný archiv. Dosavadní výjimka pro návratový kód 1 hostitelského
  tsort vyžaduje úplný seznam objektů; cílové nástroje musí uspět.
- Nativní skript `lorder` zachovává návratový kód neúspěšného nástroje,
  místo aby jej přepsal úspěšným kódem úklidu.
- Skutečné seznamy zdrojů libc vybírají daemon.c, nsap_addr.c
  a imaxdiv.c právě jednou místo duplicitního výběru objektů.
  Implementace ani cílový assembler se nemění.

## Cílený regresní test

S nativním hostitelským nbmake z běžného bootstrapu MINIX toolchainu
spusťte na referenčním linuxovém sestavovacím hostu x86_64:

```sh
sh releasetools/test_i386_shared_build_integrity.sh /cesta/k/nbmake
```

Test překládá proti verzovaným hlavičkám MINIX i386 bez náhradních
systémových hlaviček hosta a s přísnou kontrolou prototypů. Vytváří
skutečné objekty ELF32 i386 a dvoučlenný statický archiv pomocí
produkčního pravidla `bsd.lib.mk`. Ověřuje pořadí závislostí,
bajtovou shodu členů, sedm případů neúspěchu nástrojů, řazení nebo
obsahu, přímé předání návratového kódu `lorder`, úplnost seznamu
při návratovém kódu 1 hostitelského tsort a duplicitní zdrojové
závislosti. Test duplicit potvrzuje, že skutečný seznam závislostí
NBMake `.ALLSRC` obsahuje každý objekt jen jednou, i když se položka
v `OBJS` opakuje.

Regrese nespouští žádný binární soubor MINIX a nevyžaduje multilib
runtime. Na linuxovém hostu prošla v sh, dash i POSIX režimu Bash.
Před opravami selhala kontrola starého prototypu a původní pravidlo
nesprávně akceptovalo neúspěšný příkaz řazení archivu. Plné CI
release i386, nativní FreeBSD 15.2-RELEASE a kvalifikace bootu a
instalace jsou samostatné kroky.

Stejná regrese vyhodnocuje skutečný seznam objektů `OBJS`
produkčních i386 Makefile libc bez její kompilace, v obou stávajících
variantách RUMPRUN. V kontrolovaném zdrojovém pohledu se běžná
varianta změnila z 1019 položek (1016 unikátních) na 1016 unikátních;
varianta RUMPRUN z 1016 položek (1014 unikátních) na 1014 unikátních.
Seřazené unikátní seznamy objektů před opravami a po nich jsou v obou
variantách bajtově totožné. Stávající rozdíl, `_errno.o`
a `malloc.o` v běžné variantě, zůstává zachován.

Stávající sestavovací úloha CI i386 spouští tuto regresi po ověření
cross-toolchainu při sestaveních bez využití hotového obrazu. Její log
zůstává spolu s ostatní diagnostikou. Nevzniká nová úloha CI.

## Kvalifikace 26. prosince 2026

[CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051)
odhalilo nekompatibilní typ callbacku ve stávajícím volání
`makecontext` v DDEKit po sestavení a instalaci libc, libsys a
libmthread. Explicitní přetypování zachovává callback, počet argumentů
i argument. Regrese nově překládá také skutečný výraz volání DDEKit
proti přísné veřejné hlavičce. Původní i opravený výraz i386 poskytly
při porovnání bez spuštění shodný strojový kód i relokační záznamy.

[CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161)
prošlo pěti kontrolami integrity i všemi 19 úlohami plného CI i386,
včetně bootu, instalace a finálního balení na commitu
`0f8d55b358e64dcc2550aaccd35cf1c3f949c4c5`.
Nativní FreeBSD 15.2-RELEASE a fyzické Eee PC vyžadují samostatnou kvalifikaci.

## Přenositelné deklarace libsys

Deklarace parseru prostředí a celočíselné odmocniny jsou nově také
v samostatné veřejné hlavičce bez závislosti na IPC. Stávající volající
i386 zahrnující `minix/sysutil.h` mají stejné rozhraní; hlavička je
uvedena ve skutečném produkčním instalačním manifestu. Hostitelský
překlad produkčním NBMake proti přesnému zdroji stable #115 potvrdil
shodný i386 strojový kód i relokace před změnou a po ní pro oba
objekty `env_parse.o` a `sqrt_approx.o`.

`sh releasetools/test_i386_libsys_helpers.sh /cesta/k/nbmake` přeloží
oba skutečné produkční objekty, ověří manifest hlaviček i objektů,
původní typované odkazy veřejného API a zachování importů původního
poskytovatele prostředí. Samotná kontrola nespouští cílový systém; plný release následně
kvalifikovalo CI #117.


Plné i386 CI #116 přeložilo a nainstalovalo release, ale checkflist
správně odmítl novou hlavičku `minix/utility_helpers.h`, která chyběla
v seznamu sady minix-comp. Hlavička je doplněna do skutečného seznamu
release a časná kontrola libsys ověřuje každou deklarovanou veřejnou
hlavičku v této sadě právě jednou. Kontrola release zůstává zapnutá.

## Produkční předpoklady terminálových knihoven

`test_x86_native_terminal_generators.sh NBMAKE STAGED_HEADERS` sestaví
skutečný hostitelský archiv kompatibility (111 unikátních členů), nbperf
(šest objektů), nbtic (tři objekty) a produkční instalační nástroj pomocí
původních Makefile NetBSD v soukromých objektových adresářích. Skutečné
generátory vytvářejí `hash.c`, `termcap_hash.c` a `compiled_terms.c`
z produkčního terminfo (nikoli systémového ncurses tic). Porovnávají se
bitově shodné tabulky pro obě architektury včetně ansi, dumb, minix a
xterm. Hostitelské textové nástroje jsou vybrány výslovně. Pro oba modely jsou nyní sestaveny celé produkční archivy terminfo (9),
curses (92) a lex (2). Ověřují se skutečné instalované veřejné hlavičky,
přesný inventář členů a jejich bajty, cílový formát ELF a typované
relokovatelné linky. U libedit se ověřuje manifest 25 objektů a šest
skutečně generovaných hlaviček; celý archiv vyžaduje nativní CI MINIX
Clang. Hostitelský GCC stále hlásí zděděné diagnostiky znaménkových
konverzí a nejsou potlačeny. Žádné cílové programy se nespouštějí.

Nativní Clang CI #37 potvrdilo archivy terminfo a curses pro ELF32,
ale překlad lex `main` selhal kvůli režimu freestanding v testu.
Test lex nyní používá hosted C jako běžný userland, ověří
`__STDC_HOSTED__ == 1` i skutečné parametry překladu a zachovává
přísnou kontrolu prototypů. Produkční zdroj lex se nemění;
je nutné nové nativní ověření.

Instalační fáze nyní pokrývá skutečné manifesty veřejných hlaviček zařízení
a terminálových knihoven (666 souborů ELF32, 610 ELF64, 18 relativních
odkazů na každou architekturu), včetně aliasu readline history.
Manifest MINIX hlaviček se ověřuje proti skutečné sadě minix-comp, včetně
utility_helpers.h, addr_types.h, clock_helpers.h a cpu_helpers.h.
CI #116 odhalilo stejnou chybějící položku na i386. Překlad setupterm
původně selhal na duplicitních definicích DIOCEJECT a FIONREAD. Zastřešující
hlavička nyní ruší dřívější definici pouze v případě, že ji následující
dosud nezahrnutá hlavička stejně nahradí. Šestnáct skutečných MINIX modelů
a šest omezených non-MINIX POSIX modelů před a po změně vykázalo shodný
úplný inventář maker i bajty konstant. Nový přísný test ověřuje osm
pořadí MINIX hlaviček na každé architektuře. Přímé hlavičky, číselné
hodnoty ani chování zařízení se nemění. Nativní přístup k terminálu,
spuštění shellu ani celý AMD64 OS nejsou kvalifikovány.

## Produkční integrace nativního shellu

Nativní Clang CI #38 potvrdilo všechny čtyři terminálové archivy pro obě
x86 architektury (terminfo 9, curses 92, lex 2, edit 25 členů na
architekturu). Další krok společného systému sestavuje skutečné
hostitelské nástroje nbyacc (14 objektů), nblex (21 objektů) z původních
NetBSD receptů pomocí ověřeného archivu kompatibility a m4.
Původní `bin/sh/Makefile` generuje pět C souborů a čtyři hlavičky;
generované soubory i manifest 31 objektů jsou pro obě architektury
bitově shodné. Nativní překlad vyžaduje všech 31 objektů na architekturu,
hosted C, správný ELF a relokovatelný link se skutečnými archivy lex,
edit a terminfo; vynechání každé knihovny musí ponechat její import
nevyřešený. Importy OS a libc zůstávají. Hostitelský GCC hlásí zděděné
diagnostiky nepoužité hodnoty čárkového výrazu v makrech builtin výstupu,
nepotlačujeme je. Hostitelská větev ověřuje generování, nikoli celý
překlad shellu. Cílový shell ani systém se nespouštějí.

## Společné terminálové formuláře a menu

Následující produkční etapa ověřuje celý libform (14 členů) a libmenu
(7 členů) pro obě x86 architektury. Skutečná instalace hlaviček NBMake
přidává form.h, menu.h a eti.h, celkem 669 souborů ELF32, 613 ELF64
a 18 relativních odkazů na architekturu. Typovaný běžný klient se
překládá pouze s instalovanými hlavičkami a relokovatelně linkuje se
skutečnými archivy form, menu, curses a terminfo. Každá ze čtyř
kontrol vynechané knihovny ponechá očekávaný nevyřešený import.
Výsledný objekt stále obsahuje skutečné importy libc a OS.
Neprovádí se přístup k terminálu ani spuštění cílového programu.

Původní sledovaná generovaná hlavička fileio.h pro curses uváděla verzi
7.0, ale skutečný shlib_version je 9.2; NBMake mohl při odděleném
sestavení přepsat zdrojový soubor. Odstraňuje se zastaralý generovaný
soubor, nikoli generátor. Oba cílové překlady musí vytvořit přesnou
hlavičku v soukromém objektovém adresáři a neměnit zdrojový strom.
Formát ukládaných dat curses používá stávající aktuální verzi knihovny.

Nativní CI #39 sestavilo skutečné generátory a ELF32 objekty shellu až
po error.o, ale eval.o odhalil chybějící tranzitivní veřejnou hlavičku
uvm/uvm_param.h ze sys/sysctl.h. Částečný sysroot nyní používá celý
skutečný instalační manifest 22 hlaviček sys/uvm a typovaný klient
zahrnuje sys/sysctl.h, bez implementace VM. Inventář nyní obsahuje
691 ELF32 a 635 ELF64 souborů a 18 odkazů na architekturu. Přísný
lokální GCC přeloží 28 z 31 objektů shellu na architekturu, včetně
eval.o. U echo, kill a printf zůstávají nepotlačené zděděné diagnostiky
čárkových výrazů. Nativní Clang vyžaduje všech 31 objektů.

Plný i386 běh [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) prošel 19/19 včetně kontroly sady hlaviček. Master a stable/ci-2026-12-26-117 jsou totožné s ověřeným commitem `d09b02788905222dfb03b734664ea35222aa2b03`. AMD64 neprohlašujeme za plně kvalifikovaný systém.

### Společná pravidla překladu diagnostického výstupu

Existující recepty jádra i386 a ARM nyní sdílejí pět pravidel pro
diagnostické vstupy (assert, stacktrace, atoi, printf a subr_prf).
Stávající volby příručního printf jsou společné s libminc. Pořadí
nestránkovaných objektů jednotlivých architektur, pravidla pro prefixy
symbolů, assembler a linker skripty zůstávají beze změny. Skutečné
dotazy NBMake srovnávají grafy jádra s původním stavem v nativním i
bitcode režimu a kontrolují pět příkazů bez překladu jádra. Skutečné
recepty libminc překládají atoi.o, printf.o a subr_prf.o pro ELF32 i
ELF64; všech šest lokálních objektů před a po úpravě bylo bitově
totožných. Kontrola zachovává skutečný import kputc a nespouští
výstup ani průchod zásobníkem. Nativní ověření kompilátorem je
samostatné; zbývající podmínky jádra a běhu AMD64 tím nejsou splněny.

### Společné účtování CPU a časovače služeb

Skutečný produkční objekt pro statistiky využití CPU potřebuje jádro
i informační služba MIB. Jeho původní deklarace mají nyní veřejnou
hlavičku nezávislou na IPC. Obal časovačů systémových služeb používá
samostatnou hlavičku s existujícími deklaracemi getticks a sys_setalarm2
a makrem sys_setalarm. Dosavadní volající přes sysutil/syslib mají
deklarace stále dostupné. Kód účetnictví a časovačů se nemění:
oba původní a upravené objekty i386 byly lokálně bitově totožné.
Skutečné NBMake překládá oba produkční objekty pro každý model x86
z instalovaných hlaviček. Klient účetnictví vyřeší čtyři skutečné
importy; klient časovačů vyřeší tři funkce libtimers a zachová
nevyřešené skutečné poskytovatele getticks, sys_setalarm2 a panic.
Žádné náhražky nevznikají. Čistě aritmetický host-ABI ELF64 test
ověřuje inicializaci, neměnnost snímku, plnou vytíženost a pokles
po nečinnosti. Staged sada obsahuje 695 ELF32 a 640 ELF64 souborů
a 18 odkazů na architekturu. Jde o kvalifikaci komponent, nikoli
nativního IPC, startu jádra nebo spuštění služeb.

### Společný recept generování offsetů libc

Dosavadní fragmenty i386 a ARM sdílejí totožný seznam šesti zdrojů a
stávající generátor offsetů konkrétní architektury. Společný recept čte
skutečný `ucontextoffsets.cf` přímo, ověřuje návratový stav a neprázdný
výstup a zveřejní pouze dokončenou hlavičku. Explicitní závislosti obsahují
zdroj generátoru, hlavičky errno/type a mcontext dané architektury včetně
základní hlavičky ARM. Lokální produkční generátor vytvořil 18 bajtově
totožných definic i386 ze skutečných staged hlaviček. NBMake potvrdilo
původní seznam zdrojů a hlaviček obou architektur. Prázdný, chybný či
chybějící vstup a selhání nástroje zachovají předchozí vyrobenou hlavičku.
Nativní Clang je nutné ověřit samostatně. Rozložení kontextu, assembler,
chování IPC ani implementace AMD64 se nemění.

Nativní CI komponent #47 odhalilo nesoulad v testu: při výběru
integrovaného assembleru předával prázdné `GENASSYM_CPPFLAGS`. Stávající
produkční `bsd.own.mk` pro překlad generátoru do textu vybírá při Clang
`-no-integrated-as`. Test nyní získá nastavení ze skutečného NBMake,
ověří obě volby GCC a Clang a použije odpovídající příznaky u původního
i upraveného příkazu. Produkční překladač ani formát generátoru se nemění.

### Společný recept generování offsetů procesů jádra

Stávající fragmenty jádra i386 a ARM sdílejí totožný generátor
offsetů procesů, zachovávají vlastní `procoffsets.cf`, spotřebitele
`klib.o`, `mpx.o`, `head.o` i původní vyřazení generátoru z LTO
při bitcode sestavení. Hlavička sleduje generátor, společné deklarace
jádra a strojové hlavičky. Přímý vstup, kontrola neprázdného výsledku
a atomické zveřejnění zabraňují zdánlivému úspěchu při vadném vstupu.
Skutečné produkční zdroje jádra i386 se staged hlavičkami dávají
15 definic u jednoproc. i čtyřprocesorové SMP konfigurace. Starý
a nový výstup jsou v každé konfiguraci bajtově totožné, skutečné
rozložení obou konfigurací se liší. Test získává produkční příznaky
NBMake včetně výjimky pro Clang; při selhání zachová platnou hlavičku
a odstraní dočasný výstup. Grafy zdrojů obou existujících architektur
jsou nezměněné. Nativní Clang vyžaduje samostatné ověření; nejde o
nové AMD64 offsety, běh jádra ani kompilaci ARM.

### Skutečné společné hlavičky IPC

Operace, obálka a stavová makra nezávislá na architektuře jsou nyní
v instalované `minix/ipc_wire.h`; čtyři původní 56bajtové payloady
s pevnou šířkou jsou v `minix/ipc_payload.h`. Stávající
`ipcconst.h` nadále poskytuje strojové a společné deklarace.
Produkční `ipc.h` zachovává historické tranzitivní trap deklarace
i386/ARM; nativní LP64 x86 C deklarace zpráv mohou použít skutečné
společné hlavičky bez vymýšlení trap ABI. Staged sada nyní obsahuje
697 ELF32 a 642 ELF64 souborů a 18 odkazů na architekturu.
Hodnoty operací, význam stavů, velikosti payloadů ani produkční
kontroly zpráv se nemění. GCC přeložilo celý skutečný produkční
header i386 a čtyři payloady pro oba modely. Skutečný produkční
header AMD64 nyní narazí přesně na sedm známých nadměrných payloadů
a kontrolu velikosti celé zprávy, nikoli na chybějící strojovou
trap hlavičku. Žádné kontroly nebyly vypnuty ani nahrazeny.
Jde o oddělení produkčního IPC rozhraní, nikoli hotový nativní
transport, migraci nadměrných payloadů, spuštění služeb či jádra.

Další kandidát nahrazuje dvě nadměrné nativní produkční struktury
pathname a mount reprezentacemi popsanými v ARCHITECTURE.cs.md.
Staged sada má 699 ELF32/644 ELF64 souborů a 18 odkazů na architekturu.
Obě skutečné produkční struktury nyní plní nezměněný limit 56 bajtů.
Úplná i386 hlavička se přeloží; úplná AMD64 hlavička odmítá přesně
pět zbývajících nadměrných payloadů a velikost celé zprávy. Ověření
nativním Clangem a celého systému je samostatné a zatím čeká.

Kompaktní experiment: všech 256/256 payloadů a úplná produkční hlavička
se přeloží pro ELF32/ELF64. Skutečný odesílatel SYSCTL pro oba modely,
hostitelský synchronní test délek 0–9 a plných 64bitových hodnot,
syntaktická kontrola i386 VFS/MIB. Nepodporované obecné aliasy AMD64
musí selhat při překladu. Nativní provoz a výkon zůstávají neověřeny.

### Volba experimentálního IPC pro AMD64

```sh
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=56 ipc-profile
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=120 ipc-profile
```

Velikost celé zprávy bude 64/128 B, asynchronní položky 80/144 B.
i386/ARM zůstávají na 56 B užitečných dat. Volba `ipc-profile` je kontrola
bez sestavení; nezakládá adresáře a nezruší dosavadní blokaci nehotového
nativního AMD64 portu.

```sh
sh build.sh -m amd64 -V MINIX_IPC_PAYLOAD=120 \
    -O /build/minix/obj.ipc120 -D /build/minix/dest.ipc120 \
    -R /build/minix/release.ipc120 ipc-profile
```

Objekty, instalační strom i release musí být oddělené. Kontrola odmítne
překrývající se, neprázdné neoznačené nebo jinak označené adresáře. Instalované
SDK obsahuje jedinou vybranou hlavičku `ipc_abi_config.h`, překladač odmítne
nesoulad architektury nebo zvolené velikosti a NBMake nepřepíše jiné SDK.
Sjednocená větev je experimentální; obě původní varianty zůstávají oddělené,
dokud nebudou ověřeny nativní boot, IPC a reálný výkon.

Kontrola reálných objektů VFS/libfsdriver/MIB: 47/47 i386, 42/47 AMD64
v obou profilech IPC; pět konkrétních nativních strojových hlaviček schází.
Sady SDK mají 702 ELF32 a 647 ELF64 souborů + 18 odkazů. Nejde o spuštění
služeb ani nativní boot. Hostitelská kontrola skutečného helperu offsetu
argumentů i lokálního ukazatele FS je bez běhu cílového systému.

Společná MBR a UVM statistická hlavička zachovávají přesné původní
deklarace. SDK nově 704 ELF32/650 ELF64 souborů + 18 odkazů, úspěšně
44/47 AMD64 objektů. Zbývající tři nativní závislosti test uvádí výslovně.

VFS misc nyní projde bez nepotřebné hlavičky ptrace pro obě třídy.
Test vyžaduje 47/47 ELF32 a 45/47 ELF64 objektů; dvě zbývající výjimky
jsou nativní registry a tabulka procesů. Konstruktor ELF metadat se
překládá proti oběma SDK; hostitelská ELF64 zkouška ověřuje velikosti a
offsety nad 4 GiB, nikoliv vytváření nativního core souboru.

Skutečný produkční graf NBMake libsys s PCI, coverage, live-update a
system-debug se nyní překládá 135/135 ELF32 a 115/117 ELF64 objektů
v obou IPC profilech. Společný buffer boot parametrů má původních 1024 B.
Zbývá nativní záznam oprávnění procesu (sef_st) a rozhraní VMCTL.
SDK má 705 ELF32 / 651 ELF64 hlaviček a 18 odkazů.

Překládají se oba skutečné objekty libexec. ELF64 loader kontroluje
skutečný rozsah tabulky, třídu, stroj a rozsahy souboru; zachovává
nativní velikost zbytku mapovaného segmentu. Hostitelská zkouška použije
tabulku nad 512 B, velikost nad 4 GiB a callbacky bez skutečné alokace,
mapování nebo spuštění cílového programu. Nejde o kvalifikaci bootu.

VMCTL používá tři typované nativní záznamy po 56 B i v 128B obálce.
Společný kernelový producent a skutečný libsys klient zachovávají celé
adresy, délky, fyzický kořen a celočíselný endpoint. Původní ABI
i386/ARM je zachováno. SEF AMD64 získává z existujícího kernelového
GETINFO pouze skutečnou adresu tabulky stavu, nikoli celý strojově
závislý záznam. Opaque adresa odpovídá nativní šířce. Nyní se překládá
135/135 i386 a 117/117 AMD64 objektů libsys v obou IPC profilech;
zkoušky skutečných klientů a společného kodéru pracují s metadaty nad
4 GiB bez běhu nativního jádra, mapování či live-update.

Nativní MIB používá skutečný užší účetní záznam procesu přes GETINFO.
Společný kernelový exportér kopíruje skutečný stav, endpointy, čítače,
jméno a výsledek blocked-on, bez registrů, stránek či kernelových
ukazatelů. Požadavek kontroluje přesnou velikost a používá původní
kopírovací cestu; klasické GET_PROCTAB na i386 se nemění. Překládá se
skutečný exportér s existujícím kernelovým typem i386 a nativní klient
ověřuje plné čítače, endpointy, záznamy a chyby. Graf služeb je 47/47
ELF32 a 46/47 ELF64 v obou IPC profilech, SDK 707/653 + 18 odkazů.
Zbývá core dump a autentický nativní rámec registrů; boot ještě ne.

Poslední skutečný zdroj VFS core dump se překládá proti autentickému
rámci uložených GPR. Zápis ověřuje získání registrů před výstupem,
inicializuje poznámky, kontroluje ELF offsety a virtuální rozsahy
bez přetečení a nulami zachovává díry v souboru. Hostitelská zkouška
ověří metadata nad 4 GiB a skutečné makro push/pop i pět hardwarových
položek 160B rámce. Privilegovaný vstup se pouze překládá, nespouští.
V obou IPC profilech se nyní překládá všech 166 sledovaných AMD64
zdrojů (47 služeb, 117 libsys, 2 libexec), i386 184/184. SDK 707/654
+18 odkazů. Core soubor, nativní návrat a kompletní boot zatím nejsou
kvalifikované.

Překlad skutečného nativního společného kernelového procesu a exportéru
snapshotu používá reálné AMD64 typy registrů, adresního prostoru a FPU.
Genassym generuje 30 ověřených offsetů pro UP/SMP v obou IPC SDK bez
spouštění cílového programu. Skutečné FXSAVE64/FXRSTOR64 se překládají
a hostitelský test ověřuje běžný stav i prioritu endpointu procesu.
SDK 707/656 +18 odkazů. Link nativního jádra, TSS/IDT, XSAVE, plánovač,
přepínání stránek, IPC dispatch a boot ještě nejsou kvalifikované.

Nativní Clang #56 odhalil chybu původního clock_time.c: porovnání
32bitové frekvence s mezí z 64bitového LONG_MAX bylo vždy pravdivé a
následný součin mohl přetéct. LP64 nyní rozšiřuje před násobením,
zachovává 25us zaokrouhlení a celý rozsah uint32_t. Původní i386
výpočet zůstává. Zkouška používá skutečnou funkci i krajní frekvence.
Před nákladným sestavením cílového Clangu běží navíc rychlý překlad
skutečného grafu libsys systémovým Clangem 19 nad instalovaným SDK.
Běh #57 narazil na záměrnou kontrolu LLVM 3.x v llvm_gcov.c. Pouze
tento zdroj se vynechá v předběžné kontrole moderním Clangem
(134/135 ELF32, 116/117 ELF64); jeho ochrana zůstává beze změny.
Původní přísná nativní kvalifikace všech 135/135 a 117/117 objektů
včetně llvm_gcov.c zůstává povinná.


Další nativní krok vytváří skutečnou sedmipoložkovou GDT s kernelovými
a uživatelskými selektory, 16B deskriptorem TSS, 104B long-mode TSS
s RSP0 a volitelnými IST zásobníky a 16B přerušovací/trap bránou.
I/O mapa leží mimo limit TSS. Před zápisem se ověřují kanonické
čtyřúrovňové adresy, zarovnání zásobníku, typ, privilegia a rozsahy.
Hostitelský test přesných bajtů a zachování výstupu při chybě běží
pro oba IPC profily. Jde o samostatný krok mimo existující ring-0
bootstrap GDT/IDT smoke; nenahrává zatím tabulky, nespouští ring-3
přerušení ani úplný boot MINIXu.


Nativní primitiva aktivace a zpětného čtení tabulek nyní překládají
skutečné instrukce LGDT, obnovu CS/DS/SS, LTR, LIDT, SGDT, SIDT a STR.
Aktivace odmítne volání mimo ring 0 nebo s povolenými přerušeními.
Kontrola rámce využívá reálné struct proc a stackframe: adresu rámce
vlastněného jádrem, slot a generaci endpointu, běžící stav, nativní
uživatelské CS/SS, povolené RFLAGS, kanonické dolní RIP/RSP/FS/GS
a základní čtyřúrovňový formát CR3. Oba IPC profily ověřují
neprivilegované kontroly, privilegovaný objekt pouze překládají a
disassemblují; nikdy není slinkován do hostitelského testu. Skutečné
mapování a vlastnictví tabulek/zásobníků, CPU-local zámky plánovače,
přesná CPUID šířka adres, práva uživatelských stránek, GS a zpracování
IRET chyb čekají na integraci jádra. Nejde o aktivní dispatch ani boot.


Nativní Clang #58 prošel moderní předkontrolou, ale jeho starý
integrovaný assembler nezná zápisy FXSAVE64/FXRSTOR64. Zachováváme
přesné instrukce s prefixem REX.W a existujícím operandem (%rdi);
64bitový formát adres v FPU se nemění. Hostitelská i nativní zkouška
samostatně extrahuje a porovná všech deset strojových bajtů včetně
dvou RET, běžný hostitelský FPU round trip zůstává povinný.
Nejde o výměnu cílového překladače ani aktivaci FPU v plánovači.


Nativní Clang #59 již přeložil přesné FPU instrukce, ale odmítl
zkrácenou inicializaci `{0}` vnořených packed deskriptorů při
přísné kontrole chybějících polí a závorek. Po kontrole parametrů nyní
běžným kernelovým memset nulujeme každý bajt lokální GDT, TSS a brány.
Rezervovaná pole zůstávají nulová a při chybě se výstup nemění;
žádné varování nebylo vypnuto.

### Produkční index oblastí VM

Skutečný zdrojový graf VM již obsahuje regionavl.c. Tato překladová
jednotka nyní zahrnuje běžnou konfiguraci VM a strukturu oblasti namísto
zbytečného přebírání dosud nepřenesených architekturních deklarací
stránkování z proto.h. Dosavadní volitelná větev MEMPROTECT stále
zahrnuje proto.h kvůli deklaracím uzamčení slab objektů. Sdílený AVL
algoritmus, klíč vir_bytes i struktura region_t se nemění; běžný
assembler i386 před a po změně byl bajtově totožný. Skutečné objekty
ELF32/ELF64 exportují 16 stejných funkcí bez nevyřešených závislostí
v obou konfiguracích IPC.

Hostitelský LP64 test používá skutečné objekty oblastí a linkuje
produkční regionavl.o. Ověřuje vkládání, duplicity, hledání nejbližší
adresy, náhradu, iteraci oběma směry a odebírání i pro adresy nad 4 GiB
se stejnou spodní 32bitovou částí. Jednorázová kopie, v níž se pouze
komparátor záměrně zúží na uint32_t, musí stejným testem selhat.
Nativní kvalifikace překládá obě architektury, spouští se jen
neprivilegovaný hostitelský model. Skutečný VM server zatím není
slinkován: stále potřebuje nativní čtyřúrovňové stránkování, start VM
a mapování služeb jádra. Aktuální SDK po přidání samostatné hlavičky
AMD64 descriptor.h obsahuje 707/657 souborů a 18 odkazů na model.

### Výslovný výběr architekturního backendu stránkování VM

Stávající tělo pagetable.c (1519 řádků) je beze změny stejného Git blobu
přesunuto do arch/legacy, odkud je vybíráno pouze pro i386 a earm.
Dosavadní 32bitová deklarace pt_t je tam zachována a vybírá se přes
architekturní pt_storage.h. AMD64 vybírá jen vlastní
arch/x86_64/pagetable.c a pt_storage.h, nemůže tedy omylem použít
původní backend. Brána build.sh výslovně uvádí obě chybějící nativní
cesty i strojovou hlavičku VM vedle hlavičky stránkování.

Skutečné dotazy NBMake pro i386, earm a AMD64 zachovávají celé
uspořádání SRCS, OBJS, CPPFLAGS, knihoven/závislostí a linkerových
příznaků. Suchý běh příkazu překladu vybere skutečný legacy zdroj na
i386/earm; stejný cíl na AMD64 selže s přesnou chybějící nativní cestou.
Assembler skutečného i386 pagetable.c před a po přesunu je totožný po
normalizaci pouze zdrojové cesty v diagnostickém __FILE__. Původní
zdroj i datová reprezentace zůstávají beze změny.
Toto oddělení **neimplementuje** nativní čtyřúrovňový backend.

### Nativní čtyřúrovňové konstrukční jádro VM

Skutečný zdrojový graf služby VM pro AMD64 nyní obsahuje
`arch/x86_64/pt64_core.c`; i386 a ARM zachovávají legacy backend
bez tohoto objektu. Nové jádro přijímá již vlastněný prázdný kořen
a explicitní alokátor, vyhledávání a uvolňování vlastněných stránek
tabulek. Implementuje mapování, vyhledávání, ochranu a odmapování
kanonických 4 KiB stránek plné nativní adresní šířky včetně fyzických
adres nad 4 GiB. Chybějící tabulky nejprve vytvoří mimo existující
strom a při chybě je vrátí bez změny existujících mapování.
Odmapování odpojí a uvolní prázdné mezistupně; změna ochrany zachovává
fyzický rámec i accessed/dirty bity. Uživatelské listy jsou pouze
v dolní polovině, nelze mapovat uživatelskou global stránku, W+X
ani vlastněný rámec tabulky jako datovou stránku. Nadřazená položka
může ponechat U/S při změně listu na supervisor-only; list přístup
uživatelskému režimu zakazuje.

Skutečný hostitelský test stejného zdroje s AddressSanitizerem a
UndefinedBehaviorSanitizerem pokrývá selhání alokací, sdílené
mezistupně, vysoké adresy, chybné položky a deterministický model
1024 operací, při každé kontroluje 64 pozic. Dvě samostatné záporné
mutace (zúžení adres na 32 bitů a vynechání rollbacku) musí test
odmítnout. Staged host-model ELF64 objekt má přesně pět symbolů
a žádné nevyřešené závislosti; nativní kvalifikace jej zahrnuje
v obou velikostech IPC payloadu.

Jde pouze o neaktivní, zvenku serializované tabulky. Volající musí
zajistit oprávnění k datovým rámcům, skutečně nové rámce tabulek
a životní cyklus CR3/TLB. Schází produkční `pagetable.c`,
`pt_storage.h`, strojové VM rozhraní, kernel VMCTL a napojení
SMP shootdown. Tyto testy nejsou důkazem běžící produkční služby VM,
fyzického hardwaru, SMP ani úplného bootu AMD64.

### Sestavení společných produkčních objektů VM

AMD64 má vlastní geometrii stránkování, logické příznaky a čtyřúrovňové
uložení kořene. Rozhraní kernel/VM používá normalizované 64bitové záznamy,
nikoli přetypování binární struktury Multiboot. Nativní VM odmítá
překrývající se, nulové a nadlimitní rozsahy i nadměrný počet záznamů
před vstupem do dosavadního 4GiB bitmapového alokátoru. Modulové rozsahy
jsou polootevřené. Posun zásobníku boot procesu využívá plnou šířku adresy.
Všech 25 společných produkčních zdrojů VM se sestavilo jako ELF32 a ELF64
pro profily IPC 56 a 120 bajtů v hostitelském modelu. Stejnou kontrolu
spouští nativní toolchain. Aktivní stránkovací backend, plnění záznamů
kernelem, TLB, práva spouštění a úplné linkování či spuštění služby
zatím nejsou kvalifikovány. Plný AMD64 build zůstává chráněný.

### Nativní neaktivní backend rozsahů VM

Přesný kandidát #482 `28af1b02f264b070201f6c955d7cb694b908c9ee`
prošel nativním [CI #63](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52044400490):
25 společných produkčních objektů VM jako ELF32 a ELF64 v obou IPC
profilech a oba přemístěné SDK. Přesná velikost inventáře AMD64 je
659 hlaviček; předchozí selhání bylo způsobeno starým očekáváním 657.

Nativní čtyřúrovňové jádro stránkování nyní provádí mapování souvislého
rozsahu, explicitní nahrazení, změnu práv, odmapování a kontrolu práv.
Operace mapování má vlastní záznamy pro návrat změn a nově alokované
tabulky, ověřuje celý rozsah a při selhání obnovuje původní slova
tabulek i vlastnictví stránek. Překontrolovány jsou změny přes hranice
2 MiB, 1 GiB a 512 GiB a návrat změn více podstromů. A/D příznaky
se při zachování rámce ponechávají, při změně rámce resetují.

Ve skutečném build grafu VM je i nativní adaptér logických příznaků.
Podporuje přípravu neaktivního kořene, explicitní příznaky včetně
spustitelnosti, ověření COW, změnu práv a odmapování. Uzavřený kořen
nelze tímto rozhraním mutovat; nejde o aktivaci CR3. Uvolnění samotných
datových rámců, plnění spustitelných regionů loaderem, kernel VMCTL,
životní cyklus TLB/SMP a úplné napojení služby stále nejsou hotovy.
Lokálně prošlo 13 skupin ASan/UBSan a čtyři samostatné negativní kontroly;
hostitelský model v obou IPC profilech skutečně přeložil a prolinkoval
adaptér bez nevyřešených importů a ověřil jeho chování.

### Nativní adaptér zdroje boot modulu

Skutečná obsluha zavádění procesů VM nyní ověřuje celý neměnný fyzický
rozsah modulu i každou požadovanou část souboru před voláním
`sys_physcopy`. Dříve se vždy četla 4 KiB hlavička i krátkého modulu
a výpočet offsetů spoléhal na assert, který nemusel zabránit přetečení.
Pro i386 i amd64 se nyní čtou jen dostupné bajty hlavičky, ověřuje se
reprezentovatelnost délky souboru pro libexec a odmítá se čtení mimo
modul nebo přetečení fyzické adresy. Nativní adaptér
`pt64_vm_load_boot_module` předává přesně omezené fyzické čtení do
produkčního neaktivního ELF64 loaderu a konstruktoru počátečního rámce,
s argv0 z boot záznamu jádra a samostatnými vlastněnými RX/RO/RW/NX
stránkami obsahu.

Hostitelské testy překládají oba datové modely s přísnými varováními a
ověřují hranici modulu, zkrácenou hlavičku, záporné i velké offsety,
přetečení fyzické adresy nebo délky souboru a zdroj nad 4 GiB. Testy
skutečného loaderu pokrývají krátké/neplatné hlavičky, prázdné nebo
neukončené jméno, chybu čtení před alokací i během kopírování obsahu,
vrácení změn, argv0 v počátečním rámci a uzavřený strom. V obou IPC
profilech 56 a 120 bajtů se překládá 25 skutečných společných objektů
VM pro každý cíl, včetně `main.c`. Jde o hostitelské kontroly se
sestavenými cílovými hlavičkami. Adaptér neaktivuje CR3 ani nespouští
službu; zbývá celý nativní životní cyklus tabulek, důvěryhodná aktivace
a spuštění VM/RS.

### Nativní počáteční uživatelský zásobník

Původní stavba zásobníku ukládala virtuální adresu do `int` a pro
argc rezervovala `sizeof(int)`, přestože zapisovala celé ukazatelové
slovo. Na AMD64 tím zkracovala adresy nad 4 GiB a posouvala začátek
argv/aux o čtyři bajty. Nativní rozhraní nyní používá `vir_bytes`,
ukazatelovou šířku argc, odpovídající ps_strings a 16bajtové zarovnání.
i386 drží původní int ABI i rozložení; skutečný optimalizovaný ELF32
`.text` modulu stack_utils je v lokálním modelu bitově shodný.
Skutečný ELF64 hostitelský test ověřil vysokou adresu, argv/envp,
nulované pomocné vektory, ps_strings a hranice; dvě negativní
mutace byly odmítnuty. ELF32 fixture se prolinkovala bez nevyřešených
importů, běh na hostu není předpokladem. Nativní CI a plný boot čekají.
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
prošlo všemi 19 úlohami na `d09b02788905222dfb03b734664ea35222aa2b03`.
Skutečný log sestavení potvrzuje obě kontroly pomocných funkcí libsys
a všech pět sdílených kontrol integrity před release. Finální acceptance
i balení prošly. Jde o současný bod i386 stable/master; nativní FreeBSD
a fyzický hardware vyžadují samostatnou kvalifikaci.

## Společná kontrola překladu veřejné hlavičky ioctl

Nativní x86 CI #38 ověřilo všech osm zděděných pořadí hlaviček pro obě
architektury. i386 nyní používá stejný generátor případů v existující
kontrole zdrojových hlaviček. Zastřešující hlavička ruší předchozí makro
pouze tehdy, když jej následující dosud nezahrnutá hlavička stejně
nahradí. Původní i386 verze selhala na duplicitách DIOCEJECT a FIONREAD;
po společné opravě všech osm pořadí projde se zachováním původních
výsledných hodnot požadavků. Neprovádí se žádná operace se zařízením.

## Kandidát: vstupy linkování jádra/služeb a generovaná verze curses

Produkční závislosti linkování jádra i386 nově zahrnují libtimers, libexec
a skutečný linkerový skript. VFS má závislost na libmthread. Před opravou
mohl inkrementální build použít zastaralý výsledek linkování po změně některého
z těchto vstupů. Pořadí linkování a zdroje spustitelných programů se nemění.
NBMake vyhodnotil skutečné manifesty jádra a všech jedenácti služeb i386
s přesnými pravidly masteru a architekturními fragmenty. Původní graf VFS byl
odmítnut a opravené grafy prošly.

Sledovaná historická hlavička `lib/libcurses/fileio.h` uváděla verzi
serializace 7.0, ačkoli skutečný `shlib_version` a generátor dávají 9.2.
Odstranění zastaralého generovaného souboru umožňuje genfileioh.awk vytvořit
hlavičku ze skutečné verze v odděleném objektovém adresáři. Cílená regrese
porovnává produkční cíl NBMake s nezávislým výstupem generátoru při prvním
i opakovaném sestavení; curses nespouští. **Kompatibilita:** serializovaná
okna vytvořená se starou hlavičkou 7.0 může opravená implementace getwin
odmítnout. Tyto artefakty nelze považovat za přenositelné mezi verzemi;
podle potřeby je vytvořte znovu.

Oba cílené testy prošly s sh, dash i bash nad přesnými vstupy sestavení.
Kompletní i386 CI a ověření na reálném hardwaru tohoto kandidáta teprve
čekají. Master zůstává dříve kvalifikovanou stabilní verzí.

## Předchozí společný kandidát pro kvalifikaci i386

Tři připravené změny pořadí ioctl hlaviček, aktuální dokumentace
#117, linkování služeb/jádra a generování curses jsou spojeny
nad přesným stabilním stromem #117. Navíc jsou přenesena společná
pravidla generování diagnostických hlaviček jádra, ověřená ve
vývojové větvi AMD64 bez jejích změn runtime či veřejného ABI.
Výstupy původních a nových generátorů na skutečných 270 i386 C
vstupech jsou bitově shodné (114 errno, 374 typů zpráv, 39 polí).
Produkční fixture NBMake ověřuje rekurzivní přidání/odstranění
vstupů a zachování výstupu při selhání; prošla pod sh, dash i bash.
Lokálně prošel i společný test libsys/hlaviček, osm pořadí ioctl,
graf link závislostí jádra a 11 služeb a generování curses. Plné
i386 CI zatím čeká; master nadále obsahuje stabilní #117.

Předběžná kontrola VirtIO nyní porovnává skutečný Makefile a přesně
11 produkčních společných zdrojů. Odmítá chybějící položku manifestu,
chybějící či neočekávaný zdroj a selhání readelf i při výstupu, který
vypadá správně. Překlad i386 nemá fallback na hostitelské libc hlavičky.
Lokálně prošlo všech 22 objektů ELF32 i386 a host-model ELF64; nejde o
nativní test ovladačů AMD64. Využívá se existující CI úloha.

### Vlastněná rezervace tabulek nativního AMD64

Graf nativního VM již obsahuje `pt64_vm_arena.c`, skutečný alokátor
jediného kořene v souvislé rezervované fyzické oblasti tabulek s privátním
mapováním RW/NX alokátoru. Kořen i podřízené tabulky se nulují při
alokaci a odpojení. Celá rezervace včetně dosud nealokovaných stránek
tabulek je vyloučena z mapování dat procesů. Kořen lze uvolnit jen při
neaktivitě a po vyprázdnění; zapečetěný kořen zůstává zachován.
Skutečný zavaděč modulů ELF64 používá tento alokátor v testu včetně
úplného odpojení a uvolnění datových stránek, nikoli náhradní zavaděč.

Oba profily IPC payloadu 56 a 120 bajtů ověřují sestavení objektů
ELF64 s připravenými hlavičkami a běh produkčního kódu na hostiteli.
NBMake kontroluje oddělení zdrojů nativního VM a původního i386.
Fyzický alokátor musí ještě poskytnout skutečnou rezervaci a její
privátní mapování; živé mapování jádra, přepnutí CR3/VMCTL a
synchronizace životnosti TLB zde nejsou dokončeny. Nejde o důkaz
spuštění nativní služby ani plného bootu AMD64.

### Rezervace nativních tabulek ve fyzickém alokátoru VM

Graf nativního VM obsahuje `pt64_vm_reservation.c`, který skutečně
alokuje a uvolňuje souvislé fyzické stránky přes `alloc_mem()` a
`free_mem()`. Poskytovatel privátního mapování musí před uvolněním
odstranit všechny uložené překlady adres. Při chybě vytvoření mapování
se rezervace vrátí; při chybě odpojení zůstane rezervace zachována pro
další pokus. Neprázdný nebo zapečetěný kořen nelze uvolnit.

Test skutečného alokátoru odhalil chybu migrace LP64: výsledek
vyhledávání ve fyzické bitmapě vracel bezpříznakový sentinel
`NO_MEM` přes znaménkový `int`. Při rozšíření na 64 bitů vznikla
jiná hodnota a náhradní úplné vyhledávání se neprovedlo ani při
dostatku volné paměti. Výsledky hledání i indexy stránek nyní
používají `phys_clicks`. Samostatný test alokátoru reprodukuje
původní selhání třetí alokace a ověřuje opravené vyhledávání.
Testy ELF32 a ELF64 se linkují; lokální běh ELF32 je výslovně
přeskočen, pokud samostatná kontrola hostitele/emulátoru neprojde.

Regrese skutečné fyzické bitmapy a rezervace běží s oběma profily
IPC payloadu 56 a 120 bajtů. Aktivní VM musí ještě poskytnout
privátní mapování RW/NX a správnou životnost TLB. Testovací mapování
je izolovaná paměť hostitele, nikoli živý ovladač MMU. Nejde o důkaz
aktivace VMCTL ani úplného bootu AMD64.

### Přijetí nativního adresního prostoru jádrem a IPC fork

Skutečný graf objektů AMD64 jádra nyní vybírá nativní překlad kořene,
architekturní implementaci VMCTL, primitivum CR3 a existující nativní
zdroje procesů a platformy. Plné linkování jádra je výslovně
zablokované; lze vyhodnotit pouze graf jednotlivých objektů.
Nativní vstup, rozložení linkeru a aktivní MMU ještě chybějí.

Jádro již může přijmout vlastní souvislou rezervaci tabulek
připnutou v paměti zastavené počáteční služby. Kontrola prochází
skutečné čtyřúrovňové tabulky s omezenou bitmapou navštívených:
každá tabulka je vlastněná a jedinečná, každý list odpovídá úplnému
důvěryhodnému manifestu, fyzické i virtuální rozsahy se nepřekrývají
a jsou přítomny RX a RW oblasti jádra i uživatele. Proces zůstává
blokován příznaky boot a VM. Produkční funkce jádra `vm_lookup`,
`vm_lookup_range` a `umap_virtual` používají přijatý kořen,
64bitové fyzické adresy a efektivní příznaky user/W/NX. Nekanonické
nebo fyzicky nesouvislé rozsahy odmítají. Nativní metadata kořene
zůstávají při exec a nulují se při resetu slotu či vytvoření potomka.
Původní uložení a šířka PTE i386/ARM se nemění.

Nativní VMCTL vrací plnou fyzickou adresu kořene a sestavuje požadavek
lokálního vyprázdnění TLB pouze pro aktuálně načtený přijatý kořen UP.
Existující implementace CR3 před opětovným načtením kontroluje
skutečný režim CPU a aktuální kořen. Hostitelský test nahrazuje pouze
privilegované načtení; skutečné CR3 nepřepíná. `VMCTL_SETADDRSPACE`
odmítá privátní adresu VM, dokud není k dispozici skutečné předání
vlastnictví jádru a životní cyklus aktivního mapování. SMP zde není
kvalifikováno.

Regrese skutečného SYS_FORK odhalila chybu migrace AMD64: příznaky
požadavku na offsetu 8 payloadu se četly až po zápisu 64bitové
adresy odpovědi na stejný offset. Tím se mohl ztratit požadovaný
VM inhibit nebo naopak vzniknout nevyžádaný. Jádro nyní ukládá
všechna vstupní pole před zápisem odpovědi a kontroluje slot potomka.
Původní podmínka je odmítnuta v obou směrech. ELF32 zachovává adresu
odpovědi na offsetu 4 i stávající wire ABI. Oba IPC profily sestavují
skutečné jádro a sdílený fork/exec; hostitelský běh ověřuje přijetí
kořene, překlad, chyby oprávnění a rozsahů, životnost kořene i chybu
překrývání fork. Dosud chybí aktivní poskytovatel mapování jádra pro
rezervace VM, přepnutí CR3 v dispatcheru, spuštění procesů a plné
nativní jádro/VM/release.
Společný nativní vstup VMCTL navíc odmítá volání mimo VM a odmítá
uvolnění boot inhibit, VM inhibit a mapcache, dokud není implementován
aktivní backend. Skutečné směrování volání ověřuje zastavený proces
v testu produkčního jádra; původní 32bitové větve se sestavují bez
těchto nativních podmínek.

### Počáteční nativní služba VM z bootstrap paměti jádra

Nativní graf jádra nyní vybírá `boot_vm.c` a stejné produkční
zdroje `pt64_core`, `pt64_vm_range`, `pt64_vm_arena` a
`pt64_vm_boot_image` jako VM, spolu se stejným omezeným tvůrcem
explicitního zásobníku jako libc. Druhý zavaděč ELF64 nevznikl.
Skutečný hook `arch_boot_proc` pro VM používá tuto cestu, ale
vyžaduje důvěryhodný jednorázový bootstrap kontext jádra (nikoli
zprávu VM nebo libovolný ukazatel procesu).

Kontext poskytuje živý vlastněný kořen tabulek jádra, souvislou
fyzickou rezervaci v nízké paměti s existujícím privátním mapováním,
neměnné mapování modulu VM, úplný manifest živých oblastí jádra a
oddělenou pracovní paměť. Před procházením tabulek se ověří aktuální
CR3 a režim CPU. Skutečný čtyřúrovňový graf ověřuje, že každý
rezervovaný rámec má právě jedno supervisor RW/NX mapování.
Deklarované oblasti jádra se porovnávají se skutečnými fyzickými
rámci a efektivním oprávněním aktuálního kořene. Přesná rezervace se
transakčně odebere z normalizované mapy `kinfo.memmap` při zachování
ostatních rozsahů a účtování; moduly ani chráněná paměť se neuvolňují.

Každá stránka ELF64 se kopíruje přes dočasné mapování. Před vytvořením
cílového listu odstranění skutečného bootstrap PTE vyžaduje
kontrolované opětovné načtení stejného CR3. Při chybě načtení po
odstranění se obnoví původní PTE, vrátí chyba, odpojí dříve sestavené
cílové listy a celá rezervace zůstane zachována. Zavaděč nesmí
mapovat ani uvolnit stránku, jejíž odpojení selhalo. Úspěšně
odpojené stránky i nevyužité rezervované rámce zůstávají vlastněné;
nevracejí se do alokátoru VM.

Skutečná počáteční cesta VM připraví nativní kořen, PC, SP a
`ps_strings`, ověří úplný manifest prostřednictvím jádra a nechá
příznaky boot/VM inhibit aktivní. Hostitelské testy obou IPC profilů
spouštějí tuto cestu a nahrazují pouze privilegované načtení CR3 v
izolovaném simulovaném aktuálním mapování. Samotný obraz VM neběží.
Stále chybí skutečný poskytovatel důvěryhodného kontextu před vstupem
do jádra, trvalé privátní mapování tabulek jádra při změně kořene,
nativní vstup/linker, aktivní dispatcher/předání vlastnictví VMCTL a
bezpečné uvolnění. Plné linkování jádra a aktivace služeb zůstávají
zablokované.

### Nativní vstup do AMD64 kernelu (vývoj)

Nativní graf objektů nyní obsahuje `amd64_native_kernel_entry` a
`amd64_kernel_pre_entry`. Soukromé verzované předávací rozhraní obsahuje
normalizovanou mapu firmwaru, přesné pořadí a rozsahy modulů služeb, vlastněnou
oblast aktivních tabulek, manifest mapování kernelu a návrh rezervace a aliasu
pro první VM. Nejde o strukturu Multiboot ani o vstup z uživatelského prostoru.
Budoucí nativní zavaděč musí po ukončení služeb firmwaru předat tyto důvěryhodné
již mapované objekty; samostatný monitorovací payload QEMU jím není.

Skutečný vstup ověří zarovnání zásobníku SysV, příznaky přerušení a směru,
a zavolá přípravu inicializace. Ta kontroluje omezené záznamy, vyloučení
obsazené fyzické paměti, aktuální CR3, konkrétní mapování kernelu, trvalý stav a
zásobník alespoň 64 KiB, identitu modulu podle skutečného pořadí služby VM a
alias první VM. Normalizuje volnou mapu `kinfo`, zapíše parametry AMD64 bez
opakovaných klíčů a jednorázově nastaví kontext VM před voláním skutečného
`kmain`. Neměnný předávací záznam je oddělen od zapisovatelného stavu kernelu.
Plánovač vyloučí všechny deklarované obsazené rozsahy a aktivní kořenové tabulky;
`arch_boot_proc` poté rezervuje a načte nativní obraz VM.

`test_x86_initial_vm_boot.sh` kontroluje oba profily IPC včetně chybných verzí
rozhraní, zásobníku/příznaků, oprávnění a fyzického aliasu modulu, duplicitních
parametrů, obsazené rezervace a opakovaného vstupu. Hostitelská zkouška nahrazuje
pouze privilegovaný přístup CR3, vykonává skutečnou přípravu vstupu, plánovač,
zavaděč ELF64 a `arch_boot_proc`; zábrany plánování zůstávají aktivní.
`test_amd64_kernel_core.sh` relokačně spojuje skutečný `kmain` a vstupní symboly.
Úplné linkování je stále zakázáno. Zbývá implementovat předání z firmwarového
zavaděče, linker rozložení kernelu, trvalé mapování tabulek mezi změnami CR3
a aktivní propojení plánovače a VMCTL. Nejde o potvrzený fyzický boot ani spuštění
první uživatelské služby.

### Nativní zavaděč firmwaru a rozložení AMD64 kernelu (vývoj)

Linker skript AMD64 definuje adresní okno kernelu od
`0xffffffff80000000`, samostatné stránkově zarovnané segmenty RX, R a RW
PT_LOAD a skutečný vstupní symbol kernelu. Graf používá paměťový model
kernelu, zakazuje red zone, PIC/PIE a SIMD v jeho kódu a vyžaduje 4KiB
zarovnání segmentů. Úplné linkování kernelu zůstává uzavřeno.

Producent nativního zavaděče je oddělený od i386 EFI Multiboot a
samostatného diagnostického payloadu EFI. `native_loader.c` kontroluje
slinkovaný ELF64 (rozsahy, oprávnění a vstup segmentů, bez překryvu stránek
nebo zapisovatelného spustitelného segmentu), kopíruje skutečná data do
vlastněné alokace a nuluje BSS a výplň stránek. Vytváří soukromý čtyřúrovňový
kořen tabulek pouze s deklarovanými mapováními kernelu včetně vlastního
RW/NX aliasu tabulek, aliasů modulu a handoffu pouze pro čtení a jedinečného
návrhu prvotní alokace VM z normalizované konvenční paměti. Kontrolují se
rozsahy a fyzické překryvy všech EFI deskriptorů; kernel, moduly, tabulky,
stack, trvalý stav a přechodový kód musí být v odpovídajících typech
paměti vlastněné zavaděčem. Prvotní VM je konvenční paměť, nikoli uvolněná
firmwarová alokace; rezervuje ji až kernel po ukončení služeb firmwaru.
Výsledkem je skutečný verzovaný handoff pro `amd64_kernel_pre_entry`.

`native_efi_finish.c` implementuje skutečnou omezenou sekvenci GetMemoryMap /
ExitBootServices pro volajícího, který již načetl soubory a alokoval stránky.
Mezi získáním mapy a ukončením nedochází k dalším alokacím či voláním
protokolů; nesprávný klíč mapy má omezené opakování a po prvním pokusu
neopravitelná chyba zastaví běh. `native_transfer.S` přepíná ověřený
čtyřúrovňový kořen s NX a ochranou zápisu kernelu, nastaví trvalý zásobník
a volá nativní vstup. Přechodový kód musí být 1:1 mapován v obou kořenech.
Tyto hranice jsou kompilovány a relokačně slinkovány, **nikoli spuštěny
v hostitelském kvalifikačním modelu**.

`test_x86_native_loader.sh` je součástí kvalifikace služeb pro oba profily
IPC. Vytváří samostatný běžný zkušební ELF64 obraz skutečným linker skriptem
kernelu, kontroluje tři PT_LOAD segmenty, zkopírovaná data/BSS a chybné
segmenty, vlastnictví EFI paměti, překryvy a aliasy. Testovací rozhraní EFI
ověřuje odmítnutí chyb před ExitBootServices. Hostitelská zkouška použije
skutečné tabulky a handoff, nativní pre-entry a `arch_boot_proc` pro stavbu
prvního VM obrazu se zachováním všech zábran plánování; nahrazuje pouze
privilegovanou operaci CR3. Nejde o provedení nativního přechodu z firmwaru,
plného kernelu ani uživatelské služby.

Pro úplnou EFI aplikaci zbývá čtení nativních souborů/modulů, alokace EFI a
zabalení plně slinkovaného kernelu. Relokační kernel-core kvalifikace má
62 nezajištěných symbolů: 18 společných libc/timers/accounting, 12 VM/IPC a
mapování/kopie a 32 CPU/kontext/platforma/diagnostika. Aktivní vlastnictví
adresních prostorů, trvalé aliasy tabulek po změně CR3, propojení obsluhy
trapů a plánovače, slinkování poskytovatelů a nativní QEMU/fyzický boot
zůstávají výslovnými podmínkami.
