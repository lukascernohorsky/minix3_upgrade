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
