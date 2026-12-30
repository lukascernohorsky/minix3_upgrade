# i386 AHCI: vynucený zápis a dokončení cache

[English](AHCI-FORCEWRITE.md)

Ovladač SATA zachovává běžné přenosy DMA a NCQ a stávající explicitní příkaz
`DIOCFLUSH`. Příznak blokového zařízení `BDEV_FORCEWRITE` znamená, že zápis
nesmí být hlášen jako dokončený, pokud ještě zůstává v nestálé paměti.
Pro ATA zařízení s nativním Force Unit Access (FUA) se používá stávající
příkaz FUA bez zbytečného dalšího flush. Jinak po úspěšném zápisu ATA
následuje stávající flush cache; chyba přenosu, výměna média ani chyba flush
nesmí být hlášena jako úspěšný vynucený zápis. Výběr příkazů ATAPI se nemění.

Vícevláknový dispatcher blokového ovladače nyní získá pro vynucené požadavky
WRITE/SCATTER (včetně jejich flush) svůj stávající výhradní zámek, stejně jako
pro explicitní nepřenosové požadavky. Běžné read/gather i nevynucené
write/scatter nadále využívají původní souběžný zámek. Je to nezbytné, neboť
AHCI nemůže zadat ne-NCQ flush, dokud jsou rozpracovány jiné příkazy NCQ.
Není přidáno nové rozhraní zámků ani mechanismus jádra.

Stávající podmínka identifikace ATA vyžaduje FLUSH CACHE i u zařízení, které
nemá schopnost zapisovací cache. Příznak schopnosti není údaj o aktuálním
zapnutí cache. Pokud by u ATA zařízení nečekaně chyběla potřebná schopnost
flush, ovladač odmítne vynucený zápis bez FUA ještě před mapováním bufferů
či zadáním datového příkazu. Stávající podmínky identifikace, oddílů,
zarovnání a DMA zůstávají nezměněny. Detekce ani aktivace zařízení se nemění.

Z kořene zdrojových kódů spusťte:

```sh
sh releasetools/test_ahci_bounds.sh
```

Test zachovává stávající kontroly aritmetiky a mapování. Poté vykoná skutečný
callback AHCI, sestavení příkazů ATA a funkci flush s lokálním modelem disku
a cache v paměti a náhradami dokončení běžných příkazů. Model ověří logické
sektory 512 i 4096 bajtů, DMA a NCQ, běžné i vynucené přenosy, explicitní
flush, nativní FUA, poslední sektor, zpětné čtení, EOF, odmítnutí bez
schopnosti flush, chyby přenosu/flush a výměnu média. Skutečná rozhodovací
funkce dispatcheru se testuje zvlášť. Proběhne běžná i UBSan varianta a celé
zdrojové kódy ovladače a dispatcheru se přeloží do skutečných ELF32 objektů
pro UP a SMP. Tyto testy nespouštějí nativní ELF32 program ani fyzický
hardware. Volitelná proměnná `AHCI_TARGET_HEADERS` určuje odpovídající
připravené hlavičky i386.

Lokální ověření kandidáta využilo 129 nezměněných závislostí ověřených
vůči přesné i386 revizi. Původní zdroj neprošel běžnou kontrolou dokončení
vynuceného zápisu, opravený zdroj prošel se sh i Bash. Fyzický SATA SSD
Eee PC, skutečné 4Kn médium, perzistence a výkon v QEMU/bhyve zůstávají
samostatnými úkoly nativní kvalifikace.
