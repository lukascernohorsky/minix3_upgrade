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
poskytovatele prostředí. Nejde o spuštění cílového systému. Plné
ověření nového kandidáta release i386 zůstává samostatné.


Plné i386 CI #116 přeložilo a nainstalovalo release, ale checkflist
správně odmítl novou hlavičku `minix/utility_helpers.h`, která chyběla
v seznamu sady minix-comp. Hlavička je doplněna do skutečného seznamu
release a časná kontrola libsys ověřuje každou deklarovanou veřejnou
hlavičku v této sadě právě jednou. Kontrola release zůstává zapnutá.

## Společná kontrola překladu veřejné hlavičky ioctl

Nativní x86 CI #38 ověřilo všech osm zděděných pořadí hlaviček pro obě
architektury. i386 nyní používá stejný generátor případů v existující
kontrole zdrojových hlaviček. Zastřešující hlavička ruší předchozí makro
pouze tehdy, když jej následující dosud nezahrnutá hlavička stejně
nahradí. Původní i386 verze selhala na duplicitách DIOCEJECT a FIONREAD;
po společné opravě všech osm pořadí projde se zachováním původních
výsledných hodnot požadavků. Neprovádí se žádná operace se zařízením.
