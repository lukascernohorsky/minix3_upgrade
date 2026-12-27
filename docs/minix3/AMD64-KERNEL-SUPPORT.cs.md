# Podpůrné objekty nativního jádra AMD64

[English](AMD64-KERNEL-SUPPORT.md)

Vývojový graf objektů jádra AMD64 vybírá existující produkční funkce
MINIXu a NetBSD pro paměť a řetězce, formátování výstupu z libsa,
diagnostiku asercí, počítání využití CPU a fronty časovačů. Výběr je v
`minix/kernel/Makefile.amd64-support.inc`; nevzniká druhá implementace
těchto funkcí. Objekty se sestavují s ABI jádra, pouze s obecnými registry
a bez red zone. Pro i386 zůstává původní graf zdrojů a nestránkovaných
objektů.

Formátovač předává výstup skutečné funkci jádra `kputc`, která používá
diagnostický buffer. Aserce volají skutečnou funkci jádra `panic`, jejíž
ukončení, reset a výpis zásobníku vyžadují zbývající architekturní práci.
Samostatný test bez libc pro Linux x86-64 ověřuje formátování a aserce
pomocí lokálních testovacích příjemců, nikoli skutečný boot či fyzickou
konzoli. Testovací příjemci se nesmí dostat do linkování jádra: test
relokovatelného objektu vyžaduje definice skutečného jádra.

Pro obě varianty IPC AMD64 (56 a 120 bajtů payloadu) lokální test pomocí
produkčního NBMake grafu a instalovaných hlaviček MINIXu sestaví všech 18
objektů, zkontroluje ELF64 a instrukce, vytvoří archiv a připojí jej ke
skutečnému relokovatelnému objektu jádra. Musí odstranit přesně očekávaných
18 dosud nedefinovaných importů bez nových importů. Graf i386 zůstává
nezměněný. Test bez hostitelské libc ověřuje také překryv a zarovnání
paměti, hranice řetězců, 64bitové formátování, přetečení času a inicializaci
účtování CPU.

```sh
NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk
```

SDK musí obsahovat hlavičky vytvořené skriptem
`releasetools/test_x86_native_install_headers.sh` (`X86_IPC_PAYLOAD=56` nebo
`120`). Test čte skutečnou identitu instalované varianty. Workflow jádra
testuje obě varianty postupně na stejném runneru, nikoli na dvou dalších.
Test hostitelským GCC není nativní sestavení MINIXu pomocí Clangu,
kompletní linkování jádra, boot z firmwaru ani úplný systémový test.
Kompletní sestavení AMD64 zůstává blokováno do dokončení vstupu, MMU,
linkeru a dalších nativních závislostí.
