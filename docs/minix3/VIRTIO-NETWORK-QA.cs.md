# i386 – izolované testování sítě VirtIO

Stávající test VirtIO nastavuje statickou IPv4 adresu a provádí ping na
soukromou virtuální bránu. Výchozí test zůstává beze změny. Nový volitelný
test jej rozšiřuje na samostatném dočasném obrazu HDD pro legacy i moderní
PCI VirtIO. Nikdy se nepoužívá fyzický nebo sdílený disk.

## Lokální kontrola testovací infrastruktury

```sh
sh releasetools/test_virtio_network_probe.sh
```

Ověřuje běžný průběh i selhání pomocí náhrad příkazů, zarámování sériového
přenosu a skutečný parser parametrů. Neprobíhá síťová komunikace a výsledky
nejsou důkazem funkčnosti sítě hostovaného MINIXu.

## Nativní test hostovaného systému

Použij poslední ověřený i386 HDD obraz a stávající OVMF firmware. Pro každý
běh připrav vlastní kopii proměnných OVMF a samostatný výstupní adresář.
Spusť stávající `releasetools/test_minix_uefi.py` s parametry
`--virtio --virtio-net --virtio-net-functional`; pro moderní PCI přidej
`--virtio-modern`. Doplň čtyři běžné argumenty harnessu (HDD obraz,
kód OVMF, dočasné proměnné a adresář výsledků).

QEMU používá izolovaný uživatelský backend s `restrict=on`, pevnou
soukromou IPv4 a ULA IPv6 sítí a přesně určeným začátkem DHCP poolu.
Bez port forwardingu a bez přístupu k veřejným cílům.

Skutečný MINIX musí splnit:

1. Původní ping ze statické IPv4 adresy na virtuální bránu.
2. Odstranit statickou adresu, získat od vestavěného DHCPv4 serveru
   odlišnou adresu 10.0.2.42 a ověřit lease, routu a ping; následně
   DHCPv4 klienta ukončit s uvolněním adresy.
3. Nakonfigurovat a otestovat statickou ULA IPv6 adresu, potom ji odstranit.
   Před SLAAC nesmí existovat adresa z testovacího prefixu.
4. Získat prostřednictvím dhcpcd a router advertisement použitelnou SLAAC
   adresu v ohlášeném privátním /64, provést IPv6 ping a klienta ukončit.
   DHCPv6 je v tomto kroku výslovně vypnut.

Nepoužívá se externí DNS ani běžný skript dhcpcd; pro tento dočasný test jej
nahrazuje `/usr/bin/true`. Musí projít každý krok a v sériovém protokolu
musí být skutečný výstup `MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK`.
Selhání libovolného kroku znamená selhání testu; existující kontrola
moderního ovladače zůstává povinná. Volitelný test má vlastní omezený čas,
ostatní časové limity se nemění.

Nativní QEMU běh této nové zkoušky zatím nebyl místně proveden.
Stavové DHCPv6, DHCP server v MINIXu, DNS, TCP a UDP přes VirtIO vyžadují
další samostatné izolované testovací protějšky; nelze je odvozovat
z úspěchu SLAAC nebo IPv4 pingu. Fyzická síť a Wi-Fi nejsou součástí.

Reference: [Dokumentace QEMU – user-mode networking](https://www.qemu.org/docs/master/system/invocation.html).

## Výběr rozšířené zkoušky v CI

Stávající plné CI nadále testuje legacy i moderní VirtIO. Dokud nebude
nová nativní zkouška ověřena, zapíná se výslovně parametrem
`virtio_network: true` v ručním spuštění workflow nebo značkou
`[minix-network]` v integračním commitu. Automaticky se vyberou oba
VirtIO běhy i bez parametru `virtio_runtime`. Původní bootovací
kontroly zůstanou a přidá se `--virtio-net-functional`.
Skutečný výsledek hostovaného systému musí potvrdit DHCPv4, statické
IPv6 a SLAAC; závěrečná akceptace nezávisle ověří výběr testů.
Lokální testy infrastruktury proběhnou vždy před sestavením. Bez
výslovného požadavku se stávající plný ani cílený běh nemění.

## Navazující opravy CI #132

Oba režimy VirtIO v [CI #132](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52750317793)
skutečně získaly nabídku i DHCPv4 adresu 10.0.2.42 od 10.0.2.2 a vytvořily
připojenou trasu. Čtení lease přes dhcpcd -U pak selhalo; příčina absence
souboru zatím není prokázána a test IPv6 nebyl dosažen. Historická chyba
návratového kódu -U je opravena pro obě rodiny adres. Test vyžaduje
existující zapisovatelný adresář, odmítá starý lease a ověřuje neúspěch
čtení neexistujícího lease. Kladný test vyžaduje neprázdný skutečný soubor,
dekódovanou adresu a identifikátor serveru, připojenou trasu na vybraném
rozhraní a ping na privátní bránu. Pokud server oznámí router DHCP, musí
odpovídat výchozí trasa; bez oznámení se neočekávaná výchozí trasa odmítá.
Izolace QEMU zůstává zachována. Diagnostika zaznamená skutečný zápis či
jeho odmítnutí; nevytváří náhradní lease. 23 hostitelských kontrol
řídicího toku není důkazem provozní funkčnosti hostovaného systému.

Samostatná UEFI kontrola ochrany již rozděleného disku zaznamenala občasné
vypršení času bootu před přihlášením; ochrana připojeného disku prošla.
Dočasný diskový obraz zůstal bajtově totožný. Sériový výpis skončil po
uvolnění bootovacího ramdisku s varováním o zastaralém endpointu plánovače;
není to důkaz příčiny čekání. Bootovací skript nyní vypisuje před zahájením
inicializaci účtování, konfiguraci jednotlivých služeb a kořenové služby.
Pořadí volání ani autorizace se nemění. Limit 300 sekund i obě ochranné
zkoušky zůstávají povinné.

CI #133 potvrdilo skutečný zápis DHCP lease v obou režimech VirtIO a jeho
neprázdný soubor. Při čtení podle názvu rozhraní ale vyhledávání probíhalo
před otevřením dotazovacích deskriptorů démona. Povinný dotaz na aktivní
linkovou adresu proto selhal a záložní čtení zkusilo `vio0` místo skutečné
cesty lease. Režim výpisu nyní otevírá stávající dotazovací deskriptory až
při nalezení odpovídajícího rozhraní, bez směrovacího listeneru. Výpis podle
neodpovídajícího názvu souboru je stále bez těchto deskriptorů. Běžný démon
zachová původní pořadí a všechny kontroly. Hostitelská zkouška používá
inertní náhrady deskriptorů a kontroluje obě pořadí i úklid při chybě.
Skutečný výpis DHCP a IPv6 ověří až běh v hostovaném systému.

Dva BIOS testy CI #133 nesprávně vyhodnotily novou informaci o inicializaci
přihlašovacích záznamů jako fatální chybu. Informace o průběhu používají
vlastní prefix; klasifikace skutečných chyb, pořadí služeb a časové limity
zůstávají zachovány. Skutečný klasifikátor ověřuje všech 14 informačních
řádků a detekci skutečné chyby po každém z nich.

CI #134 potvrdilo skutečné DHCPv4, výpis lease i ping na bránu v obou
režimech VirtIO (`MINIX_VIRTIO_DHCP4_OK`). Následující příkaz ifconfig pro
statickou IPv6 adresu vypsal nápovědu. Skutečné sestavení libc volilo
`USE_INET6=yes` a zdroje IPv6, ale vynechalo `-DINET6`; numerické adresy IPv6
v getaddrinfo a getnameinfo proto nebyly zkompilovány. Příznak se obnoví
pod stejnou podmínkou volby IPv6; výslovně vypnuté sestavení zůstane
vypnuté. MINIX lwIP nemá sysctl NetBSD pro politiku výběru adres, takže
libc použije stávající návrat pro nepřítomnou politiku bez vymyšleného
identifikátoru či dotazu na neexistující funkci jádra. Pět dotčených zdrojů
resolveru/sítě se s příznakem kompiluje v nativním modelu ELF32; výchozí,
zapnutá i vypnutá volba jsou nezávisle kontrolovány v Makefile. Sonda
hlásí přesnou chybu konfigurace a před pingem vyžaduje použitelnou adresu
s prefixem /64. Skutečnou statickou IPv6 a SLAAC ověří až další kompletní
CI v hostovaném systému; externí konektivita ani DHCPv6 nejsou potvrzeny.

CI #135 opět potvrdilo skutečné DHCPv4 v obou režimech. Příkaz konfigurace
statické IPv6 již skončil úspěšně, ale další kontrola použitelnosti adresy
selhala. Výsledek výpisu po konfiguraci nebyl v logu, proto z tohoto logu
nelze určit skutečný stav adresy. Původní dvě sekundy jsou kratší než
sekvence DAD v MINIX lwIP: tři sondy v sekundových intervalech a následný
tik časovače pro přechod do stavu preferred. Sonda nyní čeká nejvýše osm
sekund na přesnou použitelnou adresu /64; při duplicitním, zastaralém nebo
odpojeném stavu ihned selže a při neúspěchu vypíše poslední stav. Nadále
vyžaduje úspěšný ping na soukromou bránu, odstranění adresy a nezávislou
kontrolu SLAAC. DAD ani celkové časové limity hostovaného systému se nemění.
Hostitelské zkoušky pokrývají zpožděné dokončení, trvale nepotvrzenou,
chybějící či chybnou adresu, chybu výpisu a brány. Skutečná statická IPv6
a SLAAC zůstávají k ověření v hostovaném systému.

CI #136 vypsalo nastavenou použitelnou adresu fd00:6d69:6e69:78::15/64
v obou režimech. Při běžné kontrole POSIX tříd znaků však převzatý awk
skončil chybou. Lexikální analyzátor pro ctype chybně procházel 259
interních pozic DFA místo nenulových hodnot unsigned char. Oprava
používá mez UCHAR_MAX, nemění kapacitu DFA ani kontroly rozsahu libc.
Hostitelský test linkuje skutečný lexer a pomocné funkce pro buffery,
ověřuje všech 12 tříd v kladné i negované podobě s kontrolou rozsahu.
Sonda v hostovaném systému před sítí samostatně vyžaduje funkční POSIX
třídy znaků v awk. IPv6 brána a SLAAC stále čekají na ověření.

CI #137 v obou režimech potvrdilo skutečné DHCPv4 a statické IPv6 včetně
pingu na soukromou bránu. Pro SLAAC dorazilo oznámení routeru, ale
převzatý dhcpcd je záměrně ignoroval, protože izolovaná síť QEMU nabízí
pouze privátní prefix ULA bez veřejného prefixu či spravované adresy.
Dokumentovaná volba `ipv6ra_accept_nopublic` je nyní zapnutá výhradně v
dočasné IPv6 konfiguraci jednorázové testovací sondy. Zdroj démona ani
výchozí konfigurace systému se nemění. Izolace sítě, přesný prefix ULA
/64, použitelná nová adresa, odstranění statické adresy a skutečný ping
na soukromou bránu zůstávají povinné. Hostitelské testy navíc odmítají
jiný prefix, nesprávnou délku prefixu, původní statickou adresu i
duplicitní adresu SLAAC. Skutečné SLAAC a celý výsledek ověří až běh QEMU,
DHCPv6 ani přístup k externí síti se netestují.

CI #138 potvrdilo DHCPv4, statické IPv6 a SLAAC v obou režimech VirtIO.
Následující SCSI I/O selhalo; CI #139 doplnilo protokolování SCSI.
Sestavení a běžné kontroly BIOS/UEFI prošly, obě úlohy VirtIO však
vypršely před SCSI (legacy při IPv4 pingu a modern při statickém IPv6
pingu). Příčina timeoutů ani nová chyba SCSI tím nejsou prokázány.

Při požadavku na kvalifikaci zařízení nyní CI používá dva nezávislé
nové obrazy pro každý transport: Block a omezenou síť samostatně,
Block, RNG, SCSI a izolované 9P pouze pro čtení samostatně bez síťové
karty. Původní síťová sonda, všechny kontroly v hostovaném systému,
časové limity, ověření zápisu na zkušební disk a kontrolní součty
artefaktů zůstávají. Souhrnná akceptace vyžaduje přesný výběr matice
a úspěch všech zvolených částí, jejich diagnostika se však nepodmiňuje
úspěchem jiné části. Pouze síťové CI nadále využívá dvě úlohy.
Hostitelské testy ověřují volbu a akceptaci; skutečný QEMU běh je nutný.

CI #141 dosáhlo nezávislé zkoušky SCSI v obou režimech PCI. Běžný
zápis 4096 bajtů vrátil délku dokončení 4204: odpověď o 108 bajtech
plus odchozí data. QEMU započítává délku přenosu v obou směrech.
Ovladač upraví pouze tento přesný součet u zápisu na velikost odpovědi;
kontroly identifikátoru, odpovědi, sense, zbytku a pokrytí čtení zůstávají.
Deskriptory ani pravidla opakování zápisu se nemění. Hostitelský test
ověřuje obě konvence i zpětné čtení z vlastního paměťového disku.
Skutečný zápis na disk hostovaného systému, 9P a nezávislé síťové
časové limity ještě vyžadují kvalifikaci v QEMU.

### CI #143: diagnostika timeoutu běžného pingu na bránu

Obě oddělené úlohy zařízení ověřily RNG, skutečný zápis/čtení SCSI včetně
obsahu disku po vypnutí QEMU a dva cykly připojení/čtení/odpojení 9P.
Síťové úlohy dokončily předchozích 41 kontrol a skončily po hlavičce
IPv4 pingu. QMP ukazuje běžící host, nečinné CPU (HLT) a přerušení;
konkrétní čekající volání z toho nelze určit. Stávající režim `ping -v`
na MINIXu zaznamená nejvýše 24 záznamů na proces před voláním a po návratu
send, poll (včetně požadované čekací doby v ms) a receive. Pořadí volání,
časové limity, errno i kontrola odpovědi se nemění. Izolovaná zkouška IPv4
používá tento režim a stejnou soukromou bránu; nepřidává nový přístup ani
externí provoz. Jde o zpřesnění diagnostiky, nikoli potvrzenou opravu timeoutu.

### CI #144: dokončená cílená kvalifikace

[CI #144](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52919844901)
dokončilo všech 14 vybraných úloh úspěšně; 10 volitelných úloh bylo
vynecháno. Oba síťové režimy VirtIO (legacy a modern-only) dokončily
113 příkazů v hostovaném systému a všech 115 časových kontrol včetně
DHCPv4, statického IPv6, SLAAC a izolované brány. Obě úlohy zařízení
dokončily 60 příkazů a všech 62 časových kontrol včetně dvou cyklů RNG,
zápisu/čtení/uzavření SCSI a nezávislého ověření zápisu na zkušebním
disku hostitele, i dvou cyklů připojení/čtení/metadat/odpojení 9P pouze
pro čtení s odmítnutím zápisu a odkazu. Boot BIOS/UEFI, vybrané
instalace, souhrnná akceptace a balení obrazů prošly. Definitivní
odstranění dřívějších občasných síťových timeoutů tím není prokázáno.

Následuje plná kvalifikace: rozšířený běh a SMP, čistá instalace
USB→SATA, oba režimy přeinstalace MBR/GPT, BIOS USB, displej a klávesnice,
oba transporty a rozsahy VirtIO a finální balení. Stávající volby
commitu pro tuto integrační větev jsou `[minix-extended]`,
`[minix-bios-usb]`, `[minix-network]` a
`[minix-virtio-devices]`. Samotná cílená kvalifikace nestačí
pro povýšení stable/master.
