# Linkování jádra AMD64: diagnostika a nativní pomocné funkce

Tato etapa vychází z ověřeného commitu #552
`8f207eca82846c97ab624d03c3cf0a0e96e8d09b`. Nejde o úplné slinkování
jádra ani instalační obraz.

Kontrola používá skutečný společný diagnostický kód jádra. Výpis procesu
nyní předává úplnou 64bitovou adresu kořene stránkování a všechny následující
argumenty odpovídají formátu. NBMake vybírá původní omezenou funkci
NetBSD pro spojování řetězců a původní vzorkování času přerušení MINIX.
Explicitní 32bitové poloviny zachovávají existující formát vzorků i kód
i386. Nativní pomocná funkce přebírá skutečný čítač času.
Čekání nezatíženého procesoru používá existující nativní posloupnost instrukcí;
na hostitelském systému se tato privilegovaná operace nespouští.

Oba profily IPC 56/120 bajtů prošly kompilací a relokovatelným linkováním
skutečných jednotek jádra a archivu NBMake. Počet nevyřešených importů
klesl z 29 na 26: `get_randomness`, `halt_cpu` a `print_proc_recursive`
mají skutečné poskytovatele. Archiv nyní obsahuje 20 objektů a řeší
21 ze 47 importů jádra. Dva symboly `usermapped_end` a
`usermapped_nonglo_start` patří linker skriptu; jejich přítomnost
v relokovatelném objektu neprokazuje plný link.

V obou profilech prošly existující kontroly jádra, archivu, inicializace
procesů a plánovače, navíc kontrola strlcat, rozdělení čítače času,
naplnění zásobníku vzorků a přesného diagnostického výpisu syntetického
procesu. Hostitelská zkouška dosazuje pouze časový vstup vzorkování.
Předchozí a upravený objekt vzorkování i386 jsou bajtově totožné.
Postup opakování je v [anglickém dokumentu](AMD64-KERNEL-IMPORTS.md).

Stále zbývají architekturní funkce systémových volání, paměti, kontextu,
FPU, signálů, trasování, vypnutí a diagnostiky. Brána plného linku zůstává
aktivní; kompletní boot nebo instalace nebyly touto etapou ověřeny.
