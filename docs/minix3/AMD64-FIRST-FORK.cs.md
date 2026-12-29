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

## Předpoklad evidence čekání rodiče

Společný kód PM ukládá návratový stav a stav signálu jako neznaménkové
bajty. Zachovává tak správnou hodnotu čekacího stavu pro všechny běžné
osmibitové návratové kódy i příznak signálu/core dumpu bez změny rozložení
tabulky procesů PM. Okamžité vyhledání při `wait4()` i odložené čekání
používají stejnou podmínku pro PID/skupinu. Zejména `waitpid(0)` vybírá
původní skupinu volajícího, i když jde o skupinu 1; nezamění ji za
čekání na libovolného potomka. `waitpid(-1)` nadále čeká na libovolného
povoleného potomka. Oprávnění volajícího, rodiče či traceru ani pravidla
ukončení v jádře a VM se nemění.

Hostitelský test produkčního sestavení nyní překládá a spouští skutečné
funkce PM `do_wait4()` a `wait_test()` nad běžnými záznamy potomků
v paměti, pro oba profily IPC. Ověřuje stav odpovědi, okamžitý a odložený
výběr, jednorázovou evidenci časů a zachování slotu PM při nedokončeném
úklidu VFS. Skutečné doručení signálu, kopie rusage ani volání jádra a VM
nejsou v této testovací konfiguraci dostupné. Skutečný ELF PM se nadále
samostatně sestaví a kontroluje na nevyřešené symboly. Jde o předpoklad
evidence, nikoli kvalifikaci skutečného ukončení procesu, čekání s IPC,
uvolňování rámců, opakovaného fork/exec, interaktivního shellu, plného
bootu ani vydání i386.

Lokální test evidence prošel také pod UBSan pro IPC56 a IPC120.
Porovnání velikosti původního a nového záznamu PM a offsetů hlavních polí
bylo bajtově shodné pro ELF32/IPC56, ELF64/IPC56 a ELF64/IPC120.
Společné jednotky `forkexit.c`, `signal.c` a `trace.c` byly přeloženy jako
skutečné ELF32 objekty; plné CI i386 nebylo spuštěno.

## Předpoklad evidence času procesoru

Společný převod časů v PM násobí tiky ve 64bitové mezihodnotě před
dělením frekvencí systémových hodin. Zabrání tím zkrácení stávajícího
32bitového čítače MINIXu při převodu; při 100 Hz dával původní výpočet
nesprávný výsledek již po zhruba 43 sekundách. Stávající ABI čítače,
oprávnění PM ani IPC se nemění.

Test produkčního sestavení kompiluje skutečný objekt pomocných funkcí
PM pro oba profily IPC a ověřuje nulový, zlomkový, hraniční a dlouhý
procesorový čas s frekvencí hodin dodanou hostitelem. Netestuje sběr
času jádrem, předání rusage mezi procesy ani skutečné ukončení procesu
v hostovaném systému. Přenos dat prostřednictvím grantů VFS a spuštění
shellu zůstávají samostatnými, dosud nekvalifikovanými milníky.

Lokální hostitelský test opraveného objektu prošel s UBSan pro oba
profily IPC; stejný regresní test s původním převodem selhal při
4295 ticích. Upravený pomocný modul PM se přeložil i jako ELF32 bez
spuštění i386 CI.
