# Ověření nativního AMD64 runcom

[English](AMD64-RUNCOM-CI.md)

Samostatná operace `amd64-runcom` vytvoří nové SDK, nativní jádro a
služby MINIXu a spustí zkoušku startu v QEMU/OVMF. Nejde o potvrzení
úplného vydání, instalace nebo interaktivního přihlášení.

Na podporovaném hostiteli je potřeba C překladač, linker, m4, QEMU,
OVMF 4 MiB a vývojová knihovna crypt. FreeBSD vyžaduje minimálně
15.2-RELEASE. Zvolte výstupní adresář mimo zdrojový strom:

```sh
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-56 -V MINIX_IPC_PAYLOAD=56 amd64-runcom
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-120 -V MINIX_IPC_PAYLOAD=120 amd64-runcom
```

Každý profil má oddělený výstup. Samostatný workflow GitHub Actions
ověřuje obě varianty na Ubuntu 24.04, nezastaví druhý test při selhání
prvního a spouští se jen na výslovně zvolené větvi
`tests/amd64-runcom-*` nebo ručně. Workflow pro vydání i386 se nemění.
Chyby zkoušky startu se nesmějí ignorovat a původní kontrola připravenosti
plného vydání zůstává zachována. Úspěch tohoto testu zatím nepotvrzuje
úplné přihlášení ani instalaci.

## Kontrola dokončení startu

Výchozí fáze `files` ověřuje, že skutečný shell načte soubory rc
a počká na bezprostřední potomky pipeline. Samotné ukončení potomků
nepotvrzuje úspěšný konec celého startovacího skriptu.

Před spuštěním stejného izolovaného build cíle nastavte
`AMD64_RUNCOM_PHASE=completion`. V GitHub Actions vybírá tuto fázi
větev `tests/amd64-runcom-completion-*` pro oba IPC profily.
Navíc vyžaduje, aby dva různé následné uživatelské procesy skutečně
vstoupily do svých nezávisle připravených obrazů v uživatelském režimu,
skutečné uvolnění adresního prostoru procesu runcom a potvrzení
návratového kódu 0 původním procesem INIT při čekání
na přesně tohoto potomka. Jiný potomek, neúspěšné čekání, zastavený
proces ani nenulový návratový kód nemohou vyvolat značku dokončení.
Lokální test pozorovatele nenahrazuje běhový důkaz.

Nativní životní cyklus nyní uchovává předchozí obraz spustitelného
procesu samostatně pro každý proces, nikoli společně pro celý systém.
Každý přijatý potomek může jednou nezávisle nahradit svůj výchozí obraz;
při běžném ukončení procesu se uvolní oba obrazy. Příprava nadále
probíhá v jediné serializované transakci. Opakované nahrazení obrazu
téhož procesu zůstává omezené do dokončení obecného uvolňování.
Kontrola oprávnění, endpointů, potvrzení ani mapování se neodstraňuje.
Jde o milník startu, nikoli kvalifikaci všech operací exec.

Počáteční statický uživatelský zásobník má nyní 128 KiB nezávisle
na stávajícím limitu 64 KiB pro argumentový rámec. Běžné formátování
časového pásma v převzaté libc potřebuje více než 64 KiB zásobníku.
Loader kopíruje pouze ověřený rámec, zbytek vynuluje, ochrannou stránku
ponechá nezmapovanou a při selhání vrací alokované stránky. Před startem
QEMU se pro oba IPC profily provádí stejný regresní test loaderu.

PM vybírá sloty potomků postupně, proto by rezervace stránek tabulek
navždy přidělená dřívějšímu slotu vyčerpala konečnou boot rezervu
i po řádném ukončení potomků. Ověřené, odpojené a vynulované
dynamické rezervace tabulek jádro vrací do omezeného fondu.
Výběr rezervaci spotřebuje až po úspěšném zveřejnění nového obrazu;
při neúspěchu zůstává dostupná. Statické boot kořeny, živé obrazy
a dosud uchovávané předchozí obrazy se do fondu nevracejí.
Test dokončení vyžaduje důkaz skutečného opětovného využití po
řádném ukončení procesu.

Rozšířený AMD64 testovací kořen obsahuje skutečné převzaté zpracování
voleb a formátu příkazu `ps` s nativním rozhraním pro běžící systém.
Používá existující autorizovaná volání MIB KERN_PROC2, KERN_LWP a
KERN_PROC_ARGS a skutečné matematické funkce. V tomto profilu výslovně
odmítá volby pro obrazy paměti a kernel dump; nezpřístupňuje čtení
fyzické paměti ani neobchází kontroly MIB. Lokální modelový test
ověřuje záznamy procesů, PID rodiče, omezené argumenty, opakování
dotazu a zachování odmítnutí přístupu. Pro skutečný rozšířený kořen
je boot rezerva omezena na 16 MiB a shodný limit seznamu stránek služby
ve VM a kernelu byl původně 1280 stránek; předchozí obrazové varianty se
stále ověřují samostatně. Skutečné spuštění zůstává podmínkou CI.

Úspěch této fáze stále neznamená interaktivní přihlášení nebo
instalovatelný systém. Další milníky jsou načtení `/etc/ttys`
procesem INIT, skutečné spuštění getty a přihlášení na konzoli.

Pokud skutečný kontrolní bod chybí, test vypíše také omezený text ze dvou
sériových logů služeb, které QEMU již zachytilo. Chybějící, prázdné nebo
odkazované soubory nepovažuje za diagnostický důkaz. Tím se nepřidává
přístup do hostovaného systému ani síťové spojení a nemění se podmínka
úspěchu.

Rozšířený testovací obraz obsahuje také původní značku závislosti
NetBSD `/etc/rc.d/DISKS`, na kterou odkazuje `minixrc`.
Skutečný `rcorder` sestavený pro hostitele kontroluje přesnou
připravenou dvojici skriptů v obou pořadích vstupu: musí vypsat
minixrc před DISKS bez diagnostiky. Na hostiteli se žádný startovací
skript hostovaného systému nespouští. Kontrola MFS ověřuje nový inode,
oprávnění a obsah a odmítá záměnu souboru závislosti. Starší profily
obrazu zachovávají původní obsah. Samotné chybějící DISKS však
nevysvětluje předchozí chybu rcorder v hostovaném systému (lokální
příkaz i s varováním skončil nulou). Nativní MIB, terminál a další
kroky startu stále vyžadují skutečný test; kontroly oprávnění zůstávají.

Rozšířený kořen v RAM obsahuje skutečný příkaz MINIX `/bin/printroot`
s původní funkcí zjišťující verzi souborového systému a skutečnými
funkcemi libc včetně kontrolovaného kopírování a diagnostiky. Blokové
zařízení `/dev/imgrd` s oprávněním pouze pro root má major 1, minor 6:
jde o zařízení, ze kterého VFS v tomto obrazu již připojuje kořen,
nikoli odhadnutý fyzický SATA disk. Lokální modelový test spouští
původní algoritmus `printroot -r` nad řízeným seznamem zařízení
(správný blok, nesprávný typ, chybějící blok a chyby vyhledání)
bez přístupu ke skutečnému zařízení či čtení superbloku. Kontrola MFS
ověřuje přesný typ, vlastníka, oprávnění a číslo zařízení a odmítá
poškozený minor. Starší profily obrazu zůstávají nezávislé. Dokončení
nově vyžaduje skutečné vstupy rcorder a printroot do CPL3; prokazují
spuštění, ne úspěšnou identifikaci kořene či instalovatelný systém.
Chyby MIB a terminálu zůstávají samostatné.

Testovací pozorovatel vypíše první výskyt každé interní diagnostické
signatury a další při počtech odpovídajících mocninám dvou. Omezená
tabulka má výslovný čítač přetečení. Opakované neúspěšné volání tak
nezaplní log a nezakryje dřívější události. Pozorovatel zaznamenává
běžné další požadavky exec v PM/VFS, výsledek VFS i požadavky
stage/commit/abort na VM podle endpointu, bez cest, uživatelských dat
nebo adres. Všechny původní podmínky úspěchu zůstávají; diagnostika
není novým kritériem úspěchu a nemění oprávnění ani chování produkčního
jádra. Hostitelský test ověřuje opakování, různé signatury, přetečení
a saturaci.


## Návratový stav řazení startovacích skriptů

Nenulový návratový kód skutečného příkazu `rcorder` nyní ukončí
startovací skript se stejným stavem, i když příkaz vypsal neúplný seznam.
Stávající metadata jej předají procesu INIT; žádný skript z neúplného
seznamu se nespustí. Výslovný testovací přepis pořadí zůstává dostupný
pouze po úspěšném řazení. Lokální regresní test ověřuje expanzi adresářů bez dalšího subshellu, odmítnutí prázdného seznamu,
vyhledání přes PATH, výstup pořadí, chybějící příkaz, částečný výstup
při chybě a přenos návratového stavu metadaty. Při sestavení rozšířeného
RAM disku navíc stejnou funkci ověří skutečný hostitelský rcorder se
startovacími skripty MINIXu. Tím ještě není prokázán běh rcorder
v AMD64 hostu; QEMU musí nadále splnit stávající nativní CPL3 a INIT
kontroly.


Při prázdném seznamu skutečný shell vypíše počet rozpoznaných adresářů
a nalezených položek. Samostatný testovací pozorovatel zaznamenává omezený
vzorek běžných požadavků VFS stat/fstat/lstat/open/getdents a odpovědí
podle úplného endpointu. Nevypisuje cesty, adresy ani data; nesouvisející
požadavek či opětovné použití slotu nelze přiřadit staršímu požadavku.
Vzorkování má vlastní omezenou tabulku a nemění oprávnění, datové
přenosy ani podmínky dokončení startu.


## Běžné čtení adresářů

Nativní čtení adresáře má vlastní transakci VFS/MFS, svázanou
s přesným bufferem a délkou původního volání. Přenos záznamů
nadále ověřuje společný grantový mechanismus a stávající kontroly
endpointu, čekajícího procesu, směru, grantu a rozsahu. Nezpřístupňuje
nesouvisející operace ani nemění oprávnění kernelu. Test dokončení
navíc vyžaduje skutečnou kladnou odpověď GETDENTS; původní kontroly
rcorder, printroot a INIT zůstávají. Nepodporovaný 32bitový offset FS
se odmítne ještě před alokací grantu ve VFS.

## Serializace nativních požadavků exec

Nativní příprava obrazu ve VM nyní tvoří jednu transakci. Nezávislí
potomci shellu mohou žádat o exec souběžně. PM uchovává běžné AMD64
požadavky v omezené FIFO frontě, dokud předchozí transakce VFS/VM/PM
neskončí. Čekající proces zachovává běžné odložení signálů při čekání
na VFS. Boot pozorování ukládá čekající požadavky podle úplného endpointu,
takže jiný požadavek nemůže přepsat aktivní transakci. Nečinnou transakci
zahájí pouze přesně odpovídající předání z PM. Chyba a skutečné dokončení
SYS_EXEC uvolní aktivní stav. Ověření grantů, kopírování, endpointů,
oprávnění procesů ani přijetí obrazu se nemění. Hostitelská regrese
provádí skutečný kód PM s modelovým transportem VFS a ověřuje pořadí,
zachování argumentů, čekání a původní odpovědi. i386 dál předává přímo.


## Běžný fstat roury

Po úspěšném výpisu adresáře a spuštění rcorder proces potřebuje také
běžná metadata deskriptoru roury. PFS již implementuje stat. Nativní
transakce nyní podporuje jeho stávající výsledek pevné délky výhradně
pro odpovídající běžný fstat, s původním bufferem, délkou a zachováním
společného ověření endpointu, směru, grantu a rozsahu. Test dokončení
navíc vyžaduje skutečný úspěšný stat roury procesu rcorder.
Hostitelský test VFS ověřuje obsluhu PFS stat a běžný retry/revoke,
nikoli běh hostovaného systému.

## Dokončení souběžných ukončení procesů a čtení parametrů startu

Při skutečném startu může skončit jeden potomek, zatímco probíhá příprava
jiného obrazu. PM odloží pouze poslední fázi ukončení po potvrzení VFS
a odběratelů událostí, zachová položku procesu i po převzetí návratového
stavu rodičem a dokončí tato ukončení před dalším čekajícím exec.
Běžné zastavení plánovače, SYS_CLEAR, VM_EXIT a kontroly vlastnictví
v jádře zůstávají beze změny. Hostitelský test produkčního PM ověřuje
pořadí i nezměněné argumenty obou IPC profilů; běh hosta je samostatná
podmínka.

Startovací skript rozlišuje nepřítomný parametr (stav 2 nástroje sysenv)
od skutečného selhání čtení. Selhání nemůže zvolit odpojování původního
ramdisku. Běžné zastavení systému nepotřebuje parametry startu.
Chyba existujícího lokálního startovacího skriptu se předává dál.
Kontroly nenahrazují běžné API PM ani nevytvářejí umělý úspěch.
Dokončení runcom, konzole a interaktivní přihlášení zůstávají podmínkami
skutečného testu.

## Další nástroje pro start systému

Rozšířený kvalifikační obraz obsahuje skutečné programy `/usr/bin/cut`
a `/usr/bin/wc` z NetBSD a původní MINIX `/bin/ramdisk`. Statické
sestavení používá skutečné knihovní funkce pro široké znaky. MINIX wc
používá standardní velikost bufferu pro bajty i široké znaky, nikoli
velikost fyzického I/O, která není součástí uživatelského ABI AMD64.
Význam počítání včetně stavu vícebajtových znaků mezi čteními zůstává.

Požadavek MIOCRAMSIZE ovladače paměti předává na obou architekturách
32bitový počet bajtů. Nástroj ověřuje celý desetinný vstup v kilobajtech
a rozsah převodu ještě před otevřením zařízení, používá přesný
32bitový argument a hlásí případnou chybu uzavření. Hostitelská zkouška
skutečného wc ověřuje ASCII a UTF-8 znak na hranici čtení (vyžaduje
UTF-8 locale). Lokální test
spouští pouze běžný parser velikosti, nikoli ioctl nebo přístup k zařízení.

Rozšířený obraz obsahuje 26 statických spustitelných souborů. Kontrola
instalovaných souborů a loaderu zahrnuje každý z nich. Nezávislá kontrola
MFS ověřuje přesné umístění, režim i obsah, včetně záměny jednotlivých
souborů. Starší varianty obrazu zachovávají přesný původní inventář.
Tyto hostitelské kontroly neprokazují spuštění nástrojů v hostovaném
systému ani dokončení startu a přihlášení.

Lokální hostitelská kvalifikace sestavila všech 26 programů pro každý
IPC profil, dvanáct skutečných startovacích obrazů i testovací firmware.
Deterministický MFS měl 4 698 112 bajtů (IPC56) a 4 702 208 bajtů
(IPC120). Přesný plán dvanácti obrazů potřeboval 3 613 a 3 739 stránek
ze stávající rezervy 4 096. Nezávislou kontrolou prošel i starý
512KiB obraz a předchozí rozšířené rozložení. Velikosti se mohou lišit
podle použitého linkeru. Oprávnění ani velikost rezervy se neměnily.

## Pojmenované parametry bootu a běžné operace terminálu

Předchozí CI skončilo v běžném PM delay-stop a hlásilo chyby sysenv
a stty. Nativní startovací dispatcher zaznamenává skutečně doručený,
blokující pojmenovaný požadavek PMGETPARAM od běžného uživatelského
procesu. Přenáší pouze jeho přesný původní popis, omezený klíč a omezenou
odpověď do uživatelem určeného bufferu. Každá fáze následuje až po
úspěšném běžném kopírování s nezměněnou kontrolou masky kernel callu,
endpointu a mapovaného rozsahu. Skutečné PM vyhodnocuje existenci
parametru a chybu malé kapacity. Historické hromadné čtení ani nastavení
parametrů nejsou tímto omezeným startovacím rozhraním povoleny.

Běžný RUNCTL v PM může zastavit již zavedený uživatelský proces čekající
na PM nebo VFS. Obnovení je možné pouze u stejného celého endpointu,
který skutečně zastavil společný handler; záznam se spotřebuje při
obnovení nebo uvolnění. Ostatní běžící/odesílající a systémové procesy
tato podmnožina nepovoluje. Skutečné chybové výsledky zůstávají zachovány.

Běžné nastavení terminálu a dotazy na jeho atributy používají stejný
ověřovač VFS-to-TTY magic grant jako čtení a zápis. Povolují pouze
výslovné datové požadavky skutečného ovladače s přesným původním
požadavkem uživatele, odpovídajícím CDEV ioctl, směrem, velikostí a
bufferem grantu. Ovládání hardwaru ani jiné ioctl se tím nepovoluje.
Po úspěšném přenosu se záznam spotřebuje.

Dokončovací zkouška požaduje skutečné značky kopírování named sysenv
a line discipline stty vedle předchozích kontrol runcom a INIT.
Hostitelské testy ověřují skutečné PM, RUNCTL, konstruování VFS grantu
a omezené vstupy v obou IPC profilech bez ovládání reálného procesu či
zařízení. Běžné ps, další signálové a terminálové funkce, přihlášení
a instalace stále vyžadují skutečné runtime ověření. Maska oprávnění
kernel callů se nemění.

## Větší obraz MEMORY a životní cyklus rc

Ubuntu běh IPC120 v CI #17 vytvořil MFS o velikosti 4 755 456 bajtů,
o 13 stránek více než lokálně kvalifikovaný IPC120 obraz. Poté skončil
v preflight služby MEMORY s dosavadním limitem 1280 stránek na službu;
k ELF a zásobníku je nutné připočíst 64 stránek haldy. Souhlasný limit
manifestu VM a kernelu je nyní 1536 stránek. Ověření rozsahů, oprávnění
a celkové rezervy 4096 stránek zůstává stejné. Skutečný loader přijímá
neškodný zkušební ELF se 1266 stránkami ELF/zásobníku a 64 haldy,
odmítá 1554 + 64 s přesnou diagnostikou kapacity. Zkušební ELF se
nespouští.

IPC56 v CI #17 skutečně došel k hlášení multiuser startu, ověřil sysenv,
stty a běžné operace zastavení v PM. Úspěšné čekání INIT zatím chybí.
Když ps neurčí subshell, volitelný flusher metadat se již nespouští
s náhradním PID hlavního shellu. Povinný most MINIX rc vrací a předává
skutečný chybový stav; není nutné signalizovat předpokládaného rodiče.
Volitelné rc.d skripty zachovávají zaznamenávání chyb. Před uvolněním
se ověřuje kořenové zařízení: aktivní ani neurčený /dev/imgrd se
neodpojuje ani neuvolňuje, neúspěšný unmount nevede ke změně velikosti
ramdisku. Chybný fsck či mount již nepředstírá úspěšný multiuser start.
Hostitelské modely neprovádějí skutečné operace zařízení ani signály.

Stále je nutné doplnit skutečné servisní, souborové a hotplug nástroje
do kvalifikačního obrazu, čas, procesové informace a ověřit skutečné
přihlášení. Žádné původní kritérium úspěchu testu se neodstraňuje.

### Nativní nástroje pro start souborových systémů

CI #18 došlo v obou IPC profilech ke skutečným kontrolám runcom.
Opravená kapacita služeb přijala i větší obraz sestavený na Linuxu.
Povinný most MINIX rc správně vrátil chybu na chybějícím fsck, místo
aby pokračoval k zavádějícímu hlášení multiuser startu.

Rozšířený kvalifikační obraz nyní obsahuje skutečné MINIX mount,
umount, readclock, minix-service, převzatý wrapper fsck a fsck_mfs
z jejich produkčních zdrojů. Potřebné skutečné části libc/libutil,
včetně rozhraní spawn, jsou slinkované bez nevyřešených silných symbolů.
Wrapper fsck sdílí jedinou definici ckfinish při -fno-common;
fsck_mfs zachovává 32bitový znaménkový limit velikosti souboru na disku
a používá přenositelné diagnostické formáty inode, offsetu a velikosti.
Veřejné aliasy statvfs a fstatvfs mají skutečné definice. Dotčené
objekty se sestaví pro ELF32 i oba ELF64 profily.

Prošlo lokální sestavení, staging 32 programů, skutečný loader a
negativní kontroly v obou profilech. Kořenový obraz obsahuje fstab a
mtab pro opravdu připojený /dev/imgrd; nepředstírá instalaci na SATA.
Kontrola MFS odmítá záměny programů a záznamů souborových systémů.
Deterministické obrazy mají 5 419 008 a 5 427 200 bajtů, plán 12 služeb
vyžaduje 3 794 a 3 921 z nezměněných 4 096 rezervovaných stránek.
Původní menší obrazy zůstávají dostupné.

Čeká skutečný běh nových nástrojů v hostu MINIX, konfigurace služeb,
start zařízení, čas, výpis procesů a interaktivní přihlášení.
Nejedná se o kvalifikaci plného bootu ani instalace.

### Nativní čas a explicitní ukončení runcom

CI #19 se skutečným fsck a mount dospělo u obou profilů do multiuser
startu. Čekání INIT stále vrátilo stav 1. Zjištěná chyba času spočívala
v nepodporované běžné operaci PM v nativním vstupu do kernelu.
Původní společné SYS_STIME/SYS_SETTIME jsou nyní dostupné pouze
skutečné službě PM přes nezměněnou masku oprávnění kernelových volání;
původní SUPER_USER kontrola PM zůstává. Zpracování času kontroluje
rozsah znaménkové korekce, nanosekundy, skutečný neznaménkový rozsah
clock_t a plný poměr HZ. Při chybě nedochází k přetečení ani ořezu.
QEMU musí pozorovat skutečnou úspěšnou operaci PM a odpovídající čas,
nikoli pouze sestavení.

Worker rc nyní explicitně odešle svůj přesný stav před normálním
ukončením; výjimečné ukončení zachytí trap. Chybný zápis metadat
zůstává chybou. Jméno kořenové služby se načítá ze skutečného záznamu
připojeného kořene bez externího grep; duplicita, neplatný nebo
chybějící záznam jsou odmítnuty. Lokální modely nezasahují hodiny,
procesy ani zařízení hostitele. Oba skutečné kernely ELF64 jsou
slinkované, dotčené ELF32 objekty sestavené. Zbývá start správce
zařízení, konfigurace systémových služeb, výčet procesů a přihlášení.

### Povinné pořadí startu

Před spuštěním kteréhokoli rc.d skriptu společný worker rc vyžaduje právě
jeden startovací skript MINIXu (minixrc). Chybějící či opakovaný skript
ukončí start chybou; neúplné pořadí tak není považováno za úspěch.
Zpracování chyb nepovinných skriptů zůstává stejné. Lokální testy
životního cyklu ověřují prázdné, chybějící, duplicitní a platné pořadí
pomocí inertních záznamů v sh a bash; nespouštějí systém.

### Stav startu služeb a hodin

Nativní completion CI #20 na 98a0c103 dospělo v obou IPC profilech
do běžného startu služeb, pak skončilo odmítnutou konfigurací RS.
Chyběla diagnostická služba /service/is a RTC se neinicializovalo;
systém použil původní náhradní datum. Runcom neprošel ani v jednom
profilu.

Běžný boot nyní ponechává diagnostické výpisy funkčních kláves
vypnuté, dokud není výslovně zadáno debug_fkeys=1. Nula či chybějící
parametr nepovinnou službu nespouštějí; ostatní hodnoty jsou odmítnuty
a výslovně vyžádaná diagnostika musí skutečně odstartovat.
Kvalifikační obraz nadále neobsahuje nativní informační server.

Konfigurace povinných služeb RS nyní skončí při první chybě a zachová
název služby i návratovou hodnotu; kontroluje se také edit kořenové
služby. Oprávnění jádra se nemění. Nastavení hodin zachovává pořadí
nativní RTC, čas firmware a pevné náhradní datum, ale selhání i
posledního pokusu nezamlčí. Skutečné pomocné funkce ověřuje 26
inertních lokálních případů, nikoli kvalifikace v hostu MINIX.

### Spolehlivé čtení kalendáře RTC

Sdílený ovladač PC RTC kontroluje okamžitě každé čtení registru
a chybu I/O nezaměňuje za nestabilní vzorek. Kalendář volajícího
upraví až po dvou shodných vzorcích a ověření BCD číslic, hodin,
délky měsíce a přestupného dne. Původní přelom roku, režim Y2K
i časový limit zůstávají. Hostitelská příprava nativního runcom
testuje skutečný dekodér a čtení pomocí inertních modelů registrů:
936 chyb BCD, 16 jednotlivých selhání čtení, kontrolu kalendáře,
časový limit a opakování vzorku. Bez skutečného RTC I/O a změn
oprávnění RS; živý start RTC zůstává k ověření.

### Čtení obrazů služeb RS

Běžné čtení spustitelného souboru v RS nyní získá velikost ze skutečně
otevřeného běžného souboru, kontroluje převod do nativního typu
velikosti a načte celý obraz s výsledky typu ssize_t. Přerušené čtení
opakuje; krátká čtení skládá a při předčasném EOF, změně velikosti
nebo chybě I/O zahodí privátní buffer bez zveřejnění neúplného obrazu.
Původní kontroly oprávnění, plánování a spuštění služby se nemění.
Inertní lokální testy pokrývají krátká čtení, přerušení a 13 případů
selhání a úklidu. Skutečný objekt správce RS se sestaví proti
veřejným hlavičkám ELF32 a ELF64 pro IPC56/120. Jde o předpoklad
běžného startu služby, ne o vyřešení odmítnuté aktualizace oprávnění
běžící služby v CI #20; nativní start musí ještě potvrdit host MINIX.

### Validace konfigurace služeb RS

Vytvoření i úprava služby používají stejnou společnou kontrolu
skalárních hodnot požadavku. U existující služby proběhne po ověření
oprávnění a před zastavením plánovačem. Kontrola zahrnuje skutečné
rozměry polí metadat, délky řetězců, znaménkovou prioritu, kvantum
a počet CPU. Při volbě nedostupného CPU zůstává původní náhrada
zaváděcím CPU (BSP), vyžaduje se platná topologie. Stávající kontroly
oprávnění jádra a následné konfigurace se nemění. Inertní hostitelský
model ověřuje 42 případů běžných parametrů a pořadí ověření
oprávnění, validace a zastavení plánovače. Skutečné objekty požadavků
RS jsou sestavené pro ELF32 i ELF64 (IPC56 a IPC120). Nejde zatím
o kvalifikaci aktualizace běžící služby v jádře.

### Atomická validace oprávnění v jádře

Společná implementace jádra nyní ověřuje všechny aktivní počty
položek přístupových tabulek dříve, než se mění existující struktura
oprávnění. Při vzniku nové služby ověří stejné meze ještě před
alokací struktury. Stávající rozhodování o přijetí volání a oprávnění
volajícího se nemění. Hostitelský test přesného validátoru a aktualizace
používá inertní struktury: šest odmítnutých konfigurací ponechá celý
původní modelový cíl nezměněný; platná běžná aktualizace a omezení
počtu položek projdou. Kontroluje se i validace před alokací nové
struktury. Skutečné objekty jádra jsou sestavené pro ELF32 i ELF64
(IPC56 a IPC120).

Odmítnutí v CI #20 nastalo v bootstrapovém přijetí volání AMD64,
ještě před vykonáním společné aktualizace. Tato podmínka atomického
zpracování sama plnou aktualizaci běžící služby nezprovozní. Nativní
správa služeb musí zachovat oprávnění jádra a dokončit skutečný
životní cyklus; odmítnuté volání se nepovažuje za úspěšný boot.

### Omezená nativní aktualizace existující zaváděcí služby

Nativní zaváděcí cesta nyní umí předat přesně omezenou běžnou
aktualizaci RS společnému obslužnému kódu jádra, pokud se efektivní
přístup existující služby zachovává nebo omezuje. Váže se na doručený
synchronní požadavek, úspěšné načtení současné struktury téhož
existujícího cíle a jednorázový neměnný ověřený vstup. Touto cestou
nelze přidat kernelová volání, přístup k dalším IPC protistranám,
změnit identitu či správce signálů ani rozšířit skutečný přístup
k hardwaru. Rozhodující zůstávají běžné kontroly oprávnění kernelových
volání a společný validátor aktualizace. Nepodporované rozšíření
oprávnění je nadále odmítnuto.

Hostitelský test používá 13 inertních záznamů, ne živá oprávnění.
Kontrolní bod QEMU vyžaduje skutečnou úspěšnou operaci společného
handleru a ověřuje výslednou efektivní konfiguraci; nejde o
bezpodmínečné hlášení úspěchu. Toto je omezená etapa portu správy
služeb, nikoli obecná správa oprávnění za běhu či úplné vytváření
dynamických služeb.

### Důvody odmítnutí RS pouze v kvalifikačním běhu

CI #21 na 5c401590 potvrdilo sestavení obou nativních jader a
samostatnou kontrolu omezení oprávnění. Oba profily QEMU se stále
zastavily při běžné aktualizaci RS s EPERM před kontrolním bodem
dokončení. Chyba nepovinného informačního serveru zmizela; hodiny
nadále používají původní náhradní datum.

Kvalifikační dispatcher nyní uvádí pevnou kategorii důvodu odmítnutí
aktualizace RS, například kontext a snímek požadavku, cíl a vstup,
kategorii politiky nebo odmítnutí společným handlerem. Kategorie
nezveřejňují data cíle, ukazatele, masky ani přístupové tabulky.
Kontrola politiky má stejné rozhodování a všechny odmítnuté operace
vracejí stejnou chybu. Produkční jádro nepřidává nový testovací
pozorovatel. Třináct hostitelských případů nově ověřuje i osm
klasifikovaných odmítnutí. Diagnostika je určena výhradně k určení
chybějící podmínky produkčního životního cyklu v izolovaném QEMU.

### Ekvivalentní reprezentace primárního správce signálů

CI #22 na 687331dd klasifikovalo odmítnutí v obou profilech jako
porovnání inicializační nebo signálové konfigurace. Zaváděcí
konfigurace přiděluje RS skutečný endpoint kořenové služby, zatímco
dodaná konfigurace služby označuje téhož správce jako SELF.
MINIX cause_sig() převádí SELF na úplný endpoint cílového procesu.
Aby se neměnila ani uložená reprezentace v jádře, nativní aktualizace
ponechá stávající primární reprezentaci právě tehdy, když oba údaje
označují stejný existující cíl. Jiný endpoint, záložní správce
ani inicializační příznaky se nenormalizují. Ostatní kontroly
požadavku, identity, společných oprávnění a nerozšiřování politiky
zůstávají nezměněny. Model přidává pět případů ke stávajícím třinácti,
včetně rozlišení úplných endpointů. Jde o kandidáta opravy zjištěného
selhání, ne o potvrzený výsledek běhu MINIXu.

### Nativní předání masky volání z RS do VM

Nativní konfigurační požadavek VM přenáší dvě současná 32bitová slova
masky přímo ve verzovaném 56bajtovém záznamu. Nepředává vzdálený
ukazatel a nepřidává další možnost kopírování paměti procesů. Obě
nativní velikosti IPC používají stejný záznam; protokol i386 se nemění.
Odesílatelem musí být RS a zůstávají stávající kontroly ACL, endpointu
a oprávnění jádra. Chybějící maska se odlišuje od přítomné nulové masky.
Hostitelský regresní test sestaví skutečný kód producenta i příjemce
pro obě architektury a ověří přenos s neaktivním záznamovým modelem.
Úspěšný boot ani konfigurace skutečných služeb zatím nejsou prokázány.

### Plánování již běžící služby při nativním bootu

Dodaná konfigurace služeb mění počáteční prioritu a kvantum. U již
běžící služby plánované jádrem lze při nativní editaci předat přesně
ověřené hodnoty až po skutečně úspěšné restriktivní aktualizaci oprávnění
téže služby. Nemění se maska volání jádra, identita plánovače, příslušnost
k CPU ani oprávnění ke kopírování paměti. Bootstrap podporuje běžné
fronty systémových služeb (nikoli jádrovou frontu), kvantum nejvýše
500 ms a stávající CPU. Operaci vykonává původní plánovač. První spuštění
a nekvalifikované přechody mezi plánovači zůstávají beze změny.
Hostitelské kontroly nejsou důkaz úplného multiuser bootu.

### Příprava běžných vstupů RS před změnou služby

RS načte konfigurační řetězce do lokálních omezených bufferů přes
stávající kontrolovaný přenos až po kontrole oprávnění volání, avšak
před zastavením existující služby. Odmítnutý přenos nezmění živý slot ani
plánovač. Stejnou přípravu používá inicializace nové služby. Lokální
regrese ověřuje každé selhání přenosu, úplný vstup a neplatná metadata,
bez spuštění skutečné služby. Nemění se pravidla přístupu jádra ani
oprávnění ke kopírování. CI #27 dokončilo konfiguraci RS a při následné
konfiguraci VM odmítlo kopii; tato úprava zatím není ověřenou opravou
odmítnutí ani důkazem úspěšného bootu.

Také načtení aktuálního záznamu oprávnění probíhá do lokálního bufferu:
selhání čtení včetně částečně přepsaného cíle či odmítnutí zastavení
plánovačem nemění uložený záznam RS. Teprve úspěšné načtení a zastavení
předají tento záznam stávající cestě úpravy. Nemění se kontroly jádra.
Regrese skutečného toku `do_edit` pokrývá osm míst selhání před úpravou
a po sobě jdoucí nezávislé záznamy služeb s neaktivními lokálními funkcemi.
Pozdější aktualizace jádra a VM tím nejsou atomické; nejde o důkaz bootu.

### Opakovaná konfigurace služeb: kategorie odmítnutí kopie

CI #28 prověřilo společně přípravu vstupů a lokální kopii oprávnění.
Oba skutečné profily hosta dokončily konfiguraci RS, ale při konfiguraci
VM skončily na SYS_VIRCOPY s EPERM. Dosavadní opravy tento výsledek
neodstranily. Další kvalifikační běh vypisuje pevnou kategorii důvodu
každého původního časného odmítnutí kopie, včetně kontextu žadatele,
rozsahu velikosti a nesouladu popisovače či připraveného pole.
Podmínky přijetí, jejich pořadí, návratové hodnoty a kontrolované rozsahy
se nemění. Kategorie se vypisuje pouze v kvalifikačním sestavení;
adresy, obsah zpráv ani přístupová oprávnění se nevypisují.
Produkční jádro neobsahuje testovací výpisy. Jde o diagnostiku, ne o
změnu oprávnění či dokončený boot.

### Nativní vyhledání služby bez kopie cizí paměti

CI #29 v obou skutečných profilech lokalizovalo EPERM na kontrolu
kontextu žadatele. Konfigurace RS používá správce signálů SELF,
zatímco VM jmenuje správce rs; běžný parser konfigurace proto před
RS_EDIT volá minix_rs_lookup. Původní dotaz předává ukazatel a délku
jména a není součástí transakce editace. Nativní dotaz nyní přenáší
omezené jméno služby včetně NUL přímo v rezervovaných bajtech zprávy,
s označením verze 1. Odpadá kopie cizí paměti pro jméno, bez změny
běžného vyhledávání RS nebo oprávnění jádra.
Oba profily 56 a 120 bajtů zachovávají velikost zprávy, původní offsety
i běžné číslo dotazu, i386 zachovává původní protokol. Příjemce odmítá
neplatnou verzi, ukazatele, délku nebo ukončení jména bez náhradní
kopie cizí paměti. Zachováno je vyhledání aktivní služby i ESRCH.
Lokální chyby v libc používají kladnou hodnotu errno.

Regrese provádí skutečný kód producenta a příjemce s neaktivní
lokální tabulkou jmen a bez živého IPC. Pokrývá opakované názvy,
hraniční délky i odmítnutí chybných záznamů v obou profilech.
Skutečné objekty ELF32/ELF64 a úplná kontrola architektury prošly.
Jde o kandidátní opravu; její dopad na konfiguraci VM a další boot
musí potvrdit skutečný běh QEMU.

### Ustavení pevného správce VM po nativní inicializaci

CI #30 v obou profilech dosáhlo skutečné editace VM bez předchozího
odmítnutí SYS_VIRCOPY. Další chyba nastala při restriktivní aktualizaci
oprávnění v kategorii inicializace nebo správce signálů. Původní
bootovací jádro nastavuje VM správce SELF, než se spustí RS.
Dodávaná konfigurace VM požaduje kořenového správce RS. Nativní
bootstrap nyní ustaví tohoto pevného správce až po doručení skutečné
úspěšné inicializační zprávy statického VM do RS a po úspěšné běžné
odpovědi GET_MACHINE inicializovanému statickému RS (main ji požaduje
po SEF startupu). Musí odpovídat úplné endpointy, statická ID oprávnění,
existující role a připravené adresní prostory. Pouze počáteční SELF
se jednorázově nahradí pevnou hodnotou SRV_SM. Žádný žadatel nevolí
nového správce a další pole, IPC ani kernel-call oprávnění se nemění.
Původní kontrola restriktivní editace zůstává beze změny.

Regrese skutečného kódu životního cyklu používá neaktivní lokální záznamy
a pokrývá předčasnou, neúspěšnou a opakovanou inicializaci, neplatnou
identitu, připravenost, změněného správce i jednorázový pevný přechod.
Obě skutečná produkční jádra a úplná kontrola architektury prošly.
Kvalifikační běh vypisuje dosaženou etapu; skutečnou konfiguraci VM
a dalších služeb musí potvrdit QEMU.

### Nativní předání SCHED a dokončený runcom (2026-12-30)

Výchozí stav: PR #677, `e3ea2121d0a76254906f50417ecc3710b032ce81`
(CI #31). Nativní dispečer dříve připouštěl SCHEDCTL/SCHEDULE jen
pro běžné uživatele. Úspěšný restriktivní RS_EDIT nyní připraví
jednorázový důkaz skutečného IPC RS -> SCHED SCHEDULING_START
pro přesně tu službu. Společné obsluhy zůstávají autoritativní;
kvalifikace ověřuje skutečný ukazatel plánovače, prioritu, kvantum
a stav přiděleného kvanta, ne pouze návrat OK. Další plánování je
omezené na stávajícího vlastníka. Konfigurace i cesta kernelového
plánovače zůstávají beze změny. Sdílené uživatelské oprávnění INIT
lze omezit, aniž by INIT získal oprávnění systémového procesu.

Editace kořenového MFS následně odhalila dvě chybějící operace běžné
cesty read_exec v RS: omezené čtení přes VFS/MFS svázané se skutečným
blokovaným žadatelem a privátní anonymní stránky ve stávajícím
uzavřeném adresním prostoru RS. Používají se existující kontroly grantů
a mechanismus VM regionů a fyzických stránek; nepovoluje se alokace
pro cizí proces, RWX, pevné mapování ani zápis souboru.

Lokální ověření: Linux x86_64, QEMU 10.0.13 TCG / OVMF,
oddělená SDK a výstupy IPC56 a IPC120.

- `sh releasetools/test_x86_build_target.sh`: PASS včetně překladu
  i386 IPC spotřebitelů a obou nových hostitelských regresí.
- Oba profily: PASS sestavení skutečného jádra a služeb ELF64.
- První `AMD64_RUNCOM_PHASE=completion sh build.sh -m amd64 -a x86_64
  -O <externí-výstup> -V MINIX_IPC_PAYLOAD=<56|120> amd64-runcom`
  nakonfiguroval MIB, PFS a INIT, ale selhal u alokace obrazu
  kořenového MFS. Po opravě alokátoru RS byl v obou připravených
  SDK aktualizován změněný com.h a znovu spuštěny sestavení jádra,
  služeb, kontrola vloženého MFS a skutečný transfer test
  s příznaky completion. Oba skončily stavem 0.
- Obě OVMF VM skutečně zaznamenaly přesně tři
  `NATIVE: RS EDIT CHECK: userspace service scheduling verified`,
  `NATIVE: REAL RS ACTIVE ANON PAGE MAPPED`,
  `NATIVE: REAL INIT RUNCOM WAIT STATUS 0x00000000`,
  `NATIVE: REAL INIT RUNCOM EXIT ZERO` a
  `NATIVE: REAL SHELL RUNCOM FILES OK`. Koncová kontrola nyní
  vyžaduje i důkaz plánování a alokace.

Nejde ještě o kvalifikovaný nainstalovaný produkční systém.
Start RTC ovladače stále vrací ENOTSUP ze srv_fork (použije se
existující náhradní datum). Jedna živá konzole také zaznamenala
`/var/run/devmand.pid: Not supported`, ačkoliv asynchronní skript
skončil nulou. Další etapa: pokračovat za kontrolu runcom,
kvalifikovat getty/login, opravit životní cyklus dynamických služeb
RS (fork, oprávnění, transakční exec a úklid), včetně RTC a devmand.
Poté kvalifikovat úplné instalační médium a instalaci/restart SATA.
Tímto testem zatím nebylo ověřeno přihlášení, BIOS boot, vydávací
ISO/IMG ani restart z disku.

### Kvalifikace po runcom: zápis MFS, signály INIT a getty

[CI #32](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52674405987)
pro commit `7d8b7e8450378d6f2b7fa10120c0172c35854ac5` prošlo v obou
IPC profilech. Tato kontrola záměrně zastavila kvalifikační jádro až
po skutečném ukončení potomka runcom v INIT se stavem nula. Proto
byl v obou profilech proveden samostatný lokální pokračovací běh bez
úprav /etc/rc.

1. Původní běh dosáhl multiuser startupu, ale MFS vracel ENOTSUP
   při safecopy pro zápis souboru a PM bylo odmítnuto odložené
   zastavení statického INIT (endpoint 11) pro doručení signálu.
2. Magický grant CPF_READ pro MFS při zápisu lze nyní použít pouze
   při skutečném VFS REQ_WRITE, odpovídajícím blokovaném VFS_WRITE
   běžného uživatele a v hranicích původního bufferu a směru.
   RS smí stále pouze číst. Společný verifikátor grantů i závěrečné
   kontroly připravenosti adresních prostorů a rozsahů zůstávají.
   Oba skutečné pokračovací běhy již nehlásily chybu PID souboru
   devmand a postoupily až k jeho skriptům a chybějícímu /sys/events.
3. Stávající odložené zastavení a evidované obnovení PM nyní zahrnuje
   pouze přesné statické INIT s původním uživatelským oprávněním
   a správcem signálů PM; nikoli jiné bootovací služby ani zastavení
   INIT pro ukončení. Kvalifikační firmware kernel navíc linkuje
   skutečné nativní obsluhy SYS_SIGSEND, SYS_SIGRETURN, SYS_GETMCONTEXT
   a SYS_SETMCONTEXT stejně jako produkční jádro. Oba běhy prokázaly
   úspěšné odložené zastavení a obnovení INIT. Následoval další fork
   INIT, ale poté INIT vyvolal SIGABRT.
4. Samostatná getty kvalifikace zaznamenala ověřené kandidáty ze
   zásobníku INIT. PC bylo v _ipc_sendrec_intr, na zásobníku byly
   mimo jiné funkce abort, wrterror/wrtwarning, malloc_init a pubrealloc.
   Disassemblování malloc_init identifikovalo větev chyby prvního
   mmap adresáře stránek alokátoru. INIT potřebuje privátní anonymní
   stránky pro stav přihlašovacích relací. Oprava připouští pouze jeho
   přesný uzavřený adresní prostor do existující uživatelské RW/NX
   oblasti. VM při forku spojí nové anonymní stránky s inventářem
   původního obrazu a kernel nezávisle zkontroluje živou mapu rodiče.

5. Po opravě oba IPC profily dosáhly skutečných kontrolních bodů
   `REAL INIT RUNCOM EXIT ZERO` a `REAL INIT ACTIVE ANON PAGE MAPPED`;
   předchozí SIGABRT alokátoru se již neobjevil. Následoval page fault
   INIT (vektor 14, chyba 6, adresa `0x6ffec8dc`, PC `0x4221fa` pro
   IPC56 a `0x422260` pro IPC120). Disassemblování skutečného ELF
   prokázalo libc tzload s rezervací `0x11a68` bajtů na zásobníku.
   To přesahuje původní 64 KiB zásobníku INIT. Nová počáteční rezerva
   pouze pro INIT je 256 KiB; zůstává omezený RW/NX zásobník i kontrola
   nezmapované ochranné stránky. Preflight skutečného ELF používá
   stejnou konstantu a započítává další stránky do rozpočtu.

Další volitelný test:
`AMD64_RUNCOM_PHASE=getty sh build.sh -m amd64 -a x86_64 -O <externí-výstup> -V MINIX_IPC_PAYLOAD=<56|120> amd64-runcom`.
Na rozdíl od completion musí kromě důkazu runcom ověřit skutečný
vstup ELF64 getty v novém adresním prostoru, CPL3 a skutečný výpis
přihlašovací výzvy na sériové konzoli. Při absenci kteréhokoliv důkazu
musí selhat. Neověřuje autentizaci: testovací kořen má náhodný verifier
bez uchovaného hesla. Pro ověření živého přihlášení a interaktivního
shellu bude potřeba separátní test s dočasným privátním heslem.

S 256 KiB zásobníkem oba lokální hosté OVMF/QEMU TCG dosáhli
skutečného ELF64 getty v CPL3 (čtyři vstupy v každém profilu) a na tty1
vypsali `Minix/amd64 (Amnesiac) (console)` a `login:`. Jde o skutečný
start interaktivní konzole, nikoli autentizaci. INIT už neselhal v tzload.
Na stejný řádek za prompt se okamžitě připsala asynchronní chyba utmpx
INIT; původní kontrola konce řádku proto prompt nepoznala. Opravená
kontrola vyžaduje skutečné značky runcom a getty i prompt na začátku
řádku konzole (případně s hostname); vyhodnocení nad oběma zachycenými
živými sériovými výstupy prošlo. Hostitelská regrese zahrnuje proloženou
hlášku a odmítnutí diagnostiky, která se pouze zmiňuje o login. Oba
profily prošly architektonickou regresí včetně kompilací i386 konzumentů,
samostatným kernel/core testem i nativním ELF64 linkem kernelu bez
nevyřešených importů. Preflight většího přihlašovacího kořene vyžaduje
4523/5120 a 4649/5120 stránek pro IPC56 a IPC120. Nový úplný průchod
getty gate a skutečná autentizace heslem zůstávají k ověření; účetní
záznamy utmpx selhávají (EINVAL) a čtení `init.root` je odmítnuto.

Zbývá produkční transakce dynamických služeb RS/PM/VM (fork,
oprávnění, exec a úklid; RTC stále končí na srv_fork), nativní VFS
shebang cesta (současná nativní ELF větev odmítá
/etc/devmand/scripts/block) a skutečný devman souborový systém událostí
(/sys/events). Nulový stav asynchronního hotplug skriptu je nekvalifikuje.
Úplná kontrola připravenosti release
`sh build.sh -m amd64 -a x86_64 target-check` stále správně vrací 1
(uvádí též memory.h a ipcconst.h). Striktní ne-bootstrap ELF64 link
VM obou profilů stále selhává na pt_ptmap (vlastnictví kořenů/tabulek
nativního live update VM). Výslovný boot-only link není plné produkční
VM. Tímto příkazem se toolchain ani instalační médium nevytváří. Kontrolu neobcházet, bootstrap obraz
nevydávat za produkční release a nepovyšovat žádný IPC profil bez
ověřené instalace a bootu z disku.

### Evidence prostředků firmware (privátní AMD64 handoff v2)

Stávající finální paměťová mapa UEFI nyní zachovává typované oblasti
ACPI reclaim a NVS v omezené a seřazené privátní evidenci vedle běžné
paměti. Zavaděč již validuje celou mapu deskriptorů. Evidence a nativní
plánovač paměti nezávisle kontrolují meze, zarovnání, pořadí, typ a
oddělení od běžné RAM a oblastí vlastněných při bootu. Data se nemapují,
nerecyklují, nezpřístupňují službám ani nepoužívají k přidělování práv.
Starou verzi handoff odmítá stávající kontrola verze a velikosti.
Test skutečného zavaděče a příjemce ověřuje oba typy a nezměněné přidělení
paměti VM; samostatný test evidence ověřuje řazení, 64bitovou adresu
a vyčištění zastaralých položek. Jde o předpoklad další práce, nikoli
o ověřený přístup k tabulkám ACPI, aktivaci ACPI, izolaci DMA či povolení
SATA sondy.

Diagnostika firmware hlásí PRESENT či EMPTY bez zveřejnění adres;
kvalifikace QEMU vyžaduje právě jednu takovou značku při úspěšném předání.

### Předběžná kontrola kořenové tabulky ACPI v EFI

Nativní EFI aplikace vybírá jedinečnou standardní konfigurační položku
ACPI 2.0 (nebo starší ACPI, pokud položka 2.0 není přítomna).
Ještě v mapování firmware prověřuje signaturu a kontrolní součty RSDP,
potom signaturu adresáře XSDT/RSDT, omezenou délku, šířku jednotlivých
položek a kontrolní součet. Každé celé čtení musí náležet do jediné
nezávisle ověřené čitelné oblasti EFI ACPI reclaim/NVS. Jinou paměť
nečte ani nemapuje, ovladači neposkytuje žádné adresy ani oprávnění.
Jednotlivé položky adresáře dále nesleduje. Hostitelské testy používají
vlastní pole pro XSDT i RSDT a ověřují chybějící či nečitelné oblasti.
Úspěšné předání v kvalifikačním QEMU vyžaduje skutečnou značku potvrzení
kořenové tabulky firmware. Boot z RAM sám zůstává nezávislý na ACPI;
aktivace služby ACPI, kontrola jednotlivých tabulek, vlastnictví DMA a
skutečná SATA sonda zůstávají dalšími podmínkami.

### Předběžná kontrola katalogu podřízených tabulek ACPI v EFI

Na výše uvedenou kontrolu pouze kořene navazuje privátní kontrola
přímých položek ověřeného XSDT/RSDT před ExitBootServices, bez vytváření
mapování nebo oprávnění. Připouští nejvýše 256 položek, 1 MiB na tabulku
a celkem 4 MiB podřízených tabulek. Standardní hlavička a celá
deklarovaná délka tabulky musí patřit do jediné čitelné oblasti
ACPI reclaim/NVS; kořen, RSDP a již prověřené podřízené oblasti se
nesmějí překrývat. Kontrolní součet se ověřuje i u neznámých signatur.
Katalog vyžaduje právě jednu FADT (signatura FACP) a MADT (APIC),
nepovinně jedinečnou MCFG. Výstupem je pouze stav kontroly a přítomnost
MCFG, nikoli adresy tabulek. Jde o kontrolu identit a součtů, nikoli
významu obsahu tabulek: nesledují se vnitřní ukazatele, neprovádí AML,
směrování PCI, programování přerušení, aktivace ovladačů ani udělení
DMA. Chybějící či nekonzistentní katalog je hlášen bez blokování bootu
z RAM. Kvalifikace QEMU vyžaduje skutečné potvrzení kořene a katalogu
včetně stavu nepovinné MCFG; nemění se podmínka vydání ani povolení
skutečné SATA sondy.

Běžné hostitelské testy nad vlastními poli ověřují katalogy XSDT/RSDT
s MCFG i bez ní, oba typy oblastí EFI ACPI, požadované identity, chyby
součtů, neúplné vlastnictví a nejednoznačné identity. Hostitelské testy
nečtou skutečné firmware.

### Formát tabulek prostředků EFI

Soukromý katalog firmwaru navíc ověřuje minimální velikost FADT pro
ACPI 1.0, úplnou posloupnost záznamů MADT a velikost alokačních záznamů
MCFG včetně pořadí čísla první a poslední sběrnice. Formáty vycházejí
z importovaných struktur ACPICA. Neznámé typy záznamů MADT jsou přípustné,
pokud mají úplnou obálku. Kontrola nepřistupuje na adresy z obsahu tabulek
a nepřiděluje MMIO, přerušení ani DMA. Test QEMU vyžaduje skutečný marker
ověření formátu. Boot z RAM a ochrana vydání instalačního média se nemění.
Hostitelské kontroly používají běžná vlastní pole.

### Hranice dynamického startu služeb RS

CI 60 ověřuje formáty tabulek firmwaru a interaktivní přihlášení v obou
profilech IPC. Sériový log ale stále potvrzuje nepodporované vytvoření
služby (ENOTSUP). Přihlášení tedy samo o sobě neověřuje spouštění
nových ovladačů. Hostitelské regrese VM/PM nyní ověřují i zachování
procesních slotů, účetnictví a nepředání požadavku VFS při tomto
odmítnutí RS. Nevytvářejí privilegovaný proces ani neaktivují zařízení
a nerozšiřují oprávnění. Produkční omezení zůstává do kvalifikace
úplného životního cyklu služby.

### Vlastnictví slotu RS při neúspěšném startu služby

Nově získaný slot služby nemá před úspěšným fork zveřejněný endpoint ani
PID. RS při uvolnění odstraní existující záznam z evidence pouze tehdy,
pokud jej vlastní právě tento slot, při zachování kontroly endpointu a
rozsahu pole. Pořadí opožděné odpovědi a uvolnění obrazu programu se
nemění. Sdílený regresní test ověřuje běžné získání, uvolnění i opětovné
použití slotu. Kontroly přidělování služeb zůstávají zachovány;
nepodporovaný nativní fork se tímto nemění na úspěšný.

### Evidence startu a chybové větve životního cyklu služeb

Omezená nativní kopie pro VFS rozpozná skutečný čekající běžný požadavek
`F_GETLK`, `F_SETLK` nebo `F_SETLKW`. Připustí pouze celou strukturu
flock tohoto volajícího, při kontrole generace endpointu a obou
mapovaných rozsahů. Jen GETLK může po přečtení vrátit strukturu; původní
kontroly VFS zůstávají. Čtecí CTL_QUERY procesu INIT může přenést
verzovací deskriptor a omezený výstup skutečného požadavku, nesleduje
pomocné ukazatele ani nepovoluje CTL_DESTROY. INIT ověřuje skutečnou
délku kořenového řetězce včetně zakončovacího NUL. Sdílený handler VFS
kontroluje 64bitové meze před aritmetikou, odemyká pouze zámky vlastního
PID a ověřuje kapacitu pro dělení před změnou záznamů. Libc utmpx při
přidání záznamu zamyká i odemyká stejný absolutní rozsah nezávisle na
změně pozice stdio.

Autentizovaný BIOS test z RAM vyžaduje absenci cílených chyb INIT/MIB
a evidence přihlášení a po přihlášení velikost /var/run/utmpx alespoň
jako tři záznamy po 520 bajtech. Jde o kontrolu minimální velikosti,
nikoli parsování ani důkaz trvalé evidence. Velikost ABI ověřuje překlad
proti cílovým hlavičkám. Pro oba profily se spouštějí regrese sdíleného
VFS a omezených tvarů požadavků; sdílený handler se překládá též jako
ELF32.

RS před alokací ověřuje meze dočasného exec rámce, zachovává vlastnictví
alokátoru při úspěchu i chybě a před přenosem kontroluje rozsah segmentu.
Při neúspěšném požadavku PM na ukončení neuvolňuje aktivní slot,
odmítá neplatné PID služeb a ukončuje obsluhu wait při ECHILD a jiných
chybách (EINTR opakuje). Dočasný obraz programu uvolní po pokusu o
loader a chybu pin předává volajícímu. Sdílená regrese používá skutečné
rutiny RS s inertními hostitelskými hranicemi a volitelně UBSan.
Jde o opravy chybových větví, nikoli kvalifikaci dynamického
privilegovaného fork, exec, restartu, autorizace zařízení nebo VM
live update. Stávající odmítnutí a ochrana vydání zůstávají zachovány.

CI 65 (commit 8bc10c59960b1ee768bf311a59c327f1bd0053b8) prošlo pro oba
profily IPC. Skutečný BIOS test přihlášení potvrdil UID 1001, nativní
AMD64, čtení a odstranění souboru v RAM a novou kontrolu minimální
velikosti evidence, bez cílených chyb INIT/MIB/utmpx. Prošel také
nezávislý EFI test přihlášení. RS stále hlásí srv_fork ENOTSUP a v
přísném nativním linkování VM zůstává závislost pt_ptmap.

### Fyzická vývojová média EFI

Nastavení `AMD64_DEV_MEDIA_CHECK=yes` pro izolovanou operaci
`build.sh amd64-runcom` vyžaduje samostatnou etapu vývojových médií.
Vedle dosavadních závislostí potřebuje xorriso. NBMake sestaví nativní
loader PE32+ se skutečnými paměťovými funkcemi NetBSD (bez testovacích
háčků jádra) a skutečné hostitelské nástroje nbpax a nbmakefs.
Vývojový loader používá druhý UART pro uživatelskou konzoli, první
ponechává diagnostice jádra. Sestavení médií kopíruje skutečné nezměněné
jádro NBMake a dvanáct bootovacích obrazů ze stejného izolovaného
sestavení, kontroluje architekturu ELF a součty služeb, odmítá opakované
obrazy sond a označuje výstup pouze jako vývojový.

USB obraz má 64MiB FAT32 ESP typu 0xef v MBR od LBA 2048; samostatné
UEFI ISO má FAT16 bootovací obraz El Torito se stejnými soubory.
Sestavení ověřuje bajty oddílu a úplné zpětné čtení FAT obrazu,
z ISO extrahuje a porovnává skutečný soubor El Torito. Test QEMU má
pro každý boot nové proměnné OVMF, připojuje pouze USB nebo CD obraz
pro čtení a vyžaduje načtení modulů firmwarem a skutečnou výzvu k
přihlášení AMD64 z RAM. Není připojen cílový SATA disk. Etapa
nezahrnuje úplný instalátor, boot instalovaného kořene, BIOS boot z
fyzického média ani persistenci na disku. Nevydává release artefakt
a nemění stávající ochranu připravenosti portu.

Lokální hostitelská sestavení jádra NBMake, loaderu, skutečných služeb
a přihlašovacího userlandu vytvořila USB obraz a FAT16 payload CD pro
oba profily IPC včetně přesného zpětného čtení MBR/ESP a kontrol ELF.
Pět negativních kontrol vstupů prošlo pro oba profily. Lokální
mastering ISO a běh firmwaru vyžadují xorriso a QEMU; nová kontrola CI
je provádí samostatně a neodvozuje úspěch běhu ze sestavení obrazu.

CI 66 se zastavilo v nové kontrole PE před bootem obou médií.
Upravená kontrola zachovává přísnou kontrolu uzavřeného agregátu ELF a
importů DLL, odlišuje syntetické názvy sekcí COFF od importů programu,
kontroluje relokační adresář PE při přítomnosti absolutních adres v
agregátu ELF a vypisuje neúspěšnou podmínku i výstupy nástrojů.
Lokálně prošla sestavení loaderu obou profilů IPC.

Sdílená VFS sync nyní zachovává první chybu zámku či požadavku FS a
pokračuje se synchronizací nezávislých mountů; fsync po uvolnění zámku
vrací chybu IPC souborového systému. Nová hostitelská regrese spouští
skutečné rutiny a kontroluje chyby zámku, požadavku a deskriptoru.
Jde pouze o propagaci chyb: zpracování selhání zápisu cache MFS,
skutečný flush zařízení, odpojení a shutdown nadále vyžadují
koncové ověření trvalého zápisu.

CI 67 (3aa7b2145aefe96914588acda795e6d287b23171) prošlo pro oba
profily: skutečný UEFI USB a El Torito ISO připojené jen pro čtení
dosáhly výzvy k přihlášení z RAM, nezávislý BIOS běh ověřil přihlášení
bootqa a práci se soubory v RAM. Cílový SATA disk nebyl připojen.

### Sdílený zápis souborového systému
Cache zachovává nezapsané a částečně zapsané bloky jako špinavé, hlásí
krátký zápis, odmítá jejich opětovné použití či změnu velikosti cache
po selhání zápisu a hlásí obsazený špinavý blok. Nezávislá zařízení
dostanou vlastní pokus o zápis. MFS, ext2 a knihovna FS driver nyní
vracejí chyby cache nebo požadavku; ext2 předává také chyby a krátké
přenosy superbloku a deskriptorů skupin. VFS před rušením mountu
kontroluje sync. Hostitelská regrese skutečných rutin ověřuje chybu,
částečnou a nadměrnou odpověď, opakování, vlastnictví špinavých bloků a
propagaci chyb callbacků. Změněné MFS, ext2, ISOFS, VFS a sdílené knihovny
se přeložily jako ELF32/IPC56 a ELF64/IPC56, IPC120. Callbacky PUFFS se
přeložily v ELF32; AMD64 sestavení ještě vyžaduje nativní hlavičku
machine/lock.h. Nejde o kvalifikaci trvalého flush, konečné transakce
odpojení či shutdown. Autorizace zařízení ani ochrana vydání se nemění.

### Běžný nativní link VM a pořadí skutečného flush zařízení

CI 68 (b57545e9bb1686f69fa5536228b754db24810a1d) prošlo pro oba
profily IPC. Nová běžná sada objektů AMD64 VM již nepotřebuje
historické aliasy stránkovacích tabulek kvůli volitelné kopii VM:
nativní operace kopie odmítá požadavek před změnou stavu. Nejde o
implementaci live update. Přísný hostitelský link požaduje nulový počet
silných nedefinovaných symbolů ELF64 a porovnává výsledek s běžným
kvalifikačním boot ELF. Ochrany kořene, privilegií, DMA a RS se nemění.

MFS po úspěšném zápisu vyžaduje dokončení DIOCFLUSH skutečným ovladačem
zapisovatelného zařízení, i před potvrzením čistého odpojení. Neúspěšné
potvrzení čistého příznaku, invalidace nebo zavření zachová mount a
referenci kořene; pokud selže obnovení špinavého příznaku, běžné požadavky
jsou odmítány až do jeho trvalého obnovení. Fsync blokového zařízení
synchronizuje příslušný FS a skutečný ovladač. Paměťový ovladač potvrzuje
jen dokončené synchronní kopie v RAM, nikoli persistenci. Zápis
superbloku zachovává zaváděcí oblast oddílu i okolní bajty.
Regrese s injektovanými chybami spouštějí skutečné rutiny MFS, cache a VFS;
nejde o instalaci či restart ze SATA. Dynamický start privilegovaných
služeb, přenos vlastnictví mezi instancemi VM, úplný build toolchainu a
userlandu a ochrana release jsou samostatné předpoklady.

CI 69 (5e49ce8965da1667b9e0b1fae012bb91647df39a) prošlo v obou
úlohách. Běžný link VM a zachování zaváděcí oblasti superbloku prošly,
obě skutečná vývojová UEFI média dosáhla výzvy k přihlášení z RAM a
nezávislé BIOS jádro NBMake ověřilo přihlášení bootqa, nativní AMD64
a čtení i úklid souborů v RAM. Nadále hlásí
`RS: srv_fork() failed (error -86)` (ENOTSUP); kořen na instalovaném
SATA ani nativní release nejsou kvalifikovány.

### Nativní buffery oddílů AHCI a poslední zavření

Rozhraní blockdriver předává iovec_t také při lokálním čtení oddílů.
Dřívější přetypování AHCI na iovec_s_t ořezávalo virtuální adresu
SELF na 32bitové pole grantu. Oprava zachovává plnou virtuální adresu
a odmítá vzdálené hodnoty mimo nezáporný rozsah ID grantu ještě před
mapováním. Kontroly fyzických úseků a rozsahu DMA se nemění.
Poslední zavření při chybě flush zachová otevřenou referenci a workery,
odmítá nové otevření do úspěšného dokončení flush a při ukončování
vyžaduje potvrzené zastavení řadiče. Ztracené médium nenahrazuje
neúspěšný flush. VND také používá skutečné šířky callbacku a vektoru,
odmítá nereprezentovatelné granty a délky odpovědi před I/O, předává
chyby fsync při flush i force-write a akceptuje každý úspěšně
zkopírovaný deskriptor. Produkční objekty AHCI/PCI se přeložily v
konfiguracích UP/SMP pro ELF32/IPC56 a ELF64/IPC56, IPC120; VND ve
všech třech kombinacích. Hostitelské regrese kontrolují skutečné
callbacky včetně vysoké adresy SELF a opakování neúspěšného ukončení
bez aktivace fyzického zařízení. Jde o předpoklady SATA, nikoli
úspěšný běh SATA.

### Dokončení běžného výstupu shellu

CI 87 v obou BIOS hostech potvrdilo zkrácení existujícího prázdného
souboru, selhal však následující append a kontrola počtu bajtů. Přesná
příčina zatím není určena. Test nově odděluje otevření pro append,
výstup, počet bajtů a odmítnutí běžného zápisu na deskriptor otevřený
jen pro čtení. Převzatý shell označoval pouze záporný výsledek zápisu
za chybu a vracel úspěch builtinu i při selhání bufferovaného výstupu.
Dokončení nově rozpozná neúplný zápis, zachová nenulový status builtinu
a zpracuje chybu výstupu před obnovením deskriptorů. Hostitelská regrese
spouští skutečné rutiny s krátkým, neúspěšným, přerušeným i úspěšným
zápisem; nativní host musí také odmítnout zápis na deskriptor pro čtení
a poté správně pokračovat. Brány archivů, přihlášení, paměti a SATA
zůstávají beze změny.

CI 88 potvrdilo běžné otevření pro append a sanitizovanou regresi výstupu
shellu. V obou skutečných BIOS hostech však následné echo vrátilo nenulový
status. Zatím nevíme, zda byly bajty zapsány. Diagnostika při tomto přesném
selhání zkontroluje počet a obsah bez převodu chyby na úspěch. Prázdný
neúspěšný zápis navíc porovná s nativním `cat` veřejného pevného markeru
z RAM kořene a samostatným zápisem v potomkovi shellu do soukromých
dočasných souborů. Do logu se zapisují výhradně pevné kategorie. Skutečná
smyčka cat nyní při nulovém výsledku neprázdného zápisu vrací chybu I/O
namísto nekonečného opakování; úspěšný částečný zápis stále dokončí.
Hostitelský test ověřuje 16 kategorií selhání a úspěšné pokračování;
nenahrazuje skutečný běh hosta.

Příprava běžného statického interpretu sdílí přesný validátor kopírovaného
nativního exec rámce v interní hlavičce. VM nadále samostatně validuje před
alokací a zveřejněním připravovaného kořene. Vyčleněný validátor odmítá
obrácené hranice zásobníku a regrese skutečného `minix_stack_build_at`
ověřuje jméno interpretu, cestu skriptu, původní neprázdný i prázdný
argument, pořadí prostředí, `ps_strings`, neporušený vstup a odmítnutí
bez zveřejnění výstupu při nedostatečné kapacitě. Tato příprava nemění
povolení skriptů ve VFS ani autorizaci fork/exec služeb RS.

CI 89 v obou skutečných BIOS hostech potvrdilo prázdný soubor po selhání
běžného append; nezávislý pokus s nativním cat také neuspěl, bez rozpoznané
chyby stdout. Přesná příčina runtime zatím není určena. Regrese skutečného
zdroje samostatně prokázala chybu MFS: neúspěšná kopie mohla změnit data
cache a označit blok za špinavý nebo alokovat blok před úspěchem kopie.
Instance MFS obsluhuje vždy jeden požadavek fsdriver; nově nejprve ukládá
přijatý chunk do omezeného statického bufferu odpovídajícího poli velikosti
bloku typu unsigned short. Teprve úspěšně zkopírovaná data vloží do cache.
Chyba kopie zachová stávající blok a nealokuje nový. Hostitelská regrese
vyžaduje úspěšný zápis do existujícího, přes hranici i do nového bloku a
nezměněný obsah při řízené chybě kopie. Granty ani životní cyklus zařízení
se nemění; statický buffer nezvětšuje stack. Kontroly kapacity obou nativních
profilů zůstávají povinné. Nejde o potvrzení SATA ani nativního archivu.

### Navazující kontrola archivů

Nativní CI 90 v obou IPC profilech po opravě MFS ověřilo zápis souboru
a skutečné vytvoření TAR. Další selhání nastalo v souhrnné fázi gzip,
nikoli v již prokázané konkrétní chybě komprese. Test nyní rozlišuje
kompresi, kontrolu integrity a dekompresi a ukládá jen pevné povolené kódy
příčin. Nezávisle opravené produkční funkce gzip musí při chybě zápisu
vrátit chybu, uvolnit inicializovaný zlib, načíst metadata také pro stdout
a zachovat originál po neúspěšném zápisu výsledku. Lokální testy ověřují
chyby zápisu, kontrolního konce, metadat a zavření, přesný čas v hlavičce
stdout i skutečný průchod gzip. Hostované ASan/UBSan zůstávají povinné.
Úspěch archivu v RAM není kvalifikací SATA ani instalace.

Skutečný zdroj zlib při běžném nastavení gzip požaduje 268096 bajtů
v pěti alokacích, další dva buffery gzip mají každý 65536 bajtů. Celkem
399168 bajtů před režií alokátoru se do dosavadních 256 KiB běžného
exec heapu nevejde. Počáteční soukromá rezerva je nyní omezená na
512 KiB; rezervace služeb, inventář stránek, ochranná stránka i granty
se nemění. Test skutečného loaderu ověřuje nulované RW/NX stránky heapu,
nezměněný rámec, odmítnutí nedostatečné kapacity a rollback při chybě
alokace. Funkční gzip v nativním systému ještě musí ověřit CI.

### Kvalifikace rozbalování

CI 91 v obou IPC profilech skutečně ověřilo vytvoření TAR, kompresi,
kontrolu integrity gzip a dekompresi v RAM pod běžným uživatelem.
Toolchain 20 také prošel. Další selhání nastalo až při rozbalování pax.
Test odděleně kontroluje velikost a obsah seznamu dekomprimovaného TAR,
vstup do adresáře a pevné kategorie chyb rozbalování; při ukončení
signálem rozlišuje i pozorovanou absenci znakové jednotky náhody.
Není použit slabý náhradní zdroj entropie ani obejití rozbalování.

Pax navíc nesmí zveřejnit neúplný dočasný soubor. Testy skutečných funkcí
pokrývají chyby čtení, zápisu, kontrolního součtu, posledního bajtu
řídkého souboru, zavření, přejmenování i úspěšný výsledek. Při použití
dočasného souboru selhání zachovává původní cíl; přímý zápis přes
hardlink nelze atomicky vrátit. Hostované sanitizery zůstávají povinné.
Tento průchod zatím nepředstavuje kvalifikovanou nativní instalaci.

### Příprava služby random

CI 92 prošlo novými hostovanými regresními testy pax, ale oba nativní
hosté skončili po dosažení gzip bez přesného kódu příčiny. Další průchod
odděluje velikost a seznam dekomprimovaného archivu a vstup do
rozbalování. Zaznamená přesnou informaci o přítomnosti uzlu random;
nejde o důkaz dostupnosti entropie.

Skutečný ovladač random se samostatně sestavuje z pěti produkčních
jednotek a reálných knihoven libsys, libchardriver a libminc. Omezený
root a dvanáct služeb boot manifestu se nemění. Původní Rijndael při
striktním sestavení pro 64 bitů selhal na zúžení ukazatele; opravené
podmínky zarovnání používají uintptr_t. Skutečné testy veřejných
AES-128/192/256 vektorů ověřují všechna zarovnání. Kanonický MAKEDEV
inventář se pouze vypíše; skutečný read callback odmítá nenaseedovaný
ovladač bez kopírování dat. Nevytváříme uzel, neaktivujeme službu,
neuvolňujeme oprávnění a nepoužíváme slabou náhradní entropii.
Nativní aktivace a bezpečný zdroj entropie stále vyžadují řádný životní
cyklus RS/PM/VM.

### Politika entropie a obnova uloženého seedu

Produkční random promíchává běžné zápisy, uložený stav a dosavadní
autorizovaný vstup VirtIO bez přidělování entropického kreditu. Start již
nepoužívá veřejný binární soubor ani datum jako zdroj entropie. Na AMD64
se časové vzorky pouze promíchávají; inicializace vyžaduje úplnou
256bitovou dávku z důvěryhodného RDSEED procesoru či hypervizoru, případně
z jeho RDRAND CSPRNG, pokud RDSEED není dostupné. Instrukce se volají
pouze při podpoře CPUID, zkrácená, neúspěšná nebo opakující se dávka se
neuznává. Na i386 zůstává dosavadní časový odhad, běžné zápisy však už
nemohou inicializovat generátor na žádné z obou architektur.

Start nainstalovaného systému vyčká na úspěšné načtení 32 bajtů před
startem sítě. Stav obmění až po úplném načtení 1024 bajtů do soukromého
dočasného souboru a přejmenování; při chybě zůstane starý soubor. Při
vypnutí se používá shodný postup. VM bez důvěryhodné instrukce nadále
vrací EAGAIN, včetně konfigurací QEMU bez podpory těchto instrukcí.
Explicitně důvěryhodný virtuální zdroj a skutečná dynamická aktivace
random dosud nejsou kvalifikovány. Hostované testy ověřují chyby zdroje,
odmítnutí neúplných/opakujících se dávek, výstup skutečného AES, reset,
nulový kredit běžných vstupů a bezpečnou obměnu stavu. Nejde o důkaz
fyzické entropie ani nativního spuštění služby.

### Vlastnictví klonu a neúspěšný restart RS

Při opakovaném startu se nesmí indexovat tabulka procesů dříve, než
`create_service` skutečně získá a zaregistruje nový endpoint. Klon má
kanonický endpoint NONE, není publikován a nedědí nevyřízené odpovědi,
příznaky ukončování ani přechodné vlastnictví obrazu programu. Selhání
načtení privilegií vrátí chybu bez publikování klonu nebo změny zdrojového
záznamu. Počet restartů se mění pouze po úspěšném startu, původní instance
zůstává ve vlastnictví samostatné ukončovací cesty. Hostovaný test vykonává
skutečné funkce klonování a obnovení při chybě alokace, načtení privilegií
a opakovaných pokusech o start. Nejde o povolení privilegovaného nativního
forku; žádné autorizační kontroly kernelu nejsou oslabené.

### Identita výsledku vytvoření služby

PM předává endpoint vytvořeného potomka včetně jeho generace přímo
v úspěšné odpovědi na srv_fork pro rodiče i potomka. RS při vytváření
služby a repliky již nemusí provádět samostatný překlad PID na endpoint,
který mohl ukončit RS po potvrzení vytvoření potomka ve VM a PM.
Původní rozhraní libsys zůstává dostupné; velikost IPC zprávy ani
oprávnění výhradně pro RS se nemění. Hostitelské testy skutečné
implementace PM a obalu libsys ověřují odmítnutí bez publikace,
úspěšný výsledek s nenulovou generací endpointu a nezměněný výstup
při chybě. Jde o transakční evidenci, nikoli důkaz podpory nativního
privilegovaného forku ve VM nebo spuštění nativní služby.

### Entropie při časném rozbalování archivu

Omezený RAM root nemá uzel pro náhodná data. Pouze na AMD64 a při chybě
ENOENT při otevírání /dev/urandom může libc inicializovat arc4random
úplnou 256bitovou dávkou ze stejného zdroje CPU jako ovladač random.
To vyžaduje důvěryhodný procesor nebo hypervizor. Pro ověření archivů
QEMU výslovně zpřístupňuje RDRAND. Ostatní bootovací sondy zachovávají
původní CPU. Chybějící zdroj CPU, neúplná nebo opakovaná slova, odmítnutý
přístup, EOF i trvalé EAGAIN zařízení vedou k selhání. Vytváření dočasných
souborů zůstává povinné. Hostitelský test spouští libc a SHA-256 s řízeným
I/O v obou IPC profilech. Dynamický start RS a instalované zařízení stále
vyžadují vlastní ověření.

### Vlastnictví paměti RS a uvolnění předchozího obrazu

VM před navázáním statického RS eviduje jeho obraz a poté ověří pevně
mapované oblasti proti aktivní tabulce stránek. Při neúspěšném navázání
vrátí nepublikovaná metadata. Požadavek statického RS na připnutí vlastní
paměti kontroluje vazbu na tabulku, pevné a anonymní oblasti a samostatně
spravované rozšíření haldy brk. Odmítá duplicitní fyzické stránky, překryvy
adres a překročení limitu 1024 stránek pro fork. Anonymní stránky služeb
zůstávají ve vyhrazeném rozsahu. RS nezískává oprávnění uživatelského
procesu. Přijetí privilegovaného forku zůstává vypnuté.

Před uvolněním předchozího obrazu po exec i při ukončení procesu se dvěma
obrazy VM porovná úplné seznamy fyzických stránek včetně anonymních.
Při sdílené stránce se neuvolní ani jeden obraz. Hostitelské testy pokrývají
překryvy obou typů stránek, odmítnutí bez uvolnění i opakovaný pokus.

### Metadata a zveřejnění rozbaleného souboru

Nativní VFS načítá oba názvy při přejmenování samostatně i pro krátké
cesty. Jádro eviduje oba omezené vstupní rozsahy z doručeného požadavku
spolu s generací endpointu volajícího. Nastavení časů a chmod s cestou
mimo zprávu používají vlastní přesný vstupní rozsah. Kontroly vlastnictví,
adresářů a oprávnění ve VFS zůstávají platné. Nezavádí se oprávnění
k zápisu do paměti volajícího. Test archivu hlásí kategorii chyby před
úklidem a dál vyžaduje obě rozbalení, porovnání obsahu a úspěšný úklid.

### Kvalifikační diagnostika obnovy archivu (2027-01-01)

CI #99 pro `77af7df3` v obou IPC profilech došla po autentizovaném
přihlášení k úplnému dekódování a výpisu archivu, ale skončila obecným
`ARCHIVEQA_CAUSE_PLAIN`. Příčina zatím není prokázána. Následující
kandidát před vlastní obnovou ověří v privátním dočasném adresáři běžnou
změnu oprávnění, přejmenování, čtení a odstranění souboru. Diagnostika
pax odlišuje mimo jiné chybu cesty, metadat, čtení, posunu, formátu,
chybějící či prázdný log a úplný či neúplný výstup s chybným návratovým
stavem. Libovolný text z konzole se nadále neukládá. Nenulový stav pax
neznamená úspěch ani při správném obsahu souboru. Náhrada zdrojů entropie,
změna oprávnění RS/PM/VM ani odstranění podmínky vydání instalačního
média nejsou součástí tohoto kroku.

CI #100 na `9049435e` došla v IPC56 i IPC120 za výpis archivu
a skončila přesně v `RESTORE_PROBE_CREATE`, před voláním pax.
Tento krok rozlišuje ověření aktuálního podadresáře, samostatné
exkluzivní otevření prázdného souboru při noclobber, jeho odstranění
a návratový stav původního formátovaného zápisu. Diagnostika úplného,
částečného nebo prázdného výstupu nikdy nemění selhání na úspěch.
Lokálně prošel regresní test skutečných dočasných souborů a
pevného seznamu konzolových značek. Příčina chyby produkčního
hostovaného běhu ještě není prokázána a přihlášení z instalovaného
SATA disku zůstává samostatnou podmínkou vydání.

CI #101 na `d7e0c6d1` v obou IPC profilech prokázala běžnou
exkluzivní tvorbu prázdného souboru v podadresáři, ale při původním
formátovaném zápisu zůstal výsledek prázdný (`RESTORE_PROBE_EMPTY`).
Samotné otevření už tedy není vysvětlením. Importovaný shell při každém
formátování zbytečně alokoval mezivýsledek přes vasprintf, dokonce i
pro literál a prosté %s. Při chybě formátování navíc volal chybu se
stejným formátovacím mechanismem. Shell nyní literál a prosté %s vypíše
přímo do původního výstupního bufferu a obecné formáty stále zpracuje
libc. Chybný stav obecného formátování se nehlásí rekurzivně.
Regresní test skutečného těla doformat s řízeným selháním alokace
selhal na původním kódu a prošel běžně i pod UBSan na opravě. Zůstává
povinný původní skutečný příkaz printf a pozdější nezávislé formátovací
testy v hostovaném systému, takže se samotné selhání nepovažuje
za úspěch. Cíl hostovaného CI je ověřit, zda tato oprava řeší konkrétní
prázdný výstup; příčina v nativním běhu zatím není definitivně potvrzena.

CI #102 na `a853fc4e` přes opravenou běžnou formátovací cestu opět
v obou IPC profilech vytvořila prázdný soubor
(`RESTORE_PROBE_EMPTY`). Oprava hostitelského doformat tedy sama
nevysvětluje nativní selhání. Nový kombinovaný hostitelský test
zkompiloval skutečné importované zdroje SHELL printf, NetBSD getopt
a celé shellové output.c, nikoli parser s C stdio náhradou.
S hostitelskou kompatibilní vrstvou ověřil přesných 29 bajtů
v rodiči i potomkovi, odmítnutí zápisu do deskriptoru otevřeného
jen pro čtení a následný úspěšný zápis, běžně i pod UBSan.

Po původním fatálním selhání v hostovaném systému teď pevná diagnostika
rozliší stav podřízeného procesu nebo čtyři nezávislé zápisy v tomtéž
privátním adresáři: echo v potomkovi, printf s konverzí v rodiči,
literální printf v potomkovi a externí cat. Pouze přesný obsah o
29 bajtech se správným stavem příkazu platí jako jednotlivý úspěšný
diagnostický bit. Všech 16 kombinací je povoleno v pevném seznamu
značek, lokálně testováno, dočasné soubory se uklidí. Ani čtyři
úspěšné alternativy nepromění neúspěšnou původní operaci na úspěch.
Nejde o kvalifikaci instalovaného SATA systému.

### Kapacita archivního RAM testu po CI #103 a #104

CI #103 v obou IPC profilech prokázalo vyčerpání kvalifikačního MFS RAM
zařízení (`No space on device 1/6`) během soukromého archivního testu
s 16 volnými bloky po 4 KiB. CI #104 vytvořilo deterministické archivní
obrazy se 64 volnými bloky (9 089 024/9 093 120 bajtů, IPC56/120), ale
služba memory vyžadovala 2 267/2 278 stránek obrazu a zásobníku plus
64 stránek haldy, což překročilo nezměněný limit 2 304 stránek na službu.

Volitelný archivní kořen nyní vyhrazuje přesně 24 volných bloků (o osm
více než běžných 16). Test odstraňuje ověřené pracovní soubory ihned, jakmile
přestanou být potřebné, a zachovává oba rozbalené soubory pro závěrečné
přesné porovnání. Nezávislá kontrola MFS ověřuje přesnou archivní rezervu
a odmítá původní archivní obraz se 16 volnými bloky. Předpokládané velikosti
obrazu jsou 8 925 184/8 929 280 bajtů, služba memory 2 227/2 238 stránek
obrazu a zásobníku plus 64 stránek haldy (rezerva 13/2 stránky) a souhrn
4 917/5 038 proti nezměněnému limitu 5 120 stránek. Rozhodující jsou
skutečné kontroly loaderu; běžný a minimální kořen zůstávají beze změny.
Jde pouze o kapacitu RAM-root testu, nikoli kvalifikaci SATA/release;
bezpečný zdroj entropie zůstává samostatnou podmínkou.

### Předběžná validace nativního obrazu RS

Po CI #105 je běžný RAM-root archivní test ověřen v obou IPC profilech.
Další přípravná etapa odděluje načtení a validaci statického ELF64 od
založení procesu. RS načte dočasný obraz (nebo použije existující
sdílenou kopii) a ověří jej skutečným parserem libexec před voláním
`srv_fork_endpoint`. Dočasný obraz se při odmítnutí nebo selhání
přípravy uvolní pouze jednou; správa trvalých sdílených kopií zůstává
stávající. Host test s neaktivními záznamy ověřuje pořadí a vlastnictví,
nikoli skutečný start služby. Stávající autorizace RS/PM/VM, odmítnutí
nepodporovaného vytvoření procesu a pravidla SATA/release se nemění.

### Vlastnictví instancí RS při odmítnutí

Uvolnění záznamu služby nyní odstraní vzájemné odkazy replik a verzí
pouze tehdy, když druhý záznam stále odkazuje na tohoto vlastníka.
Odmítnutí předběžné validace obrazu nebo založení procesu tak nezanechá
v existující službě odkaz na uvolněný záznam. Endpoint se v uvolněném
záznamu vynuluje po stávajícím podmíněném odstranění z registru.
Host test ověřuje evidenci při odmítnutí, opakované použití a zachování
odkazů jiného vlastníka. Nejde o aktivaci služby ani změnu autorizace
RS/PM/VM.

### Vlastnictví alokací při přípravě aktualizace RS

Stávající příprava stavu si ponechává vlastnictví dočasného výrazu
a metadat IPC až do úspěšného dokončení celé přípravy. Při běžném
selhání alokace nebo kopírování se oba dočasné buffery uvolní a cílový
záznam zůstane prázdný. Při úspěchu přebírá stejná data stávající
mechanismus úklidu záznamu; správa grantů a autorizace se nemění.
Host test ověřuje chyby alokace/kopírování, úspěch a opakovanou
přípravu bez spuštění služby a změny odmítnutí nativního založení procesu.

### Opakovaný exec a odmítnutí běžného procesu v guestu

Volitelný archivní test přihlášeného uživatele bootqa nově vyžaduje čtyři
úspěšné náhrady obrazu shellu v témže procesu. Každá náhrada kontroluje
původní PID; poslední čte nezměněná data ze zděděného deskriptoru 3.
Samostatný potomek musí při chybějícím spustitelném souboru skončit
běžným stavem 127; rodič musí stále přečíst totožná data. Host před
uznáním výsledku vyžaduje přesný dodatečný marker. Jde o životní cyklus
běžného uživatelského procesu, nikoli vynucený rollback po přípravě,
založení privilegované služby nebo kvalifikaci SATA/release. Skript
stále zabírá čtyři bloky MFS; limity paměti a volných bloků se nemění.

### Nezávislé ověření trvalosti SATA po CI #109

Nativní runcom CI [#109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53145086135)
ověřilo commit `d0578291574a75ce87681379ef02e0b9f6277575` v IPC56 i IPC120.
Jde o výchozí stav s přihlášením z RAM rootu a opakovaným běžným exec,
nikoli o kvalifikaci instalovaného disku. Dynamické přijetí služby
zůstává nepodporované; odmítnutí BIOS instalátoru se nemění.

Skutečná sonda pro jednorázový AHCI test nyní v MINIX guestu přijímá také
`--verify-only /dev/c0dN NONCE`. Celé zařízení otevře jen pro čtení se
stávajícím zákazem symlinků, nezávisle zkontroluje přesnou 16MiB geometrii
a každý bajt porovná s dříve zapsaným testovacím obrazem. Jen po úspěšném
porovnání a uzavření vydá `MINIX_AHCI_PERSISTED_READ_OK`. Tento režim
nezapisuje sektory ani nevyvolá flush. Samostatný běžný běh se zápisem
a flush musí nadále uspět a vydat `MINIX_AHCI_READ_WRITE_FLUSH_OK`;
výsledek čtení nemůže nahradit neúspěšný flush. Pro důkaz trvalosti musí
budoucí QEMU test použít stejný ověřený jednorázový obraz a nonce ve dvou
nezávislých startech a po ukončení QEMU porovnat celý obraz na hostiteli.
Samotné značky neprokazují, že k restartu došlo.

Obě IPC úlohy runcom nyní vyžadují běžný hostitelský test, skutečnou
větev guestu spuštěnou nad neaktivními souborovými adaptéry (nikoli
běh MINIX) a regresní kontroly hostitelského ověřovače instalovaného
SATA. Lokálně prošly všechny tři skupiny, včetně 54 kontrol důkazů
instalovaného SATA; xorriso nebylo dostupné, proto pouze extrakce ISO
použila stávající náhradu protokolu. V hostovaném CI se musí zopakovat
skutečná extrakce. Sonda se stále linkuje odděleně a není součástí
běžného RAM rootu ani instalační sady. Podmínky RS/PM/VM, bootovací
limity ani ochrany instalátoru se nemění. Skutečná aktivace PCI/AHCI,
flush v MINIX guestu, čistá instalace a nezávislé přihlášení z SATA
v BIOS/UEFI zůstávají neověřené.

### Vlastnictví při úklidu RS a identita AHCI portů po CI #110

[CI #110](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53150674001)
prošlo v IPC56 i IPC120 pro `c32132fae41a3affe0ac7e37be38ad47bc64b26f`,
včetně hostovaných kontrol sondy a instalovaného obrazu. Stále nejde
o skutečnou nativní instalaci na SATA.

Revize skutečného mapování AHCI potvrdila, že opakovaný port v explicitním
nastavení mohl vytvořit dvě čísla zařízení pro jeden port, zatímco
zpětné mapování evidovalo jen jedno. Skutečná původní funkce chybu
reprodukovala v neaktivním hostitelském testu. Ovladač nyní před alokací
bufferů portů a povolením PCI bus masteringu validuje dočasnou mapu
proti skutečné masce implementovaných portů. Odmítá duplicitní a
neimplementované porty, chybné seznamy, přetečení, nadbytečné položky
i neúspěšné nebo zkrácené načtení parametru. Pouze chybějící parametr
zvolí původní výchozí vzestupné pořadí implementovaných portů.
Platná explicitní mapa zachovává zadané pořadí a dosavadní číselné
soustavy; explicitní prázdný seznam nepřiřadí žádné zařízení.
Klíč konfigurace používá celé číslo instance. Oba směry mapy se
zapíší až po úplné validaci. Stávající test startu spouští skutečnou
funkci a ověřuje, že odmítnutí nezmění žádnou část mapy. Autorizace
PCI ani omezení DMA se nemění.

Skutečný odložený úklid RS dříve rušil odkaz druhé instance bez ověření,
zda její zpětný odkaz stále patří uklízenému záznamu. Nový neaktivní
test na původním kódu prokazatelně selhal. Úklid nyní ruší pouze
vzájemné odkazy stále vlastněné uklízeným záznamem, stejně jako již
existující uvolnění slotu. Test ověřuje také běžné odstranění vzájemných
odkazů a opakovaný úklid. Prošel běžně i pod UBSan; prošly i hostitelské
testy startu AHCI, open/close, zastavení a kontrol testovacího obrazu.
Jde o konkrétní opravy produkčního kódu společné pro i386 a AMD64,
nikoli o povolení nativního privilegovaného forku nebo kvalifikaci
skutečného startu AHCI.

### Vlastnictví počátečního rámce RS po CI #111

[Nativní runcom CI #111](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53153529291)
prošlo v obou IPC profilech na `a42b074c0619f5dc2e34be2570bf902e3f9eb134`.
Původní nativní cesta služby před forkem ověřovala pouze ELF obraz;
rámec argumentů a prostředí alokovala a sestavovala až po vytvoření
potomka a nastavení jeho privilegií. RS nyní připravuje obojí před
prvním získáním procesového záznamu. Používá skutečné hranice zásobníku
z ověřeného plánu ELF a existující omezený nativní sestavovač libc;
kladné chyby libc převádí na stavové kódy MINIX. Pracovní alokace začíná
na 4 KiB a roste pouze v rámci existujících limitů zásobníku, ARG_MAX a int.
Neúspěšné pokusy pracovní paměť uvolní. Úspěšný rámec vlastní výhradně
pokus o start; stejný rámec dostane loader a uvolní se právě jednou při
odmítnutí forku, chybě privilegií či plánovače a dokončení exec (včetně
chyby). Zachovaná sdílená kopie ELF se touto cestou neuvolňuje.
Historická cesta i386 se nemění.

Hostitelský regresní test zkouší skutečný kód přípravy a vytvoření RS
s neaktivními adaptéry parseru, sestavovače zásobníku, procesů a IPC,
včetně selhání druhé alokace, vyčerpání limitu zásobníku, nulového nebo
záporného výsledku forku, chyb privilegií a plánovače, loaderu i připnutí.
Prošel běžně i pod UBSan. Prošel také existující test skutečného
sestavovače libc; změněné jednotky RS se překládají proti instalovanému
SDK ELF32 i ELF64. V obou IPC profilech se v hostitelském modelu GCC
slinkuje také všech osm produkčních jednotek RS do statického ELF64 bez
nevyřešených silných symbolů (bez spuštění). Jde o přípravu a vlastnictví, nikoli novou autorizaci
startu služby. Odmítnutí nativního privilegovaného forku a nekompatibilita
starého loaderu trvají; aktivace PCI/AHCI ani nezávislá instalace a
restart nejsou prokázány.

### Ukončení dynamického adresního prostoru potvrzené kernelem po CI #112

[Nativní runcom CI #112](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53157502836)
prošlo 2/2 (IPC56 a IPC120) na `2554ea5df1a801423a513fedb8c6024cd47f627d`.
Původní nativní cesta VM při ukončení spoléhala na pořadí `SYS_CLEAR`
a `VM_EXIT` v PM a z něj odvozovala odstranění živého kernelového
kořene; následně kontrolovala vlastní inventáře stránek. Nativní kernel
nyní při úspěšném odstranění adresního prostoru zaznamená přesný dynamický
endpoint včetně generace a předchozí kernelový kořen. Autorizovaná VM
musí potvrzení ověřit proti uvolněnému kernelovému slotu před uvolněním
živého obrazu i případného již odstraněného předchůdce a potvrdit dokončení
až po uvolnění vlastněných stránek a soukromých metadat. Kernel zároveň
odmítá opakované použití slotu s dosud nepotvrzeným úklidem.
Jde o interní VMCTL operaci pevné velikosti dostupnou výhradně VM, bez
exportu adres, mapování paměti, vytváření procesů nebo přidělování
privilegií. Dosavadní autorizace PM v kernelu i nativní ukončení pouze
běžných uživatelských procesů zůstávají beze změny. VM odmítá uvolnění
endpointu s jeho vlastním připraveným exec; nesouvisející transakci nemění.
Záporné potvrzení ponechá oba inventáře beze změny. Selhání potvrzení po
nevratném uvolnění je fatální, nikoli důvod k tichému použití nejasného stavu.

Hostitelský regresní test provádí skutečnou kernelovou kontrolu potvrzení
a koordinaci úklidu VM s neaktivními záznamy procesů a stránek. Ověřuje
živý slot, jinou generaci a kořen, nevyčištěné položky kernelového kořene,
cizího volajícího, potvrzení před kontrolou, úspěšný úklid samotného
obrazu i s předchůdcem, odmítnutí s opakováním a duplicitní potvrzení.
Prošel běžně i pod UBSan. Nezavádí se oprávnění k vytvoření nativní
služby; skutečná aktivace PCI/AHCI ani instalace a restart ze SATA zatím
nejsou kvalifikovány.

Nativní PM také kontroluje vlastníka aktivního VFS exec před kopírováním
metadat. Dříve mohlo odmítnuté kopírování nebo zastaralý endpoint v
`PM_EXEC_NEW` vyvolat paniku PM ještě před kontrolou transakce. Nyní PM
vrací nativní stav bez změny procesových metadat. Požadavek RS musí
odpovídat živému dynamickému privilegovanému potomkovi RS, se shodným
endpointem v metadatech, bez změny identity a s neprázdným omezeným
rámcem argumentů. Restart RS navíc vyžaduje, aby přesný potomek již
přijal newexec; zastaralé, běžné či nepřipravené cíle odmítne bez jejich
spuštění nebo signalizace. Jde o zpřesnění stávající cesty PM, nikoli o autorizaci
kopírování v kernelu nebo startu služby. Původní cesta PM pro i386 se
nemění. Hostitelské testy skutečného PM prošly pro oba IPC profily včetně
zastaralého endpointu, cizího vlastníka, odmítnutého kopírování, opakování
a odmítnutí metadat služby. Kontroly nativního jádra a produkčního
linkování VM/RS rovněž prošly v IPC56 a IPC120 v hostitelském modelu GCC
(nejde o běh MINIX). Změněné jednotky PM a společného VMCTL se překládají
pro ELF32 s vypnutými nativními podmínkami.

### Samostatná konstrukce nativního obrazu služby RS (po CI #113)

Runcom [#113](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53160884751)
ověřilo oba IPC profily na commitu `e69fdff1eb9ed50b833c6935e3c526f9997a8cf7`;
prošlo také cross-toolchain [#24](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53160884807).
Tento výchozí stav je stále boot z RAM rootu, nikoli instalace na SATA.

Autorizovaný start služby RS nyní předává skutečný připravený ELF64
soubor a počáteční zásobníkový rámec do VM třemi dočasnými přímými
granty pouze pro čtení. VM přijme novou operaci `VM_PROCCTL` výhradně
od přesného bootovacího endpointu RS s živým uzavřeným adresním
prostorem, nulovými příznaky a přesnou velikostí deskriptoru. Dosavadní
autorizace transakčního exec pouze pro VFS zůstává beze změny. Obě
cesty mají stejný limit souboru 1 MiB, rámce 64 KiB a počátečního
zásobníku 128 KiB; samostatný obraz používá stávající limit heapu
512 KiB a počtu stránek. VM načítá skutečný statický ELF do nové
soukromé hierarchie tabulek stránek, odstraňuje zapisovatelné
dočasné aliasy, ověřuje ABI rámce a při odmítnutí uvolní odpovídající
oddělené listy i prázdnou hierarchii. Při chybě grantu, čtení nebo
alokace se nic nepublikuje. RS ruší všechny získané granty a uvolní
dočasný soubor i rámec i při odmítnutí. Vlastnictví trvalých kopií
obrazů se nemění.

Jde o konstrukci a rollback, nikoli aktivaci služby. Dokud nebude
existovat samostatná transakce přijetí služby v PM a kernelu, vrací VM
po uvolnění ENOTSUP a RS nesmí ani neočekávané OK použít jako
potvrzení přijetí a vstoupit do starého fork/exec. Nepřiděluje se
endpoint, oprávnění, DMA ani přístup k zařízení/ovladači. Hostitelské
testy vykonávají skutečný dispatch, vstupní validaci a řízení
transakce s neaktivními adaptéry; skutečný loader a rollback mají
samostatné testy. Dokončovací runcom navíc vyžaduje skutečná sériová
potvrzení uvolnění obrazu a odmítnutí RS v BIOS i EFI hostu při
stávajícím pokusu o start RTC. Ověření nového kandidáta za běhu
zatím čeká; PCI/AHCI a instalace SATA rootu stále nejsou aktivní.

### Úplná validace oddělené evidence před rollbackem

Po CI #114 uvolnění odděleného obrazu nejprve ověří úplnou evidenci
stránek před odstraněním prvního listu či vrácením datové stránky.
Společnou funkci používá rollback běžného nativního fork/exec i
samostatné uvolnění obrazu RS. Stávající kontroly jednotlivých listů
při uvolnění a fatální odmítnutí zůstávají platné. Hostitelská regrese
používá pouze běžné platné záznamy, vyžaduje všechna ověření před
prvním odmapováním, kontroluje pořadí uvolnění a vyčištění metadat
včetně prázdné evidence. Příprava nevytváří endpoint, nepřiděluje
oprávnění ani neaktivuje službu; instalace SATA stále není ověřena.

### Soukromá příprava metadat běžného fork v PM

Nativní fork běžného uživatele připraví soukromý záznam metadat potomka
před požadavkem na VM. Skutečný slot PM, tabulka obsluh signálů,
přidělování PID, účtování a VFS zůstávají nedotčeny až do úspěchu
stávající operace VM. Dočasný záznam nemá endpoint ani PID a po obou
výsledcích se vyčistí. Dosavadní identita běžného procesu, příznaky,
tracer, scheduler, časovače, signály a účtování zůstávají zachovány.
Historické cesty fork služeb i i386 zůstávají beze změny. Hostitelská
regrese vykonává skutečný vstupní bod na neaktivních záznamech a ověřuje
běžné selhání i úspěch; příprava nespouští privilegovanou službu ani
nezavádí nové potvrzení publikace procesu.

### Potvrzení rollbacku oddělené služby zpracované RS

Stávající nativní operace RS-image VM_PROCCTL vrací po úplném uvolnění
pouze počet uvolněných stránek ve stávajícím poli LEN. M1 a FLAGS jsou
nulová; dřívější odmítnutí vrací nulová pole potvrzení. Nepřidává se
adresa, přidělení endpointu, oprávnění ani nový formát IPC. Oba IPC
profily tato pole typu long již obsahují. RS ověří synchronní potvrzení
a zaznamená je až po zrušení všech dočasných grantů. Nulový počet je
dřívější odmítnutí, nikoli potvrzení; neočekávaný úspěch nebo nesoulad
zůstává chybou. Úplné uvolnění stále vrací ENOTSUP a službu nespustí.
BIOS i EFI test nově vyžaduje shodné počty potvrzené VM a RS kromě
předchozího odmítnutí. Jde pouze o vlastnictví při rollbacku mezi RS a
VM, nikoli přijetí služby, aktivaci AHCI či instalaci SATA.

### Soukromá metadata PM pro stávající požadavek fork pouze z RS

Stávající nativní cesta PM fork povolená pouze RS nově připraví soukromý
záznam potomka před požadavkem na VM. Dosavadní identita, příznaky,
tracer, scheduler, časovače a signály zůstávají zachovány; dočasný
záznam nemá endpoint ani PID a nevlastní skutečný slot ani tabulku
obsluh signálů. Odmítnutí VM vyčistí všechny dočasné bajty bez změny
skutečné tabulky PM či účtování. Stávající cesta po úspěchu VM by
zkopírovala stejná metadata až za dosavadní hranicí úspěchu VM; žádná
nová cesta publikace, oprávnění ani autorizace nevzniká. Hostitelská
regrese ověřuje připravené hodnoty a opakované autorizované odmítnutí,
nikoli syntetické úspěšné spuštění privilegované služby. Odmítající
kontrola VM a historická cesta i386 zůstávají beze změny.

### Samostatný nativní validační požadavek RS na PM

Stávající autorizovaný start RS nyní kontroluje přípravu metadat PM a
aktuální kapacitu volných záznamů samostatným nativním požadavkem PM
před předáním odděleného obrazu do VM. Požadavek používá stávající
rozložení zprávy uid/gid; odpověď obsahuje stav a výslovně žádný
endpoint. Přijímá se pouze přesný autentizovaný aktivní záznam RS.
Soukromá metadata se před návratem vyčistí; zjištění volného záznamu
není rezervací. Operace nezískává PID, skutečný slot PM, proces kernelu,
kořen VM, vztah VFS ani oprávnění. Starší PM odlišný požadavek odmítne
místo interpretace jako fork; RS nemá historickou náhradní cestu.
Stávající počet volání i386, požadavek fork a formát IPC se nemění.
Oba guest testy vyžadují potvrzení validace PM a shodu potvrzení
uvolnění VM/RS, následovanou ENOTSUP. Jde pouze o koordinovanou
validaci, nikoli přijetí služby, aktivaci AHCI či instalaci SATA.

### Nativní převzetí zdrojů VFS před publikací

Stávající nativní fork VFS vyvolaný PM připraví zděděné soubory a
adresáře v soukromém záznamu, zachová zámek slotu potomka a dosavadní
dědění deskriptorů, identity a terminálu. Podmínka neblokovaného
rodiče se ověří před zvýšením prvního čítače. Předem se ověří všechny
přírůstky referencí včetně více deskriptorů jednoho filp a společného
kořenového/pracovního adresáře. Zvýšení čítačů v hlavním vlákně se
nepozastavuje. Teprve poté se zveřejní stávající slot potomka;
pracovní vlákno a zbytkové zprávy rodiče se nedědí. Nové odmítnutí
kvůli nečinnosti workeru se nepřidává. Hostitelská regrese ověřuje
platné sdílené i různé reference, přesné čítače a nezměněný slot
až do převzetí adresářů. Cesta i386 a autorizace fork pouze z PM
zůstávají beze změny. Jde o běžné vlastnictví zdrojů VFS, nikoli
přijetí privilegované služby nebo kvalifikaci SATA.

### Metadata instalátoru: přesný přenos a potvrzený zápis

Čistá instalace nesmí pokračovat po neúplném zápisu tabulky oddílů nebo
souborového systému. Produkční nástroj MBR `partition` nově odmítá krátké
čtení a zápis metadat, zachovává první chybu při uzavření a vyžaduje
úspěšné `fsync` před návratem úspěchu. Náhradní geometrie je možná pouze
u běžného souboru obrazu. Zařízení musí vrátit skutečnou geometrii a
rozsah sektorů musí odpovídat 32bitovým polím MBR; větší disky vyžadují GPT.

Produkční `mkfs.mfs` vyžaduje potvrzený zápis posledního zkušebního bloku
a druhý potvrzený zápis po vytvoření všech metadat a obsahu, včetně
kontroly uzavření. Selhání dotazu na geometrii nelze zaměnit za prázdný
obraz. Nativní libc vrací délku běžného souboru nebo skutečnou geometrii
zařízení, zachovává první chybu a uzavírá deskriptor. Formátovač již
neotevírá druhý zbytečný deskriptor. Při vkládání MFS vypíše počet
zapsaných bajtů až po úspěšném závěrečném potvrzení zápisu a uzavření.

Hostitelský test používá skutečný produkční kód obou nástrojů na
soukromém souboru disku 128 KiB. Vytvoří MBR, vloží 64 KiB MFS se
souborem, porovná jej bajt po bajtu se samostatně vytvořeným obrazem,
nezávisle načte inode, adresář a obsah souboru,
ověří zachování zaváděcí oblasti i konce disku a kontroluje běžné
chyby krátkého přenosu, potvrzení zápisu a uzavření. Běžný i UBSan běh,
kompilace skutečných objektů ELF32 IPC56 a ELF64 IPC56/120 i kontrola
nativního zjišťování velikosti a geometrie oddílů v obou IPC profilech prošly. Runcom
tyto kontroly zopakuje. Nejde o potvrzení atomického zápisu při výpadku,
provozu AHCI v hostovaném MINIXu, instalace nebo restartu ze SATA.
Ochrana produkčního vydání zůstává beze změny.

### Nativní zkouška formátování souborového systému v RAM

Do následujícího BIOS runcom testu s přihlášením jsou přidány skutečné
nativní nástroje `mkfs_mfs` a `cmp` z ověřeného instalačního inventáře
stejného IPC profilu a nezávisle vytvořený referenční obraz MFS 32 KiB.
Obsah má pevně určeného vlastníka UID/GID 1001. Kontrola RAM obrazu
vyžaduje přesný obsah všech přidaných souborů, ponechává stejnou rezervu
24 volných bloků pro pracovní soubory a nemění globální limit obrazu.
Obyčejný zaváděcí ani produkční obraz se nerozšiřuje.

Po předchozích archive/exec testech a úklidu vytvoří bootqa nový
soukromý běžný soubor pomocí skutečného nativního AMD64 formátovače.
Vyžaduje potvrzený zápis, porovná celý soubor s hostitelskou referencí
nativním cmp, spustí existující fsck.mfs pouze ke čtení a znovu porovná
obraz. Hostitelská kontrola vyžaduje nový přesný potvrzovací řádek
před konečným úspěchem. BIOS kvalifikace jej provede v obou IPC profilech.
Lokálně prošel hostitelský úsek formátování a porovnání (běžně i UBSan)
a kontrola rozpoznávání potvrzovacích řádků; skutečné spuštění v MINIXu
a ověření paměťových omezení čekají na CI. Nejde ještě o provoz skutečného
AHCI, připojení kořenového SATA filesystému, instalaci ani restart z disku.

### Identita SATA kořene a samostatný nativní EFI profil

Instalační inventář obsahuje nově skutečný dvouobjektový nástroj
`cdprobe`. Oba x86 datové modely překládají běžné produkční zdroje;
statické linkování a kontrolovaný AMD64 instalační inventář vyžadují
všech třináct nástrojů správného IPC profilu. Výběr kořene používá
podpis disku MBR nebo GUID EFI oddílu GPT, nikoli odhad čísla disku.
Neúspěšné čtení či uzavření nesmí vytvořit potvrzení výběru kořene.
Skutečné nástroje partition, gptsetup a cdprobe v běžném i UBSan
testu ověřily výběr MBR a GPT po přesunu ze slotu 0 do 3; shodné
identity dvou lokálních obrazů a chyba uzavření jsou odmítnuty.
Jde pouze o soukromé soubory obrazů. Překlady a částečné linky
produkčních objektů ELF32 IPC56 a ELF64 IPC56/120 prošly.

Nativní AMD64 EFI loader získává samostatný, zatím pouze sestavovaný
profil pro instalovaný SATA disk. Identitu načte ze skutečné cesty
EFI oddílu předané firmwarem a její délku z Device Path Utilities.
Do existujícího bufferu zaváděcích parametrů vloží podle pevného
profilu MBR nebo GPT přesný `rootmbr` či `rootesp` a `ahci=yes`;
zachová pořadí bajtů a sériovou konzoli. Číslo SATA portu není číslem
MINIX zařízení. Chybějící či jiné úložiště je odmítnuto.
Běžné i UBSan testy ověřily totožnou identitu i po přesunu portu
a odmítnutí jiného profilu či příliš malého výstupu.

Skutečné NBMake sestavení PE32+ pro vývojový i instalovaný profil
lokálně prošlo v IPC56 i IPC120 včetně kontroly importů a relokací.
Runcom sestaví oba profily. Instalovaný profil zůstává mimo export
vývojových médií a zatím se nespouští; teprve funkční RS/PCI/AHCI,
přepnutí kořene z RAM na SATA a přihlášení z instalovaného disku jej
opravňují k dalšímu plnému ověření. Ochrana produkčního vydání i BIOS
instalátoru zůstává beze změny.

CI117 sestavilo všech třináct instalačních nástrojů v obou IPC
profilech, ale zastavilo se na hostitelském UBSan testu krátkého
čtení, kde se očekávaný průchod testovacím rozhraním spolehlivě
neprojevil. Hostitelské testy proto překládají skutečné produkční
zdrojové jednotky s explicitními testovacími adaptéry až za systémovými
deklaracemi. Fortify i UBSan zůstávají zapnuté a každý test běžné
chyby I/O vyžaduje přesný potvrzovací řádek, nikoli pouze nenulový
návratový kód. Lokální běžné i UBSan testy MBR/MFS a identity kořene
prošly s Fortify. Produkční kód ani bezpečnostní podmínky se touto
opravou testu nemění.

### Samostatné RAM obrazy testů archivu a instalátoru

CI118 ověřilo hostitelské instalační testy s Fortify/UBSan, identitu
kořene, sestavení/linkování nástrojů a skutečný společný MFS obraz.
Společný RAM filesystem měl 9 203 712 bajtů (IPC56) a 9 207 808 bajtů
(IPC120); MEMORY požadoval 2295/2306 stránek ELF/zásobníku plus
64 stránek haldy, což překročilo stávající manifest 2304 stránek.
Kontrola správně zastavila běh před spuštěním hosta.

Namísto zvýšení limitu či snížení pracovní rezervy vznikají dva
samostatné přihlašovací RAM obrazy: původní gzip/pax archiv a opakovaný
exec, zvlášť skutečný nativní mkfs/cmp/fsck pouze pro čtení. Oba obsahují
tentýž menší předchozí obraz MEMORY, nikoli jeden druhého. Každý
samostatně musí splnit stávající limity služby a celkové zaváděcí
paměti, zachovat přesně 24 volných bloků MFS, ověřit oddělený inventář
a znovu nabootovat v BIOSu. Jádro, init a ostatní služby zůstávají
stejné. Vyžadují se oba potvrzovací řádky; běžný EFI boot a vývojová
média nadále využívají archivní kořen. Nejde o instalaci na SATA.

Lokálně prošel skutečný úsek generování prototypu, produkční hostitelský
mkfs a nezávislá kontrola obou běžných souborových inventářů v normálním
i UBSan sestavení. Větší běžná struktura odhalila nedefinovaný posun
znaménkového čísla při nastavení nejvyššího bitu bitmapy. Oprava používá
stávající bezznaménkový typ bitmapy, formát disku se nemění. Prošly
také samostatné konzolové testy přes roury a kontrola potvrzovacích
řádků. Skutečné spuštění obou nativních RAM obrazů čeká na CI.

CI119 nezávisle splnilo paměťové manifesty obou RAM obrazů:
celkem instalátor 4832 (IPC56) a 4952 (IPC120) stránek oproti
nezměněné rezervě 5120. Běžný BIOS archiv, EFI boot a vývojová média
uspěly. Oba samostatné instalační BIOS testy prošly přihlášením
a nativním formátováním, poté se zastavily při kontrole čtení.
Další test rozlišuje existenci a velikost běžného souboru od chyby
porovnání, vyžaduje obě nativní porovnání (běžný i streamovaný soubor)
a případně hlásí pouze pevnou oblast první odlišnosti. Streamovaná
diagnostika nemůže nahradit selhání původního porovnání.

CI120 v obou IPC profilech zúžilo chybu instalátoru na
`INSTALL_MFS_CMP_REGULAR_ONLY`: velikosti obou obrazů a kompletní
streamované porovnání souhlasily, selhalo běžné cmp dvou souborů.
Nativní AMD64 VM zatím ověřuje anonymní mapování, nikoli souborové
mmap. Produkční AMD64 cmp proto přímo používá stávající bufferované
porovnávání deskriptorů; i386 cesta s mapováním a oprávnění VM se
nemění. Před fsck pouze pro čtení jsou stále povinná obě úplná
porovnání obrazu a po fsck kontrola nezměněných dat. Hostitelské
testy sestavují skutečné cmp normálně i s UBSan, ověřují nepřítomnost
importů mmap/munmap v AMD64 modelu, rovnost, rozdíly, prázdné soubory,
posuny a porovnání přes více bloků. Opravu i skutečné fsck musí ještě
potvrdit nativní host v QEMU.

CI121 zopakovalo `INSTALL_MFS_CMP_REGULAR_ONLY` v obou profilech
i se skutečnou bufferovanou cestou cmp. Nepodporované souborové mmap
tedy není prokázanou příčinou zbývající chyby běžného porovnání.
Původní porovnání zůstává povinné; pevné kategorie nově rozlišují
návratový stav a operaci nad deskriptorem, bez zveřejnění výstupu hosta.

Nativní souborové mmap je samostatný vývojový milník. Lze navázat
na implementaci i386, ale uzavřený adresní prostor AMD64 zatím
povoluje jen ověřené anonymní oblasti a inventář fork/exec/ukončení
rozpoznává pouze tyto oblasti a připnutý obraz. Souborové oblasti
musí zachovat správnou evidenci stránek, životnost odkazu na soubor,
obsluhu výpadku stránky, unmap a uvolnění při ukončení procesu.
Soukromý zapisovatelný mapping nesmí měnit soubor. Nelze odstranit
stávající autorizační podmínku ani zaměnit MAP_SHARED za anonymní
kopii. Společná VM odmítá zapisovatelný MAP_SHARED rovněž na i386;
jeho doplnění potřebuje vlastní ověření koherence a zápisu.

`releasetools/test_amd64_file_mmap.c` definuje první běžnou sadu
přejímacích testů: sdílené a soukromé mapování pro čtení s posunem,
životnost po zavření deskriptoru, opakovaný unmap a soukromý zápis
bez změny souboru. Hostitelská kontrola normálně a pod UBSan není
ověřením nativního MINIXu. Stejný test musí projít nativně v obou
IPC profilech, následován ověřením fork/exec/exit a regresí
souborového systému. Do té doby zůstávají omezení VM beze změny.


### Nativní souborové mmap a běžné porovnání

CI123 sestavilo kontrakt mapování pro ELF32/ELF64. Oba instalační
RAM systémy se autentizovaly, běžné porovnání však v obou IPC
profilech skončilo `INSTALL_MFS_CMP_REGULAR_ERROR`. Příčinu ve VM
nebo MFS tedy dosud neprokázalo. Nový kandidát linkuje běžný test
mapování se skutečnými cílovými knihovnami, ukládá jej pouze
do instalačního kvalifikačního kořene a vyžaduje přesný nativní
výsledek. Test doplňuje fork po zavření deskriptoru, izolaci
soukromé kopie v potomkovi a exec/exit s živým mapováním.
Používá výhradně nový dočasný soubor v soukromém adresáři,
bez požadavku na časnou entropii. Samostatná kontrola MFS běží
i po chybě mapování; žádná z kontrol nesmí nahradit druhou.
Kontrola MFS vyžaduje přesné bajty testovacího programu a zachovává
stávající rezervu i limity zaváděcí paměti. Běžné cmp rozlišuje
chyby otevření a čtení a klasifikátor prochází celý diagnostický
soubor namísto prvního řádku. Libovolný výstup hosta se nezveřejňuje.

Jde o rozšíření testu a diagnostiky, nikoli dokončení produkčního
souborového mmap, úspěšný fsck, AHCI ani instalaci. Lokální normální
a UBSan test mapování a parser potvrzovacích řádků prošly; nativní
linkování, QEMU pro oba profily a regrese i386 čekají na CI.


CI124 sestavilo rozšířený kontrakt mapování proti skutečným hlavičkám
ELF32/ELF64 v obou IPC profilech, poté se zastavilo na hostitelském
výřezu instalačního skriptu: nový program v něm nebyl připraven.
Hostitelský test nyní sestavuje shodný zdroj s hostitelskou libc a
vyžaduje jeho úspěšný běh. Nezávislý test rozložení MFS obsahuje nový
soubor a nadále vyžaduje přesnou rezervu. Obě kompletní hostitelské
zkoušky partition/MFS včetně poruch I/O, Fortify a UBSan lokálně
po opravě prošly.

Před povolením souborových map je opravena další překážka společné
VM: asynchronní fronta VFS používala pevný 70bajtový stav callbacku,
zatímco mmap při IPC120 předává celou 128bajtovou zprávu. Zarovnaný
stav callbacku je nyní alokován samostatně od uzlu požadavku,
kopírování je ohraničeno a obě alokace se uvolňují po odpovědi nebo
při selhání alokace. Statické kontroly zachovávají existující limit
slab alokátoru, bez změny jeho pravidel nebo oprávnění VM. Izolovaný
hostitelský test spouští skutečné tělo fronty s obálkami zpráv
64/128 bajtů a ověřuje kopii stavu, dokončení fronty a rollback
alokací. Prošel normálně i pod UBSan; nativní sestavení a běh
VM jsou nadále samostatné podmínky.


CI125 prošlo kompletními hostitelskými kontrolami formátování,
porovnání a rozložení i všemi čtyřmi izolovanými testy fronty VFS
v obou IPC úlohách. Zastavilo se na hostitelském testu konzoly
přes roury, jenž stále předával původní sadu potvrzovacích řádků.
Test nyní vyžaduje nový řádek potvrzení mmap a odmítá jeho chybění
i výslovnou chybu následovanou úspěchem MFS. Aktualizovaný test přes
roury lokálně prošel; nativní QEMU kontroly zůstávají povinné.

### CI 126: nezávislé nativní výsledky instalátoru

IPC56 i IPC120 sestavily skutečný test mmap a RAM kořen instalátoru, dosáhly autentizovaného shellu a ohlásily `ARCHIVEQA_FILE_MMAP_FAILED_OTHER` a `ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE`. Druhý výsledek zužuje problém běžného cmp na čtení referenčního souboru přes vyrovnávací paměť; streamované porovnání stále prošlo. Neprokazuje skutečnou příčinu ve VM nebo MFS. Další test hlásí pevné kategorie chyb přípravy, flush, mapování a čtení reference bez zveřejnění obsahu souborů. Fronta VM VFS ponechá vlastnictví deskriptoru z FDLOOKUP do okamžiku jeho převzetí mapováním. Při odmítnutí mapování nebo zániku procesu využije již alokovaný požadavek pro FDCLOSE i při nedostatku paměti. Tím ještě není kvalifikován životní cyklus souborových map v uzavřeném AMD64 kořenu ani alokace fdref. Nativní mmap ani instalace dosud nejsou přijaty.

### Převzetí CI140 a kvalifikace nespustitelného zásobníku

CI140 (53277257139, 829e68be) selhalo ve fázi instalačního souborového
mmap v obou IPC profilech. Samostatná vývojová média BIOS/EFI i běžné
přihlášení a archivace v RAM kořeni prošly; porovnání MFS se podařilo,
ale mmap nikoli, takže instalace zůstává nekvalifikovaná. Panika
počáteční VM a odmítnutí modulu v pozdějším výstupu patří k povinným
negativním testům firmware, nikoli regresi běžného bootu. RS nadále
vrací ENOTSUP po práci s odděleným obrazem služby; RTC a devmand
závisejí na řádném vytvoření služby. V obou úlohách již chyběla
původní varování GNU-stack, heuristiky cache VM a cesty EFI.

Dosavadní kontrola programových hlaviček statických aplikací je nyní
společná také pro linkované služby a přípravu RAM kořene. Vyžaduje
nejméně dva segmenty LOAD, žádný INTERP/DYNAMIC, žádný zapisovatelný
a zároveň spustitelný LOAD a právě jednu RW (nespustitelnou) hlavičku
GNU_STACK. Kernel a firmware si zachovávají vlastní pravidla zavádění.
Hostitelské testy využívají skutečné běžné statické ELF32/ELF64;
chybějící či zdvojený doklad o zásobníku odmítají pouze v textové
podobě. Oprávnění obrazů služeb, runtime brány ani instalaci neměníme.

### SATA etapa 1: samostatné prvotní čtení a připojení hostitele

CI #153 pro ecb6b852 prošlo v IPC56 i IPC120 včetně nativního mmap a
instalačního testu MFS v RAM. Běžný start služeb však stále hlásí úplné
uvolnění odděleného obrazu a ENOTSUP (-86); dostupnost AHCI disku
nepotvrzuje. Nativní zkušební program má výslovný režim `--check-only`
pro přesný jednorázový počáteční obraz 16 MiB. Otevře disk pouze ke
čtení, ověří kapacitu celého zařízení a všechny počáteční bajty, zavře
soubor a vydá MINIX_AHCI_INITIAL_READ_OK. Nezapisuje ani neprovádí
flush. Stávající zkoušky zápisu/flush a čtení po restartu si zachovávají
samostatná potvrzení; jedno nemůže nahradit druhé. Diagnostika odlišuje
otevření, typ zařízení a ioctl geometrie. Hostitelské a adaptované
guest testy prošly normálně i s UBSan, včetně zachování bajtů a odmítnutí
nedostupného zařízení nebo nečitelné geometrie. Nejde o skutečný guest
SATA test.

Výslovná volba AMD64_BIOS_SATA_SCRATCH=yes pro BIOS test kořene v RAM
vytváří soukromý běžný zkušební soubor, připojí QEMU ICH9 AHCI a po
zastavení QEMU ověřuje všechny bajty hostitelského obrazu. Vyžaduje
stávající ověřené přihlášení ve skutečném jádře. Nepřijímá disk zadaný
volajícím a nemění autorizaci služeb. Úspěšné připojení hostitele a
přihlášení z RAM samo neprokazuje aktivaci AHCI v guestu, zápis, flush
ani instalaci.

Skutečná nativní zkouška IPC56 z BIOS s připojeným diskem skončila
úspěšně (přihlášení bootqa, ARCHIVEQA_FILE_MMAP_OK a
ARCHIVEQA_INSTALL_MFS_OK). Celý dočasný hostitelský disk zůstal po
zastavení QEMU nezměněný. Stejný guest hlásil ukončení nativní
transakce RS s -86 a devmand nedokázal otevřít /sys/events.
Připojení virtuálního hardware je tedy oddělené od dosud nedokončeného
startu služeb. Příprava nativní služby událostí zařízení sestavuje
skutečný devman a libvtreefs vedle předchozích linků PCI, AHCI a ACPI,
bez přidávání těchto obrazů do bootovacího seznamu či změny přijímání
služeb.

Samostatné úplné linkové zkoušky s nativními SDK56 a SDK120 skončily
obě s návratovým kódem nula. Ověřily skutečné ELF64 DEVMan (čtyři
jednotky, deset jednotek libvtreefs), ACPI, PCI a AHCI bez nevyřešených
silných symbolů a se stávající kontrolou segmentů. Každý profil má
samostatný čtyřobrazový artefakt s manifestem SHA-256. Stávající runcom
vytváří a ověřuje artefakt odděleně od seznamu bootovacích služeb a
připojuje privátní SATA obraz k již existujícímu instalačnímu BIOS
testu, místo přidání dalšího startu. Pro skutečné I/O v guestu je
nutné dokončit autorizovaný životní cyklus služeb.

### Samostatný úložný kořen (pokračování etapy 1)

Pokus přidat čtyři úložné binární soubory do stávajícího instalačního
testu vytvořil plně ověřený MFS obraz 9 326 592 bajtů, ale nativní
kontrola MEMORY správně odmítla 2 325 ELF/stack a 64 heap stránek
proti stávajícímu limitu 2 304 stránek. Tento limit nezvyšujeme
a neodstraňujeme existující instalační testy. Místo toho
X86_STORAGE_LINK_STAGING=yes se stávajícím ověřeným přihlášením,
X86_STORAGE_LINK=yes, samostatným exportem a X86_ARCHIVE_GUEST_CHECK=no
vytváří oddělený úložný kořen. Automaticky se nestartuje žádná
služba. Běžné archivní a instalační profily zůstávají nezměněné.
Po strip se ověřují skutečné ELF/loadable bajty, přesný seznam
SHA-256 a profil IPC; nezávislá kontrola MFS vyžaduje všechny čtyři
soubory v přesných cestách služeb. Skutečné hostitelské normální/UBSan
testy MFS zachovávají rezervu 24 bloků archivního i instalačního
profilu a obvyklých 16 bloků úložného kořene, včetně kontroly záměn.
Nativní boot odděleného kořene je samostatný krok ověření.

Skutečný samostatný úložný kořen IPC56 má 8 892 416 bajtů. Se všemi
čtyřmi ověřenými službami používá MEMORY 2 219 payload stránek a
64 heap stránek (limit 2 304); celý start dvanácti obrazů potřebuje
5 067 ze stávající rezervy 5 376. Nativní BIOS zkouška v QEMU s
privátním SATA řadičem a diskem dosáhla ověřeného přihlášení bootqa
a skončila úspěšně; celý hostitelský dočasný disk zůstal nezměněný.
Běžná servisní transakce stále hlásila -86. Jde o ověření sestavení
úložného kořene, nikoli aktivaci jeho spustitelných služeb.

Samostatně sestavený úložný kořen IPC120 rovněž dokončil skutečný
BIOS boot a přihlášení s týmž privátním SATA zařízením QEMU a
nezměněným hostitelským obrazem (návratový kód nula). MFS má
8 912 896 bajtů, MEMORY používá 2 235 payload a 64 heap stránek
(2 299 z 2 304) a celý boot využívá 5 193 z rezervy 5 376.
Zbývajících pět stránek MEMORY nestačí k libovolnému přidávání
programů. Oba profily zachovávají původní limity a neprohlašují
aktivaci služeb.

### Nativní příprava služby RS přes PM

CI #155 ověřilo oba IPC profily i sestavení oddělených úložných obrazů.
Nativní start služby stále končil po úklidu ENOTSUP. Oddělený obraz
RS nyní připravuje kompletní evidenci připnutých regionů pomocí
nezávisle procházené tabulky stránek. Logické brk může být nezarovnané;
ověřená rezerva následuje po zarovnaném konci dat. Dočasný záznam VM
se nikdy nezapisuje do procesové tabulky. Před uvolněním oddělených
stránek je uvolněna veškerá evidence; počet se vrací až po úklidu.

PM používá stejnou kontrolu skutečného volajícího RS a volného dynamického
slotu při preflightu i stávajícím nativním forku služby; rezervované
bootovací sloty se pro dynamickou službu nevolí. i386 zůstává beze změny.
Samostatný nativní validační požadavek PM nyní zprostředkuje přípravu
obrazu RS v jednom synchronním volání, pozoruje volný dynamický slot a
předá VM deskriptor grantu. Granty pouze ke čtení stále patří výhradně VM.
PM nečte ELF ani zásobník, nerezervuje slot, nevytváří PID, nepublikuje
endpoint ani nemění privilegia. VM ověřuje přesný zdroj PM, identitu
grantů RS a dostupný dynamický slot. Neočekávaný úspěch je chybou;
odpověď nese pouze ukazatel, že endpoint nevznikl, a omezený počet
uvolněných stránek. Původní přímá validační operace nezískala nové
pravomoci.

Skutečné extrahované běžné testy PM/RS/VM normálně i s UBSan a kontroly
architektury/IPC i386 a AMD64 prošly. Skutečný nativní BIOS boot IPC56
samostatného úložného kořene v QEMU ověřil zprostředkovanou přípravu,
všech 186 evidovaných stránek a jejich úklid, přihlášení UID1001 a
nezměněný soukromý hostitelský SATA obraz. Nativní transakce stále
záměrně vrací ENOTSUP: nezávislé převzetí jádrem a skutečný start
služby ještě nejsou ověřeny.

Samostatně sestavený obraz IPC120 rovněž prošel skutečným ověřeným
BIOS bootem úložného kořene v QEMU s novým potvrzením přes PM:
194 evidovaných stránek a všech 194 uvolněno, -86 zachováno.
Celý boot používá 5 199 ze stávajících 5 376 rezervovaných stránek.
Dočasný hostitelský SATA obraz se nezměnil. IPC56 využil 5 075
z 5 376. V obou případech se jedná o validační transakci obrazu
s uvolněním, nikoliv výsledek aktivace služby.
