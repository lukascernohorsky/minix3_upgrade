# Příprava nativního statického exec pro AMD64

[English](AMD64-EXEC-STAGE.md)

Kandidát fork zachovává samostatně zkopírovanou počáteční rezervu haldy
a omezuje přenosy signálů a vstupu exec na právě doručený požadavek.
VFS zachovává kontrolu cesty a práva spuštění, poté umožní VM přečíst
přesný statický ELF soubor a zkopírovaný zásobník volajícího pomocí
přímých grantů pouze pro čtení. VM kontroluje ELF64, argv/envp,
ps_strings, statickou pomocnou oblast a hranice paměti před alokací
zcela samostatného obrazu. Kód je RX, data R/NX nebo RW/NX.
Neúplné čtení, neplatný zásobník a selhání alokace se vracejí jako chyby.

Samostatný test požaduje skutečný požadavek potomka, předání VFS, VM a
návrat ENOTSUP se zachovaným původním adresním prostorem. VM připravené
stránky uvolní; nejde o úspěšný execve. Následuje atomická výměna
adresního prostoru, zachování identity a platných oprávnění procesu,
uzavření příslušných deskriptorů přes VFS, dokončení transakce PM a
skutečný start shellu. Set-ID a dynamické spouštění nejsou ověřeny.

Další kandidát přidává interní výměnu neaktivního adresního prostoru.
Před zveřejněním metadat kontroluje identitu původního prostoru a úplný
seznam samostatného nového prostoru; registry a blokování procesu
zůstávají zachovány. Hostitelský test ověřuje zachování starého prostoru
při chybě i nové nezávislé stránky při úspěchu. Tento test nepřepíná
aktivní proces. VFS pro vlastní připnuté buffery používá u stat/read
běžné přímé granty; pravidla pro cizí buffery zůstávají zachována.

## Kandidát prvního skutečného exec

Profil exec-commit ponechá připravený obraz a metadata VM a provede
standardní transakci PM newexec pro název procesu a oprávnění. VFS uzavírá
deskriptory close-on-exec až po výměně adresního prostoru. Jádro přijme
pouze správně odebrané dočasné RW/NX stránky VM v rámci autentického
požadavku VFS, ověří úplný seznam nových mapování a zveřejní adresní
prostor při stále zablokovaném potomkovi. Pouze běžný PM SYS_EXEC nastaví
očekávané PC, SP a ps_strings a uvolní blokování. Původní prostor a
stránky jsou zatím v karanténě; opakovaný exec a úplné uvolnění zdrojů
při ukončení procesu nejsou v této etapě kvalifikovány.

Test porovnává adresu vstupu se skutečným ELF /bin/sh, požaduje průchod
běžnou transakcí VFS/PM/VM a následný skutečný vstup do jádra z režimu
ring 3 s novým prostorem. Do úspěšného QEMU testu jsou lokální linkování
a kontrola kořenů pouze ověřením sestavení, nikoli startu.

## Provozní výsledky a další samostatný milník

[CI #99](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52380206865)
a [CI #100](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52381180150)
ověřily skutečný vstup shellu a následný vstup do jádra z ring 3 s IPC56
a IPC120 na commitu `9e8ce7a3a29f86b9a6c8631844367b409d3a8fe2`.

Volitelná zkouška runcom (`AMD64_TRANSFER_INIT_RUNCOM_CHECK=yes`
s profilem skutečného exec-commit) zachovává všechny předchozí kontroly
a pokračuje za prvním vstupem shellu do jádra. Požaduje skutečné otevření
`/etc/rc` pouze pro čtení přes VFS, úspěšně vrácený deskriptor,
odpovídající požadavek na čtení a kladnou odpověď o více než čtyřech
bajtech, nejvýše do požadované délky. Úvodní čtyřbajtová kontrola
hlavičky ELF nestačí. Pozorovatel sleduje běžné kopírování deskriptorů
a při nejasné vazbě ji raději zahodí. Nemění systémová volání,
oprávnění ani data souboru. Chybějící milník znamená selhání zkoušky;
diagnostika zaznamenává omezený počet kódů operací a návratových hodnot
VFS, nikdy hesla ani obsah souboru.

Tento nový milník neprokazuje, že shell zpracoval či dokončil startovací
skript, že funguje přihlášení nebo že je možné sestavit či nainstalovat
plnou nativní distribuci AMD64. To jsou samostatné další etapy.

## Velikost základní stránky při startu nativního shellu

[CI #101](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52386141414)
znovu došlo ke skutečnému vstupu shellu do jádra, ale před požadavkem na
startovací soubor selhalo čtyřbajtové kopírování MIB. Převzatý alokátor
určoval posun podle nekontrolovaného výsledku `getpagesize()`; při chybě
nebo velikosti jiné než mocnina dvou nemohlo hledání skončit normálně.
AMD64 MINIX má pevnou velikost základní stránky z veřejné hlavičky
`machine/vmparam.h`. Nyní ji jeho `getpagesize()` vrací přímo (4096 bajtů),
bez závislosti na dostupnosti MIB během startu. Ostatní architektury
zachovávají původní sysctl. Alokátor při neplatné velikosti vrací ENOMEM
před inicializací, umožňuje další pokus a u posix_memalign zachovává
errno i výstupní ukazatel. Oprávnění MIB a ostatní sysctl se nemění.
Hostitelská zkouška spouští skutečnou čistou funkci AMD64 a přejmenovaný
skutečný alokátor s pěti neplatnými výsledky; nepředstírá úspěch cílových
systémových volání. Teprve nový běh runcom CI ověří čtení skriptu.

## Soukromá anonymní paměť nativního uživatelského obrazu

[CI #102](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52395269587)
ověřilo opravu velikosti stránky a alokátoru. Skutečný shell postoupil
k VFS_READLINK a VFS_WRITE, ale neotevřel /etc/rc a následně skončil chybou.
Dosavadní uzavřený kořen VM umožňoval okamžité anonymní mmap jen původním
systémovým službám, nikoli běžnému uživatelskému procesu.

Kandidát doplňuje běžné soukromé anonymní stránky RW/NX pro přesný již
přijatý uživatelský obraz po normálním dokončení exec. VM využívá svůj
standardní alokátor anonymních regionů, evidovanou identitu procesu a
jeho kořene a samostatnou omezenou oblast. Jádro při mapování i uvolnění
zachovává ověření důvěryhodné služby VM, blokovaného cíle, vlastnictví
stránek i kořene; oprávnění původních systémových služeb ani dalších
volání se nemění. Pevná, souborová, sdílená a cizí mapování nejsou
v této etapě podporována. Starý obraz zůstává v karanténě; obecný
životní cyklus dynamických kořenů ještě není dokončen.

Zkouška runcom nově zaznamená omezený počet skutečných kódů požadavků a
odpovědí VM a PM procesu shellu. Před potvrzením úspěchu mmap ověří
uživatelské, zapisovatelné a nespustitelné mapování každé vrácené stránky.
Adresy ani obsah souborů nezaznamenává. Pořád musí projít i skutečná
kontrola čtení startovacího skriptu; samotné mmap neprokazuje přihlášení
nebo úplnou distribuci.

### Nativní ověření vlastnictví deskriptoru VFS

Bootstrap sestavení služby dříve použilo systémovou konvenci errno
i pro veřejné objekty libmthread. Makefile knihovny používá uživatelskou
konvenci: kladné návratové chyby. VFS má záporné systémové errno
a vlastnictví kontroluje podle `-EDEADLK`. Knihovnu sestavujeme bez
systémových definic, beze změny podmínek mutexu a aserce VFS.
Produkční linkovací test spouští skutečné objekty mutex a queue
s hostitelským klientem v konvenci VFS (získání/uvolnění, vlastní a cizí
zámek a kontrola vlastnictví); nejde o běh plánovače hostovaného MINIXu.

Samostatný volitelný firmware checkpoint
`AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK=yes` vyžaduje současně
`AMD64_TRANSFER_INIT_RUNCOM_CHECK=yes`. Pozoruje skutečné otevření
`/etc/rc`, odpověď na odpovídající čtení (nemusí být úspěšná), úspěšné
duplikování a úspěšné zavření původního deskriptoru. Platí všechny
předchozí podmínky bootu. Původní kontrola runcom-read stále vyžaduje
úspěšné čtení dat; oddělený test deskriptoru neprokazuje předání dat,
provedení rc, přihlášení ani kompletní release. Běžné čtení souborů
vyžaduje skutečnou podporu VM, grantů a faultů; tento krok ji neobchází.

### Nativní grant pro čtení běžného souboru (další krok runcom)

Bootstrap AMD64 přijme běžnou transakci čtení VFS/MFS pouze pro
odpovídající čekající požadavek uživatele a aktuální grant čtení
kořenového MFS. Zůstává společná kontrola systémového volání i grantu,
přesná generace endpointů a směr přístupu. Ověří se požadovaný rozsah
i všechny zdrojové a cílové stránky, zachová se standardní oznámení
chyby grantu při chybějící stránce. Nepřidáváme nepřímé granty, jiné
kopie mezi procesy ani dodatečné mapování stránek na vyžádání.
Původní přímé granty a ABI i386 se nemění.

Kontrola dat runcom nově vyžaduje kladnou odpověď na čtení v požadovaném
rozsahu a skutečný prefix `#!/bin/sh\n` v přijímacím bufferu shellu.
Firmware build-only tuto kontrolu sestaví, oddělený test zavření
deskriptorů zůstává zachován. Jde o kandidáta pro nativní zkoušku QEMU,
nikoli zatím o důkaz přenosu dat, celého rc, konzole či přihlášení.
Zbývá kvalifikace plné obsluhy VM faultů a dalších běžných grantů.

### Opakovaný nativní exec a uvolnění předchůdce

Časný nativní UP běh používá dva střídavé sloty kořenů ve vlastnictví
jádra pro každý běžný proces. VM připraví kompletní nový obraz a vypočte
inventář všech stránek předchůdce včetně soukromých anonymních alokací.
Před zveřejněním jádro porovná inventář se svou nezávislou procházkou
živého kořene; při neshodě nebo jiné chybě před zveřejněním zůstane
původní kořen autoritativní. Původní kontroly původu požadavků VFS/PM
a oprávnění zůstávají. Nevzniká nové rozhraní pro přístup do paměti
ani možnost zadat libovolnou adresu kořene.

Teprve úspěšný finální PM SYS_EXEC s přesným zastaveným procesem, novým
kořenem a rámcem registrů uvolní rezervaci původních tabulek jádra a
odznačí vlastněné stránky; sdílená veřejná stránka se neuvolňuje. VM
uchová konstrukční metadata do prokázaného dokončení pomocí stávajících
kontrol aktuálního kořene a připravenosti stránky, poté předchůdce
uvolní při další aktivitě VM nebo při ukončení procesu. Připnuté stránky
obrazu a běžné anonymní alokace mají oddělené vlastníky uvolnění.
Bez úplného ověření zůstane předchůdce v karanténě; na proces je možný
nejvýše jeden takový předchůdce.

PM před zveřejněním připravuje jméno a rámec, aniž by měnil původní
efektivní/uložené identity, příznak TAINTED nebo rámec. Při běžné chybě
exec zůstávají původní metadata; neúspěšné či nejisté zrušení ve VM
zastaví transakci bezpečně. Po nevratném zveřejnění je porušení
invarianty fatální, nikoli nebezpečný rollback. Set-ID měnící identitu a ostatní
nepodporované způsoby exec zůstávají odmítnuté.

Nové hostitelské testy používají skutečné funkce uvolnění s inertními
vlastněnými kořeny, chybné inventáře, neúspěšné/duplicitní dokončení,
obě střídání slotů, oddělené vlastníky stránek a zrušení/úspěch
metadat PM. Volitelný `AMD64_RUNCOM_PHASE=reexec` rozšiřuje kvalifikaci
getty: do izolované konzole odešle pouze testovací uživatelské jméno a
jádro musí pozorovat skutečný vstup ELF login v CPL3 na stejném
endpointu s odlišným ověřeným kořenem. Heslo se neposílá; nejde o
autentizaci ani instalační test.

### Označený soubor se shodnou identitou (getty → login)

Nativní statické exec zatím nepodporuje změny identity. Soubor označený set-ID
je přípustný pouze tehdy, když požadované identity již odpovídají volajícímu:
VFS ověří reálné a efektivní identity, PM nezávisle i uložené identity a absenci
trasování. VFS neobdrží pokyn ke změně oprávnění. PM před potvrzením eviduje
příznak označeného souboru, při chybě zachová původní identitu i TAINTED a při
úspěšném zveřejnění nastaví TAINTED. Jakákoli odlišná identita či neplatný
příznak je odmítnut. Dynamické programy a skripty zůstávají mimo tuto cestu.
Nejde o povýšení práv neprivilegovaného procesu. Skutečný běhový test přechodu
getty na login nadále zůstává povinný.

### Ověření běžné autentizace a interaktivního shellu

Runcom CI #38 (commit `01c62590a1d4b881af4f575ba0c5293c0999fce6`)
pro oba IPC profily ověřilo skutečný přechod getty → login s novým
adresním prostorem v CPL3, bez autentizace. Přísnější volitelný režim
`AMD64_RUNCOM_PHASE=auth` zachovává všechny předchozí kontroly. Vytvoří
jednorázový bcrypt verifier a privátní testovací údaj pouze pro existující
neprivilegovaný účet `bootqa` v dočasném MFS. Údaj předá až při skutečné
výzvě Password přes izolovanou konzoli QEMU; následné surové konzolové
výstupy se neukládají. Vyžaduje skutečný milník login → shell v jádře
(stejný endpoint, nový kořen, skutečný vstup shellu) i výstup běžného
příkazu `id -u` s hodnotou `1001`. Hostitelská kontrola zaznamená samostatný
výsledkový soubor výhradně po pozorování tohoto výstupu. Nevzniká výchozí
heslo, automatické přihlášení, výjimka autentizace, privilegovaný údaj ani
účet v nainstalovaném systému. Selhání autentizace či absence shellu znamená
selhání testu; instalace a restart zůstávají samostatnými kontrolami.

Regresní zkouška úklidu VM nyní používá oddělené neaktivní testovací
záznamy živého, předchozího a připraveného obrazu s různými identitami
stránek. Selhání *druhé* kontroly inventáře při ukončení procesu nesmí
uvolnit první obraz ani změnit oba záznamy; úspěšný opakovaný pokus
uvolní každého vlastníka jednou. Zkouška provádí i skutečnou koordinaci
`pt_abort_native_exec`: odmítnuté potvrzení zachová připravený obraz a
nesouvisející záznamy, potvrzené zrušení uvolní pouze připravený obraz
jednou a opakovaný či zastaralý požadavek je odmítnut. Běžný hostitelský
test i UBSan prošly. Jde o ověření vlastnictví a rollbacku stávající
transakce, nikoli změnu oprávnění nebo důkaz skutečné aktivace AHCI a
instalace.
