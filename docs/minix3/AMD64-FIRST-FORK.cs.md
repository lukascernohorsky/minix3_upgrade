# Kandidát prvního nativního fork pro AMD64

[English](AMD64-FIRST-FORK.md)

První fork procesu INIT používá úplnou soukromou kopii jeho mapovaných
stránek. VM připraví neaktivní tabulky stránek a samostatná metadata
oblastí, poté předá omezený seznam svázaný s aktuálním požadavkem PM.
Jádro kontroluje totožnost zkopírovaných stránek, oprávnění, úplný
seznam stránek rodiče, zásobník i IPC buffer. Před vyvoláním původní
obsluhy fork sestaví a ověří samostatný neaktivní adresní prostor.
Zůstává zachováno běžné oprávnění VM pro SYS_FORK.

Potomek dědí běžná uživatelská oprávnění a kontext CPU/FPU/TLS.
Transakci dokončují skutečné PM, VFS a SCHED. Test vyžaduje samostatný
adresní prostor i fyzické stránky kódu, zásobníku a IPC, úspěch VFS,
kladné PID rodiče, nulu potomka a jeho následnou skutečnou IPC zprávu.
Starší diagnostika kopie bez spuštění zůstává samostatně volitelná.

Jde o izolovaný vývojový kandidát AMD64, nikoli hotovou instalaci.
Další fork, COW, dynamické mapování, exec, ukončování procesů a
bezpečné nové použití rámců jsou další etapy. i386 a stabilní větev
zůstávají beze změny. Statické sestavení není dokladem běhu v QEMU.
