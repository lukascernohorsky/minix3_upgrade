# Regresní test PM wait a účtování CPU pro i386

[English](PM-WAIT-TEST.md)

Společný správce procesů musí rozlišovat čekání na libovolného potomka
(`-1`) od čekání na skupinu volajícího procesu (`0`), a to i pro skupinu
1. Okamžité vyhledávání a odložené čekání používají stejný normalizovaný
výběr. Návratový stav je neznaménkový bajt; běžný stav wait zachová
návratové hodnoty 128 a 255 i příznak signálu a core dump. Změna zachovává
velikost a offsety záznamu procesu i386 a nemění oprávnění rodiče či trasování,
čištění VFS, IPC ABI ani chování jádra. Převod procesorového času rozšiřuje
násobení tiků před dělením, takže běžné procesy běžící déle než 4294 tiků
nehlásí přetečený čas.

Z kořene zdrojových kódů, s odpovídajícími připravenými hlavičkami MINIX i386:

```sh
sh releasetools/test_i386_pm_wait.sh /cesta/k/i386/include
```

Přeloží soubory forkexit, signal, trace, utility a oba testy do šesti
skutečných ELF32 objektů i386 a ověří jejich třídu ELF a architekturu.
Hlavičky musí odpovídat běžnému kompaktnímu IPC profilu. Na hostiteli
s podporou linkování ELF64 lze jako druhý argument zadat odpovídající
kompaktní hlavičky MINIX ELF64 a spustit dva oddělené modely účtování LP64.
Ty provádějí skutečné společné funkce PM: výběr wait, návratový stav,
odložené čekání, jednorázové účtování, evidenci neukončeného VFS a převod
času CPU, bez externích systémových služeb. Modely nenahrazují nativní
běh PM. Úspěšný překlad ani model neznamená úspěšný boot v QEMU nebo
nainstalovaného systému.

Lokální ověření kandidáta i386 zahrnulo šest ELF32 objektů, nezměněné
rozložení záznamu procesu (416 bajtů) a oba modely LP64. Nativní spuštění
ELF32 nebylo na hostiteli dostupné. Úplné i386 CI a fyzické testy zůstávají
samostatné a neproběhly.
