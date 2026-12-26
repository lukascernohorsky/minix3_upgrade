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

## Společný kandidát pro kvalifikaci i386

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
