# Nativní ukončení a reset PC pro AMD64

Skutečné funkce `arch_shutdown` a `reset` a pomocná instrukce PAUSE
snižují počet zbývajících relokovatelných importů z 24 na 22. Dva symboly
jsou definice finálního linker skriptu.

Implementace zachovává stávající posloupnost resetu PC z i386 a používá
nativní 64bitový formát IDT. Rozlišuje halt, vypnutí a reset; při panice
provede reset. Konečný halt nepovoluje přerušení. Pokus o vypnutí kompatibilní
s Bochs/QEMU využívá původní rozhraní; pokud není podporováno, systém zůstane
zastavený. Nativní vypnutí přes ACPI na fyzickém stroji zatím není ověřeno.
Čekání je omezené a využívá kalibrovaný čítač, pokud je dostupný.
Hostitelské testy žádnou privilegovanou operaci nespouštějí.

Oba profily 56/120 prošly skutečným překladem a linkem jádra i archivu,
stávajícími kontrolami inicializace/plánovače a deseti kontrolami
volby režimu a pořadí příkazů na inertní náhradě portů.

CI #28 prošlo oběma profily kompilace a linku, ale původní izolovaný QEMU
test nedokázal přeložit PC kód kvůli hlavičce VM. Deklarace kalibrace je
nyní ve stávajícím rozhraní architektury pro hodiny. Lokální
`--build-core` opět vytvořil ELF64 payload a PE32+ EFI aplikaci.
Skutečný běh QEMU se ověřuje odděleně.

Brána plného linku zůstává aktivní. Nejde o důkaz úplného bootu ani
skutečného vypnutí nebo resetu na fyzickém stroji.
