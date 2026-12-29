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

## Předpoklad evidence první fáze ukončení

PM nyní získává identitu procesní skupiny z ukončovaného procesu,
nikoli od aktuálního odesílatele zprávy. Tím zůstává zachováno dosavadní
pravidlo zaslání hangupu vedoucího procesní skupiny, pokud běžná obsluha
signálu v PM zahájí ukončení procesu z jiné skupiny. Vlastní ukončení,
chování ostatních členů skupiny ani oprávnění se nemění.

Kontrola produkčního sestavení používá skutečné objekty `do_exit()`, `exit_proc()`
a `tell_vfs()` v hostitelském testu. Osm běžných případů pokrývá přímé
i nepřímé ukončení, vedoucí skupin i ostatní členy a procesy již
zastavené nebo vyžadující zastavení. Sleduje pořadí získání časů,
požadavku na zastavení, oznámení VM, sestavení zprávy pro VFS a oznámení
rodiči. Kontroluje zachování návratového stavu i signálu a stavu PM do dokončení úklidu VFS, předání
potomka INIT a správného příjemce hangupu. Hranice služeb pouze eviduje
v paměti, skutečně je neprovádí: nejde o zastavení procesů v jádře,
ukončení v VM, doručení signálu, úklid VFS ani IPC hostovaného systému.
Test neumožňuje skutečné uvolnění slotu v jádře nebo kopírování
uživatelských dat. Nativní ukončení, čekání s IPC a uvolnění paměti
zůstávají dalšími etapami.

Lokálně prošlo všech osm případů pod UBSan v obou IPC profilech a
společný `forkexit.c` byl přeložen jako ELF32 objekt. Plné CI i386
nebylo spuštěno.

Běžný fork zachovává masku a obslužné rutiny signálů rodiče, nikoli jeho
čekající signály ani aktivní časovač alarmu. PM po kopii rodiče vyprázdní
množiny čekajících signálů potomka a inicializuje jeho časovač. Hostitelská
zkouška skutečného kódu evidence PM ověřuje šestnáct po sobě jdoucích
běžných forků s čekajícími signály a aktivním/neaktivním časovačem, včetně
oddělení fronty časovačů rodiče a zachování jeho účtování. Hranice VM/VFS
jsou zaznamenány; nejde o důkaz doručení časovače v hostovaném systému,
skutečného uvolnění zdrojů, úplného startu ani přihlášení.

Společná příprava fork ve VM nyní před kopírováním oblastí vynuluje dřívější
účtování rezidentních stránek a výpadků stránek a odstraní převzatý záznam
boot modulu. Pokud alokace tabulek stránek nebo kopírování oblastí selže,
nevytvoří se proces v jádře a obnoví se původní volný slot VM, včetně
zachování trvalého adresáře stránek starší architektury po úklidu dílčích
tabulek. Hostitelská zkouška skutečného kódu VM a AVL ověřuje 32 běžných
selhání alokace ve společné a dosavadní omezené nativní cestě fork INIT, včetně slotu s nedostupným kořenem.
Nezveřejňuje proces v jádře ani nesimuluje úspěšný přístup do VM. Uvolnění
aktivního nativního kořene, opakovaný fork/exec běžných AMD64 procesů a
úplné přihlášení zůstávají samostatnými požadavky na ověření v hostu.

## Evidence běžného souborového I/O MFS

Společná cesta souborových požadavků MFS nyní omezí rozsah čtení
skutečným zbývajícím obsahem souboru před výpočtem bloků a předčítáním.
Operace nulové délky nemůže zvětšit inode ani změnit jeho časové
příznaky; velikost zápisu se kontroluje před odečtením neznaménkové
délky od limitu souborového systému. Oprávnění, režim pouze pro čtení
a ověřování grantů zůstávají beze změny.

Test produkčního sestavení kompiluje skutečnou funkci čtení/zápisu
MFS a skutečné lokální pomocné funkce fsdriver. Lokální cache v paměti
dodává běžný dvoublokový soubor; testy ověřují hranice bloků, krátké
čtení na konci souboru, řídký soubor, operace nulové délky, běžný zápis
i zápis překračující limit souboru. Oba profily IPC prošly běžným
testem i UBSan; původní kód selhal při kontrole zápisu nulové délky.
Upravený zdroj se přeložil i jako ELF32 bez spuštění CI i386.
Nejde o kvalifikaci přenosu grantem mezi procesy, skutečného disku,
čtení /etc/rc v hostovaném systému, interaktivní konzole ani
kompletní instalace.
