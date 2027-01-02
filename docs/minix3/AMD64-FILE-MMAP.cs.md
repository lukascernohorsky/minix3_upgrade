# Nativní souborové mmap AMD64: příprava a ověření

Výchozí CI [#127](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53194125403)
na commitu 345051450ccaa9e4208f2f607c804453b1ff417a dosáhlo v obou
IPC profilech přihlášení. Oba běhy však hlásí
`ARCHIVEQA_FILE_MMAP_FAILED_IO_WRITE` ještě před samotným mmap a
`ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE` po úspěšném streamovaném
porovnání obrazu. Příčina chyby cmp tedy není prokázána jako mmap.

Změna připravuje existující společnou cestu VM/VFS, nikoli náhradu
mapování souborů anonymní pamětí:

* Zachovat vlastnictví deskriptorů při kopírování mapování a poslední
  referenci. Rezervovat požadavek close před převzetím deskriptoru,
  vracet nepřevzaté duplikáty a zachovat FIFO pořadí FDIO/FDCLOSE.
  Ověřit oprávnění ke čtení před deduplikací.
* Odmítnout neplatné rozsahy souboru a předčasnou prealokaci, při selhání
  převzetí deskriptoru uklidit metadata. Zachovat úplnou 64bitovou adresu
  page faultu ve zprávě kernel/VM, beze změny pole i386. Ignorovat zprávy
  page fault, které nepocházejí od kernelu.
* Evidovat skutečné vnořené požadavky při recyklaci MFS cache a zápisu
  RAM disku uvnitř rozpracovaného I/O. Znovu použít stránku vlastněnou
  výhradně cache v omezeném prostoru MFS bez vytváření druhého živého
  mapování. Uklidit neúspěšné mapování cache, zachovat kontroly rámců a grantů.

Souborové mmap do uzavřeného nativního adresního prostoru nadále není
povoleno. AMD64 musí nejprve předat skutečný page fault z výjimky kernelu
se zachováním všech registrů, zprávou od kernelu a blokováním procesu
až do vyřízení VM. Neřešitelné chyby vyžadují produkční signalizaci PM.
Publikace a rušení mapování musí bezpečně evidovat sdílené stránky cache
jen ke čtení a soukromé COW stránky; dnešní evidence výhradních rámců
nestačí. Fork, exec, exit a munmap musí zachovat vlastnictví včetně
dosud neobsazených regionů a rollbacku. Zapisovatelné MAP_SHARED se
nesmí povolit bez koherence a zápisu zpět.

Hostitelské testy: `test_vm_vfs_request_state.sh` (obě šířky IPC, běžný
běh i UBSan, skutečné pole zprávy o page faultu) a
`test_amd64_mfs_grant_direction.sh`. Nenahrazují nativní spuštění
`test_amd64_file_mmap.c` v QEMU. Ověřit IPC56 i IPC120: čtení, posuny,
uzavření deskriptoru před přístupem, soukromý zápis, fork/exec/exit,
munmap, neplatné vstupy a úklid prostředků. Zachovat regresi i386.
Úplný obraz MFS, cmp/fsck a instalace na SATA zůstávají samostatnými
podmínkami přijetí. Do master/stable nezačleňovat před ověřením celé
instalace a opakovaného bootu z disku.

## Explicitní vlastnictví stránek po CI #128

CI [#128](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53196755619)
v obou IPC profilech došlo až ke skutečnému opakovanému exec login shellu.
Instalátor vykázal `ARCHIVEQA_INSTALL_MFS_OK` a poté selhal u
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. Výsledek MFS a mmap jsou samostatné
podmínky; nejde o kvalifikovanou instalaci na SATA.

Společná VM nyní při ověřování rozlišuje reference skutečných mapování a
jedinou vlastnickou referenci cache. Opakované kontroly nemění zjištěný
počet mapování a stránku vlastněnou pouze cache nelze zaměnit za výhradní
mapování. Nativní inventář připnutých a anonymních stránek nadále vyžaduje
výhradní vlastnictví. COW alokuje soukromou anonymní stránku, nepřebírá
referenci souborové cache; cache i mapování lze rušit v obou pořadích.
Interní čítač referencí byl rozšířen a navýšení nemůže tiše přetéct.

`test_vm_file_page_ownership.sh` používá skutečné procedury fyzických bloků,
cache a COW s izolovanými běžnými host fixture alokace a kopírování: 32
životních cyklů v běžném a UBSan sestavení. Test souborového mmap nově
ověřuje dvě mapování stejné stránky, dosud nepoužité mapování při close/fork
a zachování druhého po unmap prvního. Host testy smlouvy, fronty VFS a MFS
prošly. Čtyři změněné jednotky VM se sestavily pro i386 IPC56 a AMD64
IPC56/120 (12 cílových ELF objektů host-model); region.c také s volitelnými
kontrolami konzistence v dočasné kopii ve všech třech profilech. Nejedná se
o kvalifikaci skutečných page faultů či SATA. Kontrola nepovoleného mmap v
uzavřeném kořeni zůstává beze změny. Je nutné společně dokončit evidenci
životního cyklu nativních listů, bezpečné vyřazení, page faulty, lazy fork a
rušení mapování; zapisovatelné MAP_SHARED až s koherentním writebackem.

## Dokončení a zrušení běžného souborového I/O

Existující pokračování čtení ve VM nyní nejprve respektuje výsledek VFS,
až pak opakuje page fault. Selhání běžného čtení používá existující
signalizační a ukončovací cestu; proces v ukončování již nezíská mapování.
Požadavek na paměť drží úplný endpoint cíle namísto ukazatele na slot.
Před pokračováním se znovu ověří cíl i příjemce. Prázdný rozsah nesahá na
žádné stránky; neprázdný používá kontrolované zarovnání v obou šířkách.
Společná kernelová odpověď zachovává existující přístup VM, stav blokace
a kontrolu doručování zprávy. Pokud cíl během běžného čtení skončil,
živý čekající žadatel dostane EFAULT, nikoli úspěch založený na bývalém
slotu cíle. Nevzniká nový kernelový příkaz mapování.

`test_vm_file_io_completion.sh` provádí skutečná těla callbacků a bloku
kernelové odpovědi v izolovaných host fixture: 256 případů VM a 128
kernelových dokončení v běžném i UBSan sestavení. Nejde o skutečný
běžící kernel ani nativní page fault. Dvě změněné jednotky se přeložily
do cílových ELF32 IPC56 a ELF64 IPC56/120 host-model objektů. Předchozí
regrese fronty VM/VFS a cache/COW prošly. Nativní trap zatím neumí
obnovit skutečný file page fault, kontrola uzavřeného kořene zůstává.
Zrušení požadavků před prvním předáním kernel→VM a vyřazení nativního
kořene potřebují vlastní ověření životního cyklu před aktivací mapování.

Fronta VM/VFS nově ruší dosud neodeslané vyhledání deskriptoru či čtení,
pokud původní endpoint již skončil nebo se ukončuje. Neodeslané vyhledání
nemá duplicitní deskriptor k uzavření; zrušené čtení dokončí existující
callback s EFAULT pro živého žadatele. Rezervovaná uzavření zůstávají
ve FIFO pořadí i po zániku vlastníka; odeslaný požadavek dokončí běžná
odpověď. Nová práce z callbacku se připojí bez rekurzivního dispatch a
zrušení nepotřebuje novou alokaci. Host regrese pokrývá obě situace
ukončení, živé požadavky dalšího procesu, pořadí uzavření, práci přidanou
callbackem a prázdnou frontu v obou IPC profilech s UBSan i bez něj.
Původní fronta tento nový test nesplní. Skutečné vfs.c se přeložilo do
ELF32 IPC56 a ELF64 IPC56/120. Nativní page fault, uvolnění sdílených listů
ani souborové mmap uzavřeného kořene tím ještě nejsou aktivovány.

## Nativní předání a dokončení datového page faultu

Vstup AMD64 zachovává všechny obecné registry a oddělí rámec PC/CS/flags/SP/SS
od vektoru a chybového kódu. Nová cesta je pouze pro již přijaté dynamické
uživatelské procesy pod správou PM a běžný datový page fault; ostatní
výjimky zachovávají stávající ochranu. Jádro přepne na svůj kořen, uloží
skutečný rozšířený kontext, proces zablokuje a předá VM zprávu s příznakem
FROM_KERNEL. Dokončení znovu ověří úplný endpoint, kořen a skutečné
oprávnění stránky, teprve poté připustí návrat. Neúspěšné dokončení
zachová blokaci až do zařazení existujícího signálu SIGSEGV od jádra pro PM.
Stávající volání správce signálů zůstávají omezená na PM a jím spravované
čekající signály; další zastavení vyžaduje evidovaný neúspěšný page fault.
Při exitu se evidovaný požadavek přesného endpointu zruší. Nevznikl nový
příkaz mapování, další oprávnění ke kořeni ani povolení souborového mmap.
Ostatní architektury zachovávají dosavadní ABI dokončení.

Lokální test skutečného rámce a těl předání/dokončení prošel 160 běžnými
životními cykly s UBSan i bez něj. Společný model callbacků prošel 256
legacy a 288 nativními případy v obou sestaveních. Skutečný integrační
test inicializace procesu a VMCTL se slinkoval a prošel; nečekaný signál
v tomto izolovaném testu by vyvolal chybu. Změněné jednotky se přeložily
do cílových ELF32 a ELF64 objektů pro IPC56/120, assembler odkazuje na
skutečný dispatcher. Nejde zatím o ověřený skutečný nativní návrat po
page faultu. Kontrola souborového mmap zůstává uzavřená, než se dokončí
vlastnictví sdílených listů, COW a lazy fork/exec/unmap. Nové testy jsou
součástí stávajícího runcom CI.

## Nezávislé připnutí nativní cache MFS

Evidence fyzických stránek nyní odlišuje připnutí cache od výhradního
živého mapování. Počáteční VM smí připnout pouze stránku skutečně
mapovanou přijatou kořenovou službou MFS v jejím omezeném anonymním
prostoru nebo heapu, pokud MFS čeká na VM. Jádro kontroluje skutečný
zapisovatelný a nespustitelný list. Po odmapování listu MFS zůstává stránka
připnutá pro cache a později ji lze jako jedinou stránku opět mapovat
do anonymního prostoru MFS. Ostatní cesty alokace, nulování, vazby a
uvolňování soukromých kořenů nesmějí připnutou stránku převzít.
Při vyřazení z cache VM nejprve zruší připnutí; při selhání zveřejnění
cache zruší připnutí a obnoví předchozí typ paměti.

Host regrese pokrývá 64 běžných cyklů cache s UBSan i bez něj. Upravené
regrese grantů/cache, INIT a uvolnění předchozího kořene stále procházejí.
Změněné skutečné jednotky VM/jádra se přeložily do ELF32 (legacy)
a ELF64 (IPC56/120). Recyklace cache nativní MFS zatím není ověřená
v QEMU; sdílené uživatelské mapování, COW ani souborové mmap uzavřených
kořenů tím ještě nejsou povoleny.

## Mapování jedné soukromé stránky při nativním datovém page faultu

Existující operace soukromého anonymního mapování může obsloužit právě
stránku skutečně doručeného a stále čekajícího nativního datového page
faultu nepřítomné stránky, aniž by byl page fault vydáván za běžné čekání
na odpověď VM. Cesta je omezená na přijatý dynamický běžný uživatelský
proces po exec v jeho omezeném anonymním prostoru. Zůstává kontrola
počáteční VM, přesné identity endpointu a kořene, dostupnosti fyzické
stránky a listu RW/NX. Evidence faultu nepovoluje výměnu již přítomného
listu při chybě ochrany, alias cache, odmapování ani více stránek.
Před návratem procesu se stále vyžaduje samostatná kontrola dokončení.

Host model spouští skutečné vstupní a mapovací funkce pro běžný datový
page fault čtení i zápisu, doručení čekající zprávy, následující běžný
munmap a selhání alokace tabulky. Přidáno 64 cyklů s UBSan i bez něj.
Skutečné nativní jednotky jádra se přeložily a částečně slinkovaly
v IPC56 a IPC120. Návrat po skutečném page faultu zatím na QEMU
ani fyzickém stroji ověřen není.

### Navazující kvalifikace životního cyklu souborové cache

Dosavadní eager anonymní mmap a uzavření souborového mmap ponechat,
dokud nebudou společně implementovány a ověřeny tyto předpoklady:

* Evidovat topologii virtuálních regionů nezávisle na přítomných
  listech. Dosavadní nativní inventář vyžaduje všechny anonymní
  stránky přítomné a nativní fork z kopírovaných listů vytváří metadata
  potomka. V oddělené transakci potomka zachovat i nepřítomné stránky,
  typ, příznaky a limity regionu, offsety při rozdělení a reference
  souboru. Nepřítomná stránka nevlastní fyzický rámec; inventář
  přítomných listů se musí shodovat se skutečným kořenem jádra.
  Selhání alokace potomka nesmí změnit rodiče.
* Rozlišit zapisovatelné mapování cache MFS, samostatné připnutí
  cache, reference sdílených uživatelských RO listů a soukromé
  zapisovatelné rámce COW. Referenci listu uvolnit až po zrušení
  skutečného listu v kořeni; stránka vlastněná pouze cache nebo
  sdílená nadále není dostupná soukromé alokaci. Počáteční sdílená
  cesta nesmí vytvořit zapisovatelný ani spustitelný uživatelský
  alias cache. Evidovat přítomné listy každého kořene samostatně;
  odpojený nebo končící proces nezíská nové mapování.
* Zachovat přijatý fdref i souborový offset přes asynchronní FDIO,
  fork, rozdělení a unmap. Selhání I/O či zánik endpointu nesmí
  zveřejnit list. Před povolením neúplných stránek a zkrácení
  souboru vyřešit invalidaci cache a EOF; jednorázové a neúplné
  stránky nesmí být zveřejněny jako znovupoužitelné sdílené
  listy cache.
* Ověřit sdílené RO a soukromé COW odděleně. COW musí připravit
  novou soukromou stránku před výměnou souborového listu, zachovat
  původní při selhání a uvolnit právě jednu referenci. Fork, exec,
  exit a munmap musí obsloužit všechny tři druhy listů i nepřítomné
  stránky; poslední vlastník uvolní stránku právě jednou.
* Běžná host regrese opakovaného map/read/unmap, mapování před
  a po fork, různá pořadí ukončení rodiče/potomka, izolace
  soukromého zápisu, selhání alokace/I/O a zachování dat po
  vyřazení z cache. Poté nezměněný skutečný souborový mmap probe
  v obou IPC profilech, teprve následně AHCI/SATA instalace.

Dokončení souborového mmap zatím nelze tvrdit.

## Zachování topologie regionů při přípravě nativního fork

Běžný nativní fork nyní kopíruje hranice zdrojových regionů namísto
rekonstrukce potomka seskupováním sousedních stránek se stejnou
ochranou. Dvě sousední soukromé anonymní alokace tak po fork zůstávají
samostatnými regiony. Původ kopírovaného anonymního regionu je
výslovně evidován příznakem native fork a zůstává zachován i při
dalším fork a inventáři uvolnění. Fyzickým vlastníkem zůstává
oddělený konstrukční strom: příznak metadat neumožňuje měnit
mapování potomka, doplňovat nepřítomné stránky ani měnit,
který alokátor uvolní kopírovaný rámec. Zdrojové regiony i reference
stránek se kontrolují před vytvořením metadat potomka. Při selhání
se zruší pouze nová metadata, fyzické stránky nadále uvolňuje
dosavadní rollback oddělené kopie.

Host regrese spouští skutečnou přípravu metadat a inventář tří regionů,
včetně dvou sousedních anonymních alokací se stejnou ochranou,
opakovaného fork a inventáře uvolnění. Všech 16 běžných míst selhání
alokace metadat obnoví původní evidenci potomka a nezmění rodiče,
s UBSan i bez něj. Skutečný region se přeložil do ELF32 a jednotky
region/pagetable se přeložily a částečně slinkovaly v obou nativních
IPC profilech. Pro tento krok zatím neproběhlo ověření v QEMU.

Dosavadní klon stále vyžaduje všechny zdrojové stránky přítomné.
Převod evidence anonymního původu na skutečné běžné vlastnictví
vyžaduje převedení kopírovaných anonymních listů ze soukromého
konstrukčního stromu do běžného alokátoru regionů v oddělené
transakci s bezpečným rollbackem; následně je nutné ověřit mapování
a odmapování potomka přes VM/jádro. Teprve poté lze kopírovat
nepřítomná místa regionů a doplňovat je lazily. Tento krok
nezavádí lazy anonymní ani nové souborové mmap.

## Převod kopírovaných anonymních stránek do běžného potomka fork

Evidovaný původ anonymních stránek z předchozího kroku se nyní využije
před potvrzením běžného fork. U každé kopírované anonymní stránky VM
nejprve odstraní list z odděleného konstrukčního stromu a poté převede
jediný fyzický rámec do běžné regionové reference potomka. Rámec
zůstává po celou dobu alokovaný. Jádro stále dostává úplný inventář
kopírovaných stránek a nezávisle jej ověřuje proti inventáři rodiče
a záznamům kopírování. Zbývající konstrukční inventář VM obsahuje pouze
nadále připnuté stránky.

Při selhání převodu zůstane nepřevedený list i jeho fyzický vlastník
zachován. Rollback regionů potomka uvolní pouze již převedené
anonymní rámce a zbývající konstrukční inventář uvolní právě vlastní
rámce. Po úspěchu převodu se typ a příznaky regionu změní na běžná
anonymní metadata. Přijatý běžný potomek fork nyní může používat
omezené soukromé anonymní mapování/odmapování, včetně přesné evidence
datového page faultu. VM a jádro vyžadují zaznamenaný živý fork
kořen a přesný endpoint; jádro zachovává kontrolu běžného
uživatelského oprávnění, PM správce signálů i ostatních podmínek
operace. Další fork, výměna exec a exit používají společný
inventář připnutých a anonymních stránek a stejný postup uvolňování
jako kořen exec.

Host test pokrývá úspěšný převod a běžné selhání oddělení v každém
ze čtyř kroků: všech pět kopírovaných rámců je uvolněno právě jednou,
s UBSan i bez něj. Stávající regrese 16 alokačních fází metadat,
opakovaného fork a inventáře uvolnění procházejí; nativní page fault
fixture nyní pokrývá exec i fork obrazy. Skutečné změněné jednotky
regionu, tabulek stránek a jádra se přeložily pro IPC56/120,
legacy region jako ELF32. Nativní jednotky VM se také částečně
slinkovaly s novými funkcemi převodu.

Tento krok nepovoluje lazy anonymní ani souborové mmap. Před lazy
regiony je nutné zachovat nepřítomné stránky v nativním inventáři a
fork, zabránit ponechání nezveřejněné alokované stránky po selhání
faultu a zohlednit synchronní kopírování jádra z/do jinak platné
nepřítomné stránky. Sdílená RO souborová cache a následný zápis
zůstávají samostatné milníky. Skutečná kvalifikace bootu, page faultu
a souborového mmap v QEMU je stále nutná.

## Řídký anonymní inventář a rollback publikace

Běžný dynamický anonymní region nyní může v inventáři obsahovat NULL
sloty bez přisvojení fyzického rámce. Živý inventář kontroluje, že u
takového slotu neexistuje účinné mapování; oddělený inventář uvolnění
počítá pouze skutečné reference. Fork zachová hranice regionů i prázdná
místa (včetně úplně prázdného regionu) a převede pouze kopírované
přítomné anonymní rámce. INIT a boot-service anonymní regiony zůstávají
plně residentní.

Společný anonymní page fault alokátor již nealokuje nevyužitý fyzický
rámec, pokud již přítomná stránka nevyžaduje COW. Pro nativní uzavřený
běžný soukromý anonymní region se při opakované kontrole přítomné
paměti ověřuje skutečné zapisovatelné mapování; stránka se nealokuje
ani znovu nezveřejňuje. Selhání alokace odstraní dočasná metadata;
selhání publikace před vrácením rámce a metadat ověří, že list zůstává
nepřítomný. Nejisté vlastnictví se nikdy nerecykluje.

Host regrese pokrývá 32 cyklů řídkého inventáře/fork/uvolnění a
32 cyklů anonymní alokace/publikace/rollback/opakování s UBSan i bez
něj. Skutečné jednotky regionu a anonymního alokátoru se přeložily
do ELF32 a ELF64 (IPC56/120). Stávající regrese topologie, převodu
vlastnictví, uvolnění, souborového vlastnictví a page faultu procházejí.

Veřejné lazy mmap zůstává vypnuté. Nativní dispatcher zatím odmítá
odložené obnovení kernel callu; současné kontroly kopírování PM/VFS/TTY/MFS
a přechodná evidence grantu vyžadují mapování před kopírováním.
Stále je třeba omezená transakce platného požadavku kopírování s přesnou
opětovnou kontrolou při obnovení; nepřítomná stránka nesmí být
považována za úspěšné kopírování nebo neomezené přidělení mapování.
Sdílené souborové mmap ani zápis zpět tento krok nepovoluje.

## Uvolnění paměťových požadavků jádra před předáním a během obsluhy VM

CI [#133](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53223760268)
na df9d1574c2c7d37b5eea241a4f40d0aa4f3fdcc2 skončilo chybou v obou
profilech, ale na různých místech. IPC56 dosáhlo archivního a
instalačního RAM-root testu, zaznamenalo
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED` a `ARCHIVEQA_INSTALL_MFS_OK`.
IPC120 skončilo ještě před spuštěním rozšířeného archivního kořene:
MEMORY potřebovalo 2241 stránek ELF/stack + 64 stránek haldy při
dosavadním manifestu 2304 stránek.

Čekající paměťový požadavek jádra začíná s prázdným výsledkem.
VMSUSPEND jako výsledek má pouze požadavek skutečně odebraný z
kernelové fronty pro doručení VM. Ještě před aplikací IPC filtru
jádro ověřuje celý endpoint cíle i jeho živý stav: zaniklý cíl
znamená odebrání požadavku a EFAULT původnímu žadateli. Ostatní
požadavky zachovávají filtr i pořadí. Odpověď na dosud nepředaný
nebo již dokončený požadavek se odmítne beze změny jeho stavu.
Po odebrání či zrušení nezůstává odkaz na kernelovou frontu.
Již předaný požadavek může vrátit běžnou chybu, pokud cíl skončil
před dokončením. VM rovněž ověřuje životnost přesného žadatele a
cíle před zahájením paměťové kontroly či pokračováním čtení;
pro ukončujícího se žadatele už nezačne nové mapování. Dosavadní
autorizace endpointů, IPC filtrů a kernel callů zůstává zachována.

Rozšířený `test_vm_file_io_completion.sh` spouští skutečná těla
fronty, suspendu, úklidu a dokončení v 32 životních cyklech pro
legacy i nativní model, s UBSan i bez něj. VM má 448 legacy a
480 nativních případů callbacku/předání v každém sestavení,
včetně běžné chyby I/O a ukončení žadatele i cíle. Lokálně prošly
také host regrese FIFO/VFS, vlastnictví cache/COW, nativního page
faultu, topologie fork a uvolnění po exec. Čtyři změněné produkční
jednotky se přeložily proti odděleně připraveným cílovým hlavičkám
do ELF32 IPC56 a ELF64 IPC56/120 objektů (12 objektů host GCC modelu).
V obou nativních profilech prošlo i částečné slinkování kernel core
a relokovatelné slinkování VM/libsys/libexec. Jde o host fixture,
nikoli nativní obnovení odloženého kernel callu. Brány mmap
uzavřených kořenů i lazy alokace jsou beze změny.

Pro samostatnou velikostní překážku IPC120 se při sestavování
plného kvalifikačního RAM kořene nyní použije kopie služby MFS
zbavená symbolů stejně jako ostatní služby v souborovém systému.
Původní samostatný boot modul se nemění. Zůstává 24 volných
bloků MFS, 64 stránek haldy, nezávislé sady archivních a
instalačních nástrojů, limit 2304 stránek i celkový limit loaderu.
Nový hostitelský C checker ověřuje shodné ELF64 programové
hlavičky a obsah segmentů kromě neruntime polí tabulky sekcí
ELF. Běžný a UBSan test přijme standardně stripovaný program
a odmítne změněné či zkrácené runtime segmenty. Skutečná hostitelsky
slinkovaná MFS služba je v obou nativních profilech zmenšena ze
144408 na 117488 bajtů (36 na 29 datových bloků MFS) při shodě
geometrie a obsahu segmentů. Rozšířené boot obrazy samotné vyžadují
další ověření v CI. Dokončení SATA
ani mmap tím zatím nelze tvrdit.

## Transakční výměna soukromé stránky a opakování požadavku

CI [#134](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53225521719)
(258d599702d56f897f6989ec86805c45735f52c7) již překonává velikostní
překážku archivního kořene IPC120: oba profily IPC56 a IPC120
spouštějí rozšířené archivní testy a dosáhnou samostatné instalační
kontroly RAM kořene. Oba stále hlásí `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`
a `ARCHIVEQA_INSTALL_MFS_OK (mmap failed; installer not qualified)`.
Instalátor ani nativní sdílené souborové mapování nejsou kvalifikovány.

Běžná COW cesta VM nyní kopíruje do nezávislé kandidátní stránky,
vynuluje soukromý konec souborové stránky před zveřejněním a drží
původní regionovou referenci do úspěšného nahrazení jediného listu.
Při chybě alokace, fyzického kopírování, vynulování nebo zápisu
stránkové tabulky se odstraní pouze kandidát; rezidentní předchůdce
zůstává vlastněn. Dokončená COW hlásí vnitřní zveřejnění `map_pf`,
které neprovádí druhý zápis listu. Při chybě zveřejnění dosud
nerezidentní anonymní nebo souborové stránky se backing vrací až po
ověření nepřítomnosti listu. Jednorázový záznam souborové cache se
uvolní před alokacemi COW, které by mohly samy uvolnit jeho metadata;
mapování si ponechává vlastní fyzickou referenci. Stávající anonymní
sdílený region uchová zástupný blok do skutečného vyřešení zdrojové
stránky, takže při chybě její alokace neodkazuje úklid na uvolněnou paměť.

Host fixture používá skutečná těla `map_pf`, fyzických bloků, COW a
cache s řízeným adaptérem souborového faultu. Ověřuje 32 cyklů šesti
různých chyb (alokace rámce, bloku a pomocných metadat, kopie,
vynulování konce, zveřejnění listu), následnou úspěšnou výměnu a
nezávislé uvolnění cache a mapování. Skutečné tělo anonymního
sdíleného faultu projde 32 chybami alokace zdroje, i s již rezervovanou
nerezidentní zdrojovou stránkou. Prošly běžné i UBSan varianty, test
anonymního zveřejnění a host test nativního datového faultu.
Produkční jednotky VM `pb`, `region`, `mem_file`, `mem_anon` a
`mem_shared` se přeložily proti hlavičkám ELF32 IPC56 a ELF64
IPC56/120. Jde o host testy, nikoli spuštění na cílovém MINIXu.
Omezené mapování uzavřeného nativního kořene stále odmítá výměnu
přítomného listu i uživatelský alias cache; autorizované vlastnictví
více listů a přesná obnovitelná transakce kernelového kopírování
zůstávají podmínkami otevření bran nativního mmap.

## Meze IPC požadavku cache a kvalifikace pomocí Clang

Kandidátní cross-toolchain [#30](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53223760341)
na df9d1574 selhal ve skutečném překladu Clang: `mem_cache.c` za
`-Werror` porovnával osmibitové IPC pole stránek s hodnotou 1024.
Server nyní ověřuje stejný 1024stránkový limit v rozšířeném typu,
beze změny kontrol endpointu a vlastnictví cache. Společný libsys
encoder map/set/forget odmítne nekladné, nezarovnané a více než
255stránkové velikosti před uložením do osmibitového pole. Uspořádání
IPC ani limit jádra se nemění; dříve se 257 stránek mohlo tiše
změnit na jednostránkový požadavek. Host fixture se skutečnou deklarací
IPC a encoderem ověří každý platný počet stránek (1–255) pro všechny
tři příkazy a 30 chybných požadavků bez IPC; běžně i s UBSan.
Obě skutečné jednotky se přeložily do ELF32 IPC56 a ELF64 IPC56/120
s `-Wtype-limits -Werror` v hostitelském GCC modelu. Ještě je nutná
následná skutečná kvalifikace cross-toolchainu Clang.
Kandidátní workflow nově sleduje i tyto dvě přesné cesty, aby opravený
cache ABI znovu ověřil skutečný cross překladač.

## Nezávisle počítané nativní aliasy cache

Skutečný cross-toolchain [#31](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53227696735)
prošel na 8ca515b2d3f92d1f730e210c5d1e8971f2a068ab. Na témže commitu
runcom [#136](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53227696796)
v obou IPC profilech provedl nativní archivní kvalifikaci, ale stále
selhal na `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. Kontrola MFS RAM kořene
prošla; instalátor zůstal nekvalifikovaný.

Nativní jádro má nyní vedle bitů výhradního listu a pinu MFS cache
nezávislý počet uživatelských listů pouze pro čtení každého fyzického
rámce. Nová jednostránková operace pouze pro VM vkládá skutečný list
USER, pouze pro čtení a NX, do omezené uživatelské arény přijatého
běžného dynamického procesu. Požaduje připnutý MFS rámec a buď
stávající synchronní příjem od VM, nebo přesný doručený uživatelský
fault čtení nepřítomné stránky pro cílový endpoint a kořen. Přítomné
listy, nepřipnuté rámce, fault zápisu, přetečení čítače i chyba alokace
jsou odmítnuty bez zveřejnění reference. Zápis do uzavřeného nativního
kořene ve VM navíc vyžaduje živý souborový region, referenci
deskriptoru, shodný fyzický blok cache a žádné nulování konce stránky.
Běžné odmapování i úplné uvolnění kořene při exec/exit nyní započítává
každý alias pouze pro čtení, včetně více listů téhož rámce v kořeni.
Zachovává nezávislé vlastnictví MFS/cache i dalších čtenářů; rámec
je opět dostupný až po zániku všech tří typů vlastnictví. Čítače
zabírají 2 MiB BSS jádra pro stávající 4GiB fyzický limit alokace
a nepřetékají. Uspořádání IPC struktur ani cesta i386 se nemění.

Lokální běžné a UBSan fixture používají skutečná těla zveřejnění a
uvolnění v jádře s řízenými operacemi stránkových tabulek: 32 cyklů
mapování/odmapování aliasů včetně dvou aliasů a hromadného odmapování,
32 případů uvolnění kořene se zachováním dalších čtenářů/vlastníků
cache a 64 cyklů nezávislých rolí včetně naplnění čítače. Prošly i
stávající případy soukromého zveřejnění a dokončení uloženého faultu.
Skutečné produkční jednotky jádra a VM se přeložily a slinkovaly
relokovatelně v oddělených host-GCC kořenech ELF64 IPC56 a IPC120.
Tyto lokální testy nedokládají cílový běh ani úplné nativní
`MAP_SHARED`; stále je nutná skutečná kvalifikace cross-toolchain/QEMU.

Veřejná brána souborového mmap uzavřeného kořene zůstává záměrně
uzavřena. Samotná nová operace jádra nezajišťuje identitu souboru,
koherentní opětovné využití MFS cache, opakované rezidentní čtení,
fork souborových regionů, soukromou kopii/výměnu, EOF/truncate ani
zápis změněných stránek. Zbývá i přesné obnovení odložených kernelových
paměťových operací. To jsou podmínky otevření veřejné brány mmap a
instalace na SATA. Změna nedokládá čistou SATA instalaci ani restart
pouze z disku.

## Runcom #137: nezávislé linkování EFI fixture a ověřování rezidentní cache

Runcom [#137](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53269979156)
na c09de3cc868e4faf231548ddc8fac48473ddcf21 selhal v obou IPC
profilech. Nativní login, UID, práce s RAM soubory i domovský adresář
archivního testu prošly; `ARCHIVEQA_FILE_MMAP_FAILED_SHARED` a marker
nekvalifikovaného instalačního MFS zůstávají. Oba běhy navíc samostatně
selhaly při linkování izolovaného EFI boot-only VM fixture: `pt_writemap`
odkazuje na `mem_type_cache` a `mem_type_mappedfile`, ale tento fixture
nemá filesystem ani souborové regiony. První chybějící symbol se objevil
již v runcom #136. Fixture nyní definuje rozdílné identity typů bez
callbacků či backing paměti; produkční link dál používá skutečné
`mem_cache.c` a `mem_file.c`. Žádný guest test není odstraněn.
Stávající cesta `AMD64_TRANSFER_BUILD_ONLY=yes` před opravou lokálně
reprodukovala linkovací chybu v obou profilech a nyní úspěšně linkuje
skutečné firmware-test jádro, VM i EFI aplikaci. Nejde o výsledek QEMU.

Nativní zápis RO/NX cache listu nově nejprve ověřuje přesný existující
uživatelský list podle přijatého kořene jádra, fyzické adresy, ochrany
a nenulového čítače čtenářů. Ověření nemění stránkovou tabulku,
nevytváří referenci ani nevyžaduje nový fault. Podporuje tak opakované
rezidentní čtení i po zániku nezávislého pinu cache. Skutečně nepřítomný
list dál vyžaduje připnutý blok cache VM a původní autorizované
zveřejnění; jiný backing či ochrana neumožní přepsání listu. Lokální
běžné a UBSan testy ověřují opakované ověřování, odmítnutí nepřítomného
listu, nesprávného rámce, ochrany, volajícího a neplatného kořene i
identitu po nezávislém unpin. Brána nových souborových mapování zůstává
uzavřena do dokončení skutečné koherence, fork/COW, obnovení odložených
operací kernelu a plné kvalifikace. Úspěch SATA instalace není doložen.

## Runcom #138: diagnostika sestavení a statistiky VM

Runcom [#138](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53272092880)
na 730e021e87f0851e3c0ab26febd4fbe43d73f818 selhal v obou IPC
profilech. Nezávislý firmware fixture se již linkuje a vykonává
očekávané negativní kontroly; OVMF dosáhne skutečného login promptu
vývojového ISO s RAM-root. Archivní test stále selhává na
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED`; samotná funkčnost MFS není
kvalifikací instalátoru. Panic VM s neplatným vstupním bodem a odmítnutí
chybějícího modulu jsou záměrné stávající negativní kontroly, nikoli
paniky produkčního bootu.

* Prázdná nespustitelná GNU-stack metadata v produkčních MINIX x86
  assemblerových zdrojích a generovaném ELF objektu MFS RAM disku
  řeší hlášené chybějící poznámky a odvozená varování o spustitelném
  zásobníku přímo na vstupu linkování, nikoli potlačením varování či
  přepsáním politiky linkeru. Instrukce a ABI i386 se nemění.
  Kontrola skutečných assemblerových zdrojů a RAM disku prošla lokálně
  v obou staged SDK profilech (24 ELF32 a 23 ELF64 assemblerových
  vstupů v každém, shodná data RAM disku a výchozí RW/NX zásobník).
* MFS/PFS opakovaně hlásily selhání získání statistik VM a zvolily
  1024 bufferů. Nativní VM_INFO nově vrací skutečných pět souhrnných
  čítačů uvnitř stávající IPC zprávy, bez kopírování mezi adresními
  prostory do filesystemu. Stávající autorizace VM_INFO a ověření
  endpointu platí dál, původní požadavek s ukazatelem a ABI i386
  se nemění. Obě IPC šířky prošly host fixture skutečných těl volání
  s UBSan i bez něj, včetně neúspěšných/neplatných odpovědí,
  neplatného endpointu a nenulové výplně požadavku. Pokud bude náhradní
  hodnota stále nutná, hlášení filesystemu nově obsahuje vrácenou
  chybu VM. Skutečné C jednotky statistik VM a cache filesystemu
  se přeložily jako ELF32 i ELF64 pro oba staged SDK; produkční VM
  support link gate a kontroly architektury/string manifestu prošly.
  Původní logy její kód neuváděly; potvrzení nativního
  přenosu a velikosti cache je nutné na cílovém systému.
* Vývojové ISO nově zpřístupňuje stejnou EFI aplikaci a moduly loaderu
  v ISO filesystemu jako ve vložené ESP; řeší varování xorriso o
  chybějícím EFI/BOOT. Tvorba média ověřuje kontrolní součty
  extrahovaných souborů i přesný readback vloženého FAT16 obrazu.
  Syntaxe skriptu prošla lokálně; prostředí nemá xorriso ani QEMU,
  takže skutečné sestavení ISO a firmware boot změny musí ověřit CI.
  Jde nadále výhradně o vývojové RAM-root médium.

Skutečná dynamická transakce služeb RS stále končí ENOTSUP (-86).
Náhradní datum RTC, selhání block skriptu devmand, chybějící
/sys/events a zařízení RNG nejsou pouhá kosmetická varování.
Vyžadují dokončení autorizovaného zveřejnění služeb a životního cyklu
zařízení. Tyto odmítací podmínky ani brány nativního souborového mmap
a instalace na SATA nebyly odstraněny.

## Runcom #139: poziční demand I/O a chyby zveřejnění cache

Runcom [#139](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53274010511)
na 87a723b3b50b6afe6a14a3d4407afbbc4eecadca selhal v IPC56
i IPC120 na `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. MFS prošlo,
stav instalátoru byl 2. Nezávislé kontroly BIOS transferu,
skutečného BIOS kernelu, EFI i vývojového USB/ISO vrátily 0.
OVMF nastartovalo vývojové médium až k přihlášení a shellu
z RAM-root (UID 1001). Předchozí diagnostika statistik VM
a EFI rozložení ISO se již neobjevuje, kontrolní součty médií
souhlasí. Zůstalo sedm linkovacích varování GNU-stack v každém
profilu (včetně odvozeného libc prefixu getty). Nejde o instalaci
na SATA.

* FDIO požadavek VM nyní čte explicitní offset pod jediným zámkem
  filp, bez seeku či změny společné pozice deskriptorů dup/fork/VM.
  VFS ověřuje režim čtení, typ souboru a reprezentovatelný rozsah;
  bloková zařízení zachovávají stávající serializaci. Odpověď PEEK
  s nulovým či nadměrným počtem bajtů nově vrátí chybu, platný
  krátký konec souboru je povolen.
* Skutečné demand peek cesty LMFS/MFS a ext2 předávají chyby
  alokace bufferu, čtení disku a zveřejnění cache namísto falešného
  úspěchu či paniky v těchto cestách. Běžné demand čtení MFS také
  předává chyby. Běžný buffer při neúspěšném zveřejnění zůstane
  připraven k opakování; jednorázová stránka díry se explicitně
  nuluje a vyřadí. Obecný FS driver nezveřejní neexistující stránku
  za EOF, ověřuje počet bajtů a vynuluje platný neúplný konec.
* Zbývající hlášené vstupní assemblerové objekty (setjmp/sigsetjmp,
  floor a obě varianty memcmp) mají nespustitelná metadata zásobníku
  bez změny instrukcí či vynucení politiky linkeru. Lokální testy
  assembleru prošly pro 30 ELF32 a 28 ELF64 vstupů v každém SDK.

Lokální výsledky: 32 životních cyklů v každém režimu tří nových
host fixture skutečných částí VFS pozičního peeku, zveřejnění LMFS
a obecného FS driver peeku (běžně i s UBSan). Skutečná MFS fixture
čtení/zápisu pokrývá EOF, díry, chyby alokace/čtení/zveřejnění
a opakování; běžné a ASan/UBSan testy prošly pro oba staged profily
(lokální LeakSanitizer vypnut pouze kvůli nekompatibilitě s ptrace,
CI nastavení se nemění). Všech osm změněných produkčních C jednotek
VFS, MFS, ext2, LMFS a FS driver se přeložilo jako ELF32 i ELF64
v obou SDK s `-Wformat -Werror`. Produkční VM support link gate
prošel v obou profilech s host-model sestavením. Host test mmap
ověřuje také zachování pozice deskriptoru po přístupu do mapování.
Jde o lokální kompilaci/linkování a fixture, nikoli nativní boot
nové revize. Zbývá opětovné připojení/koherence sdílené cache
s živými čtenáři, fork/COW souborových mapování a autorizované
obnovení odložených kernel-copy operací; brány veřejného mmap a
instalace zůstávají uzavřené. RS ENOTSUP a odvozená varování
zařízení zůstávají.

## Potvrzení metadat po odpojení začátku regionu

Běžné odpojení začátku souborového regionu musí zachovat offset souboru,
dokud nejsou odstraněny příslušné listy stránkové tabulky. Callbacky
zmenšení začátku pro anonymní, cache a souborovou paměť nyní provádějí
pouze neomylné potvrzení metadat až po úspěšném odpojení a před zánikem
starých referencí. Nepodporované zmenšení začátku je stále odmítnuto
před jakoukoliv změnou. Izolovaný hostitelský test spouští skutečnou
funkci odpojení regionu a callback offsetu nad lokálními strukturami,
včetně neúspěšného odpojení a ponechané rezidentní či lazy stránky.
Běžný mmap test navíc mapuje dvě stránky, čte pouze první, zavře původní
deskriptor, odpojí první stránku a před uvolněním druhé ověří její obsah
proti původnímu offsetu souboru. Hostitelské testy běžně i s UBSan prošly;
skutečné společné objekty VM se přeložily jako ELF32 a ELF64 s oběma
profily IPC. Změna nepovoluje veřejné nativní mmap; koherence sdílené
cache, fork/COW a životní cyklus uvolňování zůstávají samostatnými
předpoklady. Nativní boot a instalační brána čekají na ověření.

## Evidence metadat odložených adresních prostorů

Odložený adresní prostor po exec drží reference regionů a souborů až do
jejich uvolnění stávající cestou. Diagnostická evidence nyní prochází
běžné aktivní záznamy procesů i platné odložené prostory; nezahrnuje
nezveřejněný nativní exec staging. Předchůdce je pro tuto evidenci viditelný
až po převedení aktivního záznamu procesu. Během úklidu zůstávají jeho
dosud neuvolněné regiony započítány i po odpojení kořene. Evidence
souborových referencí a počty mapování fyzických bloků ve VM používají
stejný průchod obrazy pouze pro čtení. Dosavadní diagnostika živých PTE
ani výpis mapování se nad odloženými prostory nespouštějí. Běžný vlastník
cache představuje jednu další referenci nezávislou na seznamu mapování.
Izolovaný hostitelský test skutečných těl funkcí evidence a uvolňování
prošel 128 běžnými cykly v každém režimu, bez UBSan i s ním. Ověřuje obě
pořadí uvolnění, cache i bez cache, stabilní prázdný slot, právě jedno
závěrečné rezervované zavření souboru a žádnou kontrolu živých PTE nad
odloženým prostorem. Chování jádra, brána veřejného nativního mmap a
kontroly výhradního vlastnictví se nemění. Skutečná nativní kvalifikace
zatím čeká.


### CI #141: přesná diagnostika souborového mapování instalátoru

Oba profily IPC56 a IPC120 v CI #141 selhaly na stejném potvrzení
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. Vývojové ISO i USB nabootovaly
do přihlášení, prošel archivní test i kontrola zásobníků statických služeb.
Samostatný test MFS prošel. Původní první fáze společného mapování
nerozlišovala odmítnutí volání `mmap()` od nesouladu obsahu a neuchovávala
errno. Kontrola zdrojového kódu ukazuje, že uzavřené nativní uživatelské
adresní prostory úmyslně povolují jen stávající anonymní mapování;
podmínkou zůstává dokončení životního cyklu souborového mapování.

Test instalátoru nyní zaznamenává pevnou fázi před každým běžným
voláním či přístupem, zvlášť volání a čtení sdíleného mapování, soukromé
mapování, close, fork, exec, COW a unmap. Při skutečném selhání systémového
volání hned zaznamená kladné číselné errno, odděleně od nesouladu obsahu;
samostatně zaznamená návratový stav procesu. Přerušení při čtení zachová
poslední fázi bez vymyšleného errno. Host si ponechává pouze celé řádky
povolených fází a omezená kanonická čísla po potvrzení selhání mmap;
ostatní sériový výstup se neuchovává a selhání se nemůže změnit v úspěch.
Testuje se běžné mapování hostitele i řízený návrat nedostupného API,
skutečný shellový klasifikátor a konzolová cesta. Jde pouze o diagnostiku;
produkční podmínky se nemění.

## CI #142 a typovaná evidence zapůjčených souborových referencí

[CI #142](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53284711312)
v obou profilech IPC56 a IPC120 potvrdilo odmítnutí běžného sdíleného
souborového mapování jen pro čtení již ve fázi `SHARED_CALL`, před
prvním přístupem, s errno 86 (`ENOTSUP`). MFS samostatně prošel,
instalátor zatím není kvalifikován. Samostatný běh cross-toolchain #35 prošel.

Nativní VM nyní samostatně eviduje metadata běžných souborových slotů
pouze pro čtení. Rezidentní pozorování obsahuje identitu souboru, offset
a fyzický blok; stabilní prázdný slot zachovává jen soubor a offset.
Existující reference čtenářů zůstávají pozorovatelné i po uvolnění
nezávislého vlastníka cache. Běžná nativní kontrola výhradních rámců
před fork/exec/exit nově nejprve získá ověřený počet zapůjčených slotů.
Další souborové reference téhož bloku se porovnávají podle zařízení,
inode a offsetu, nikoli podle deskriptoru či ukazatele. Přítomnost
souborového slotu stále znamená ENOTSUP; brána veřejného mmap,
kontroly vlastnictví i autorizace jádra zůstávají nezměněny. Ukazatele
metadat platí jen během serializovaného pozorování.

Stávající fixture topologie fork nyní ověřuje skutečné funkce evidence
zapůjčených slotů i kontroly výhradního vlastnictví nad běžnými živými
a odloženými pohledy, stabilním prázdným slotem, odlišným offsetem,
ekvivalentními nezávislými deskriptory a zachovanými pohledy po uvolnění
vlastníka cache. Všech 64 pozorování i dosavadních 32 řídkých anonymních
cyklů, 16 etap rollbacku alokace a pět transakcí smíšeného vlastnictví
prošlo na hostiteli běžně i s UBSan. Identita listů v jádře, koherence
při opětovném připojení cache, fork/COW a odložený I/O jádra stále
vyžadují samostatnou kvalifikaci. Úspěch skutečného nativního mmap
ani instalace SATA není doložen.

## Náhrada kanonické cache a opětovné připojení zapisujícího MFS

Nativní MFS rezervuje nový uzel cache před odstraněním kanonického
záznamu zařízení a offsetu. Alokace může vyřadit pouze cache záznamy,
proto po rezervaci znovu vyhledáme původní klíč. Záznam držený čtenáři
souboru se nenahrazuje ani nepřejmenovává a odmítnutý dotaz vrací EBUSY
namísto chybějícího bloku. Rollback kandidáta ponechává původního
vlastníka. Libsys vrací přesný stav a nativní LMFS nevytváří duplicitní
buffer pro čtení či přepis drženého bloku. Dotaz NO_READ pouze podle
zařízení nemůže obnovit mapování bloku drženého čtenáři; běžný dotaz
na blok pouze v cache stále odpojí dočasné mapování a užije nový buffer.
Historické cesty ponechávají původní rozhraní.

Pro přesně odpovídající inode a offset a živé běžné reference souboru
pouze pro čtení může VM požádat o obnovení jediného zapisujícího MFS.
Jde o samostatnou transakci jádra pouze pro VM, která zachovává kontroly
existujícího autorizovaného kořene MFS, čekajícího IPC, omezené oblasti
cache, nepřítomného cílového listu a nezávislého pinu. Vyžaduje navíc
nenulový počet evidovaných čtenářů a nepřítomnost zapisujícího vlastníka.
Operace pro blok pouze v cache a výhradní anonymní mapování zachovávají
svá pravidla. Obnovení nechává stávající RO/NX pohledy beze změny;
nepřípustný nebo neúspěšný pokus vrací EBUSY a nevytváří druhý
kanonický blok.

Testy skutečných hostitelských funkcí prošly 32 cykly kanonické cache
a 32 cykly opětovného připojení zapisujícího MFS v běžném režimu i pod
UBSan. Stávající testy LMFS prošly v legacy i native konfiguraci včetně
stavu zachovaných čtenářů. Skutečné objekty VM cache, regionu, libsys
a LMFS se sestavily jako ELF32 i ELF64 pro oba profily IPC; změněné
části jádra i tabulky stránek VM jako ELF64. Jde o implementovanou
samostatnou transakci zapisující cache, nikoliv povolení veřejného mmap.
Nativní ověření, dokončení fork/COW, odloženého I/O, invalidace souboru,
autorizovaného životního cyklu ovladačů a instalace SATA stále čeká.

## Přesný soukromý souborový COW a kontrola živých zapůjčených listů

Rezidentní soukromá souborová stránka nejprve představuje odkaz na
cache pouze pro čtení bez vykonávání. Při doručeném běžném uživatelském
výpadku ochrany při zápisu VM připraví kopii kandidáta a nemění
předchůdce. Nativní jádro má nyní samostatnou jednostránkovou transakci
COW oddělenou od běžného mapování chybějící stránky. Ověří přesný
přijatý kořen běžného uživatele, doručený výpadek při zápisu a adresu,
původní přesný rámec RO/NX s evidovaným čtenářem a dostupnost nového
výhradního rámce. Náhrada listu je atomická; až po úspěchu se nový
soukromý RW/NX rámec eviduje jako vlastněný a reference čtenáře starého
listu se uvolní. Další čtenáři, zapisující filesystem a nezávislý pin
cache zůstávají beze změny. Při neúspěchu se vlastnictví předchůdce
ani kandidáta nemění; stávající transakce VM následně potvrdí
soukromou referenci nebo uvolní nezveřejněného kandidáta. Odložené
kernelové paměťové operace ještě vyžadují vlastní protokol obnovení.
Brána veřejného souborového mmap se nemění.

Před běžným nativním fork/exec VM ověří typovanou evidenci zapůjčených
listů proti původnímu přijatému živému kořeni pomocí dosavadního
přesného ověření listu pouze pro čtení, nebo ověření nepřítomnosti
stabilního prázdného slotu. Dočasné ukazatele metadat po serializované
kontrole odstraní. Kontrola výhradního vlastnictví stále odmítá
souborové sloty: před uvolněním starých zapůjčených referencí musí
existovat trvalý doklad propojující živé pozorování s přesným
potvrzením ukončení kořene. Odložené kořeny se nekontrolují ani
nespotřebovávají jejich reference.

Hostitelská fixture skutečných částí jádra prošla 32 běžnými cykly
COW bez UBSan i s ním včetně neúspěchu při nedostatku prostředků,
následné soukromé náhrady, zachování dalšího čtenáře a MFS a závěrečného
unmap. Stávající fixture topologie prošla 64 běžnými kontrolami
zapůjčených referencí s přesným ověřením živého kořene. Změněné nativní
ELF64 jednotky jádra a VM se sestavily pro oba profily IPC56/120.
Jde o lokální testy a sestavení, nikoli o nativní kvalifikaci mmap
v QEMU nebo instalaci SATA.

### Typovaná inventura předchozího obrazu před nativním exec

Omezená skalární inventura rozlišuje stránky konstrukčního obrazu, běžné
soukromé anonymní stránky, soukromé souborové stránky po COW, vypůjčené
rezidentní souborové stránky a souborové díry. Díra zachovává identitu
souboru a offset, ale nevlastní fyzický rámec. Anonymní díra nadále není
vlastněnou stránkou. Běžný exec porovnává výhradně vlastněné skalární položky
se stávajícím nezávisle ověřovaným vstupem kernelové transakce. U souborových
položek se kontroluje skutečný kořen, identita vypůjčené stránky pouze pro
čtení, přístup k soukromé COW stránce a nepřítomnost díry; pouhá kontrola
přístupu neprokazuje fyzickou identitu. Žádná souborová položka se nevynechává
s cílem povolit starou výhradní transakci. Normální a UBSan testy ověřují 64
životních cyklů aktivní a odpojené evidence bez uvolňování vlastníků.
Inventura není potvrzení odpojení kernelem: trvalý nezávislý doklad odpojení,
fork a exit, povolení nativního mmap a kvalifikace SATA zůstávají otevřené.

Kernel nezávisle klasifikuje výhradní a vypůjčené stránky předchůdce podle
vlastních rolí fyzických rámců. Omezený jednobajtový záznam role na stránku
uchovává společně s přesným potvrzením VA/PA/oprávnění během běžného exec.
Před uvolněním původního kořene se role znovu ověří; SYS_CLEAR používá stejnou
okamžitou typovanou kontrolu a uvolnění. Starý výhradní exec nadále odmítá
vypůjčené role před publikací. Souborové identity patří do VM/VFS/MFS,
nikoli do kernelu. Hostitelský test skutečného zdroje ověřuje 32 smíšených
běžných cyklů se zachováním samostatného vlastníka cache a dalšího čtenáře.
Nejde o povolení nového uživatelského mmap ani o kvalifikaci SATA.

Společný omezený VM žurnál rezervuje přesné skalární položky předchozího
obrazu před stávajícím výhradním exec. Souhrnná kapacita je čtyřnásobkem
kapacity inventury stránek, nikoli plná inventura pro každý proces. Při
běžném nedostatku místa zůstane původní obraz beze změny; při selhání commit
se rezervace uvolní. Normální odklizení i ukončení procesu před uvolněním
předchůdce porovnají endpoint, starý kořen a všechny skalární položky;
žurnál se uvolní až po stávajících kontrolách a skutečném uvolnění. Model
ověřuje 64 cyklů rezervace, rollbacku, opakovaného použití a nezávislé
souběžné záznamy, včetně běžného vyčerpání kapacity. ELF64 objekt pagetable
zvětšuje BSS přibližně o 254 KiB. Samostatné potvrzení dokončeného vyřazení
kernelem a souborové fork/exec/exit zůstávají podmínkou povolení mmap.

Výhradní transakce exec nyní předává přesný původní kořen, monotónní
identifikátor transakce a očekávané role stránek. Kernel stále nezávisle
kontroluje vlastní snímek a žurnál rolí před publikací. Omezené skalární
potvrzení dokončení pro konkrétní slot přetrvá finální SYS_EXEC i následné
SYS_CLEAR; důvěryhodný VM ověřuje oba kořeny, přesnou generaci endpointu,
transakci a počty rezidentních rolí. Běžný úklid potvrzuje až po uvolnění
ověřeného původního obrazu; při ukončení VM zkontroluje obě potvrzení
před uvolněním kteréhokoli obrazu a potvrdí nejprve dokončený exec, potom
exit. Žádné potvrzení nedává přístup k paměti ani právo mapovat.
Výhradní inventura i omezení souborového mmap zůstávají beze změny.
Testy skutečných hostitelských zdrojových funkcí ověřují běžné potvrzení
a 32 běžných ukončení s nevyřízeným dokončeným předchůdcem exec, včetně
VM žurnálu a pořadí uvolnění, běžně i pod UBSan. Nativní QEMU mmap a SATA
zatím nejsou ověřeny.

Nativní transakce exec nyní používá bariéru VFS callbacků konkrétního
obrazu. Před přípravou vyžaduje, aby pro přesný endpoint nečekalo
FDLOOKUP/FDIO; během bariéry nelze zařadit nový takový požadavek daného
endpointu. Synchronní nativní běžný fork ověřuje stejné zklidnění.
Chyby přípravy a potvrzený abort bariéru uvolňují po rollbacku; úspěšný
exec až po publikaci nového obrazu a metadat zachovaného předchůdce.
Ostatní endpointy a rezervované FDCLOSE zachovávají pořadí FIFO.
Obsazený cíl dostane běžnou chybu namísto čekání ve VM, když VFS může
čekat na VM. Exit nadále využívá stávající kontroly přesného endpointu
a VMF_EXITING a FIFO rezervovaných uzavření; nepřidává se nový
selhávající VM_WILLEXIT. Test skutečné fronty a fdref prošel 64 běžnými
cykly přechodu v každém host modelu IPC 64/128 bajtů, normálně i pod
UBSan, včetně čekajících a aktivních FDIO/FDLOOKUP, dokončení callbacku,
nezávislého čtení a uzavření. Skutečná koordinace abortu zachovává
bariéru při čekání na kernel a uvolňuje ji po úklidu přípravy. Veřejná
brána nativního souborového mmap ani oprávnění fork mapování se nemění.

### Připojení cache při nedostatku metadat (po CI 150)

CI 150 na `5c7dadd2ca4ea4e4c337ad5b08356b5c3b555978` v IPC56 i IPC120
ověřilo nativní boot BIOS/UEFI, přihlášení UID 1001 a RAM archiv. Oba
guesty hlásí `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`,
`ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL` a `ARCHIVEQA_FILE_MMAP_ERRNO_86`
(ENOTSUP), tedy odmítnutí při samotném volání mmap, nikoli úspěšný lazy
fault. Úspěch host kontroly kontraktu není důkaz funkčního nativního mmap
ani instalace ze SATA.

Prefill souborového regionu i připojení cache filesystemu nyní rezervují
metadata fyzického regionu před použitím ukazatele na stránku cache.
Alokace slabu totiž může vyřadit stránku vlastněnou pouze cache včetně
jejího záznamu. Prefill používá první vyhledání jen jako nápovědu a po
alokaci backing vyhledá znovu; zmizelá či jednorázová stránka zůstává
nerezidentní. Připojení cache filesystemu nejprve rezervuje prázdný slot
regionu a při selhání alokace nebo publikace mapování region uklidí.
Nativní LMFS dovoluje náhradní nový buffer jen při skutečném nenalezení
nebo nepodporované službě cache, nikoli při ENOMEM, EIO či jiném selhání
připojení. Nedostatek paměti tak nemůže napodobit nepřítomnost živého
kanonického backingu.

Lokální host testy provádějí produkční správu metadat, vyřazení cache,
mapování a stavové cesty LMFS s náhradní hranicí tabulek stránek:
32 cyklů pro každý případ normálně i pod UBSan, včetně vyřazení při obou
alokacích slabu, neúspěšné alokace, selhání publikace listu, jednorázových
stránek, zachování kanonických čtenářů a běžné náhradní alokace. Dosavadní
regrese COW, rollbacku sdíleného zdroje a šířky IPC cache zůstávají.
Čtyři upravené produkční C jednotky byly přeloženy GCC do ELF32/ELF64
objektů v oddělených SDK IPC56 a IPC120; x86 build/IPC host regrese prošla.
Jde o místní pokrytí překladů a testů, nikoliv plný LLVM build či QEMU běh.
Tato oprava nemění vstupní bránu nativního souborového mmap, bránu RS ani
kvalifikaci SATA rootu a čisté instalace.
Rozšířený test vlastnictví prošel také AddressSanitizerem (i v kombinaci
s UBSan); LeakSanitizer byl vypnut kvůli trasovanému host prostředí.
Test nezávisle kontroluje vyrovnané čítače alokací a referencí.

### Přesná identita pokračování souborové stránky a typ COW při kopii (po CI 151)

[CI 151](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53306314323)
na `f61760a72fd4c5315249d2db498915b1e9173413` dokončilo v obou IPC
profilech BIOS transfer, skutečný BIOS kernel, EFI a vývojové USB/ISO
se stavem 0. Nezávislá kontrola instalátoru měla v obou případech stav 2.
Oba guesty hlásí `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`,
`ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL`, `ARCHIVEQA_FILE_MMAP_ERRNO_86`
a `ARCHIVEQA_INSTALL_MFS_OK`; vstupní brána souborového mmap stále
vrací ENOTSUP. Samostatné negativní testy s poškozeným/chybějícím ELF
VM záměrně požadují panic nebo odmítnutí modulu; nejde o důkaz
neočekávaného selhání bootu vývojového média.

Úspěšná odpověď FDIO již nesmí pokračovat vůči jinému regionu na téže
virtuální adrese. Dosavadní kontroly endpointu a přechodu obrazu zůstávají;
callback navíc uchovává nerecyklovaný identifikátor regionu, VM deskriptor
a absolutní souborový offset přesného bajtu/stránky a před opakováním je
ověří včetně potřebného oprávnění k zápisu. Žádný ukazatel regionu nebo
fdref se neuchovává přes asynchronní požadavek. Při výměně, odmapování,
ztrátě backingu nebo oprávnění dokončí původní fault nebo kontrolu paměti
chybou. Odmapování prefixu zachovávající přesný backing zbývající stránky
dovoluje platné dokončení. Další stránka, která uspí požadavek, zaznamená
vlastní souborovou identitu. Interní 32bitové ID regionu je bez znaménka,
rezervuje nulu a po vyčerpání rozsahu bezpečně odmítne alokaci místo
opakovaného použití ID; šířka na drátě a limit VFS callback alokace se nemění.

Společná cesta kopie regionu nyní zachovává skutečný paměťový typ každé
fyzické reference místo výchozího typu celého regionu. Soukromá stránka,
která je po COW anonymní, při společném forku zůstane anonymní; deskriptor
souboru zůstává samostatně přiřazen regionu. Zdroj i kopie drží COW reference,
dokud jedna není odpojena. Tím se neaktivuje oddělená nativní transakce
forku zapůjčených listů.

Lokální normální a UBSan host testy provádí skutečnou logiku callbacků
v 928 legacy a 960 native případech na build, včetně výměny regionu,
změny deskriptoru/offsetu/oprávnění, odmapování, zachování stránky po
zkrácení prefixu a navazujících asynchronních stránek. Ověřují i vyčerpání
ID. Skutečná společná kopie a test vlastnictví ověřují 32 cyklů kopie
souborového regionu s COW na build včetně selhání alokací kandidáta a
reference a odděleného uvolnění deskriptoru a dat. Stávající VFS FIFO,
cache, prefix unmap, nativní topologie fork, nativní pagefault a x86
build/IPC kontroly lokálně prošly. Produkční jednotky byly přeloženy GCC
na ELF32/ELF64 s oddělenými staged hlavičkami IPC56/IPC120. Tato změna
nezapíná nativní suspend/resume kernelových volání, veřejný souborový mmap,
zápis sdílených stránek ani kvalifikaci SATA.

## Sdílené čtení a soukromé COW

Společný souborový region nově zachovává explicitní sdílený režim pouze
pro čtení při kopírování i rozdělení regionu. Obsluha souborového page faultu
smí nahradit souborovou stránku soukromými anonymními daty pouze u
soukromého mapování; zapisovatelné sdílené mapování a nulování konce
sdílené stránky zůstávají nepodporované. Po neúspěšném asynchronním čtení
se uvolní prázdný záznam stránky, nikoli platná data nebo odkaz na soubor.

Hostitelský test používá skutečnou obsluhu souborového page faultu pro dvě
mapování téže stránky cache, přečte obě, provede soukromé COW, změní
soukromý bajt a ověří původní hodnotu ve sdíleném mapování. Kopie sdíleného
regionu zachová režim i životní cyklus reference na soubor. Běžných 32
cyklů prošlo v obou host modelech s UBSan i bez něj. Produkční jednotky
se sestavily jako ELF32 IPC56 a ELF64 IPC56/120. Jde o korektnost společné
VM, nikoli úspěšné nativní mmap nebo instalaci na SATA. Omezení uzavřeného
kořene a samostatné ověření nativního životního cyklu zůstávají v platnosti.

Příznak nulování konce soukromé stránky programu patří původní poslední
stránce souborového regionu. Úspěšné odmapování konce jej po odebrání listů
tabulky stránek zruší před uvolněním referencí; odmapování začátku nadále
posouvá souborový offset a ponechá původní konec. Při neúspěšném odebrání
se žádné z těchto metadat nezmění. Společný vstup mapování odmítne délku
nulování přesahující poslední stránku před úpravou regionu. Běžné testy
rozdělení a uzavření ověřují oba offsety, nulování jen v pravé části,
zachování sdíleného režimu a vyřazení poslední reference na deskriptor.
Testy skutečného kódu pro začátek i konec prošly po 64 cyklech s UBSan i
bez něj a kompletní VM o 32 jednotkách se slinkovala pro oba IPC profily.
Kontrola nativního souborového mapování do uzavřeného kořene se nemění.

Samostatně převzaté souborové reference exec mohou korektně držet více
VM deskriptorů stejného inode. Vyhledání nyní nejprve hledá přesný již
vlastněný deskriptor, teprve poté možnost deduplikace podle inode; za
uzavření odpovídá původní požadavek pouze u skutečně nového duplikátu.
Běžný test fronty ověřuje oba ponechané deskriptory, přesné opakované
použití, deduplikaci a samostatná poslední uzavření po 32 cyklech v obou
hostitelských IPC šířkách s UBSan i bez něj. Nevzniká oprávnění k zápisu
sdíleného mapování ani nový nativní příkaz mapování.

Předchozí kandidát životního cyklu regionů (bez poslední změny deskriptorů)
prošel skutečným lokálním QEMU IPC56 bootem a autentizací přes BIOS i EFI
včetně skutečného shellu s UID 1001 a kontroly a úklidu souboru v RAM přes
BIOS. Šlo pouze o regresi autentizovaného RAM rootu; souborové mmap,
instalátor a restart ze SATA v této regresi nebyly spuštěny a nadále jsou
samostatnými podmínkami přijetí.
Stejná skutečná autentizovaná regrese IPC56 přes BIOS i EFI následně
prošla i s opravou přesných deskriptorů; kompletní VM IPC120 se rovněž
slinkovala. Při těchto testech RAM rootu nebyla změněna ani testována
nativní podpora souborového mapování.

## Nativní publikace a předběžná kontrola uvolnění listů

Existující nativní operace publikace listu cache u nové stránky navíc
ověřuje přesný aktuální záznam cache souboru: identitu souboru, offset,
referenci cache a nativní pin. Opětovné ověření dříve publikovaného listu
používá nezávislou kontrolu jádra a nevyžaduje, aby cache ještě existovala.
Před odmapováním nativního souborového rozsahu VM ověří každý vypůjčený
list touto kontrolou, potvrdí prázdné stránky a rozliší soukromé COW.
Neúspěšná předběžná kontrola ponechá metadata i fyzické reference beze
změny; existující kernelové operace mapování a uvolnění i jejich podmínky
přijetí zůstávají zachovány. Běžný host test pracuje s načtením a vyřazením
cache, ověřením živé vypůjčené reference, prázdnou stránkou a soukromým
COW ve 32 cyklech s UBSan i bez něj. Tato změna ještě neaktivuje souborové
mapování v uzavřeném kořeni; před změnou kontroly přijetí je nutné
samostatně kvalifikovat úplný životní cyklus fork/exec/exit.

Nativní účetnictví potvrzení vyřazení nyní odvozuje počty z typovaného
žurnálu předchůdce. Obsazený vypůjčený list souboru je reference, nikoli
vlastněný fyzický rámec; prázdná souborová stránka se do obsazených
nepočítá. Jádro nezávisle odvozuje vlastní a vypůjčené počty z ověřených
rolí fyzických listů při přípravě a dokončení exec a porovná je se
zaznamenaným potvrzením. Stávající odmítnutí vypůjčených předchůdců při
přijetí exec zůstává zachováno. Běžné host testy zahrnují oba modely počtů,
dvě vypůjčená mapování téže stránky a prázdnou stránku; prošly běžně i
pod UBSan. Obě skutečná jádra NBMake IPC se slinkovala bez nevyřešených
symbolů. Oddělená boot fixture výslovně neumožňuje dodat záznam cache,
takže ověřuje linkování nových závislostí bez předstírání souborového mmap.
Úplné přijetí typovaného fork/exec/exit a skutečné guest mmap zatím nejsou
kvalifikované.
Současný kandidát nativní předběžné kontroly a typovaných potvrzení prošel
skutečnou lokální autentizovanou regresí RAM rootu v QEMU s IPC56 přes
produkční BIOS i EFI s přestavěným jádrem a VM, včetně skutečného shellu s
UID 1001. Tím je ověřena stávající přijatá běhová cesta; souborové mmap
nebylo při této regresi nativně aktivováno.

## Typované předání fork, exec a exit (lokální kvalifikace)

Nativní životní cyklus nově používá typovanou projekci předchůdce pro
exec s přesnými rolemi obsazených listů nezávisle zkontrolovanými jádrem,
přípravu odděleného fork s děděním čistých souborových regionů a kopírováním
pouze soukromých COW dat a přesný žurnál vyřazeného kořene v jádře pro exit.
Ten se musí shodovat s inventářem VM (virtuální a fyzická adresa, ochrana,
role) před uvolněním a také před povolením opakovaného použití slotu.
Vypůjčená reference souboru není soukromým rámcem k uvolnění. Nedostatek
kapacity omezeného žurnálu se zjistí před vyřazením kořene. Nemění se
velikost IPC zprávy ani v kompaktním, ani v rozšířeném profilu.

Běžné lokální testy pokrývají kombinaci soukromých a sdílených regionů,
prázdné souborové stránky potomka, reference deskriptorů, předání vlastnictví
COW, porovnání potvrzení předchůdce/exit a nezávislý plán kopií v jádře.
Samostatná volba zkušebního sestavení `X86_VM_FILE_MMAP_TRIAL=yes` povoluje
skutečné omezené nativní mapování pro lokální kvalifikaci: vlastní mapování
čitelných běžných souborů, `MAP_SHARED` pouze ke čtení, `MAP_PRIVATE` ke
čtení nebo čtení a zápisu; bez pevných adres, spustitelných či cizích
mapování a zapisovatelného MAP_SHARED. Stávající autorizace deskriptoru
VFS a kontroly výjimky a listů jádra zůstávají. Výchozí sestavení nativní
souborové mmap stále odmítá, dokud skutečný guest a instalace neprojdou.

První skutečná zkouška BIOS instalačního kořene s IPC56 prošla původním
voláním sdíleného mmap, čtením sdílených stránek, prvním běžným fork se
souborovými mapováními i případy odmapování až k soukromému `COW_WRITE`;
proces poté dostal SIGSEGV. Samostatný MFS test prošel. Nativní jádro
neimplementuje obecnou fyzickou kopii fyzická→fyzická paměť, proto v pokusném
souborovém COW již ověřená kernelová operace kopíruje jedinou přesně
zkontrolovanou stránku do soukromého cíle. Používá existující doručenou
výjimku zápisu a ověřený virtuální přenos, nikoli nové obecné oprávnění
ke kopii fyzické paměti. Při chybě zápisu do cíle se před návratem obnoví
původní list pouze ke čtení; role cache i čtenářů se nezmění. Běžný lokální
test jádra ověřuje správný obsah kopie i návrat po chybě cíle. Skutečné
guest COW zatím čeká na ověření.
Další skutečná lokální zkouška s kopií v rámci ověřené COW výjimky dosáhla
`map_exec_regions_reparent` a zastavila se na staré aserci připouštějící
jen připnuté a anonymní regiony. Běžný exec přesouvá kontejner metadat VM,
nikoli vlastnictví deskriptorů a fyzických referencí samotných stránek.
Přesun regionů nově zahrnuje ověřený souborový typ se zachovanou referencí
na soubor; běžný test potvrzuje změnu vlastníka regionu při zachování
souborové reference, vypůjčené stránky, soukromé COW stránky i prázdného
místa uvnitř regionu.

Třetí skutečná lokální zkouška BIOS instalačního kořene s IPC56 skončila
`ARCHIVEQA_FILE_MMAP_OK` i `ARCHIVEQA_INSTALL_MFS_OK`. Stávající hostovaný
test v guestu prošel čtením sdílených stránek, odmapováním, soukromým COW,
životním cyklem fork a exec i kontrolou nezměněných dat souboru. Samostatný
instalační test MFS na obrazu v RAM prošel mkfs, porovnáním bajtů a fsck
pouze pro čtení pod UID 1001. Jde o skutečné guest mmap s výslovně povolenou
zkušební volbou, nikoli instalaci na SATA ani kvalifikaci všech možných
příznaků mmap. Následně prošel stejným skutečným BIOS instalačním testem
i samostatně sestavený IPC120 s oběma značkami úspěchu a normálním
ukončením. Oba profily jsou tím ověřené pro stávající instalační test
s výslovně povolenou zkušební volbou. První zápis do dosud nenačtené
soukromé stránky a zapisovatelný MAP_SHARED nejsou součástí tohoto
ověření; výchozí povolení a instalace na SATA vyžadují další kvalifikaci.
