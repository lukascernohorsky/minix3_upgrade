# Přenositelná architektura ovladačů

[English](DRIVER-ARCHITECTURE.md) | **Čeština**

[README](../../README.cs.md) · [Sestavení](BUILD.cs.md) · [Testování](TESTING.cs.md)

## Cíl návrhu

Společnou logiku zařízení vyvíjíme jednou pro i386 a amd64 a rozdíly
oddělujeme v připojovací vrstvě; nevytváříme dva nezávislé ovladače.
Zachováváme mikrojádro MINIX, IPC založené na zprávách, izolaci služeb
i model jejich obnovy. Jde o vývojovou konvenci pro budoucí porty, nikoli
o tvrzení, že ji všechny existující ovladače splňují nebo že je připraveno
nativní vydání pro amd64.

Inspirací je rozdělení logiky řadiče nezávislé na architektuře (MI),
připojovacích vrstev sběrnic a kódu závislého na architektuře (MD) v NetBSD.
Model připojování v jádře NetBSD slouží jako reference, nenahrazuje služby MINIXu.

## Rozdělení odpovědnosti

| Část | Odpovědnost |
| --- | --- |
| Společné jádro (MI) | Logika protokolu v C, stav zařízení, vyjednávání vlastností, metadata přenosových formátů a deskriptorů a běžná evidence v paměti procesoru. Bez předpokladů o šířce ukazatele či adresy sběrnice. |
| Tabulky modelů zařízení | Výslovný seznam ID, verzí, funkcí a zdokumentovaných odchylek modelů. Nezávisle na výběru architektury; identifikované zařízení není automaticky ověřené. |
| Připojovací vrstva sběrnice | Vyhledání a rezervace zařízení prostřednictvím odpovídajícího rozhraní MINIXu, převod prostředků a operací sběrnice na účelově omezené rozhraní ovladače. PCI, USB a další vrstvy mohou sdílet stejnou logiku protokolu. |
| Architekturní vrstva (MD) | Pouze nepřenositelné rozdíly, například mapování adres platformy a požadavky na pořadí operací. Nedublovat logiku protokolu pod podmínkami i386/amd64. |
| Služba MINIXu | Vlastní stav instance a propojení s existujícími rozhraními ovladačů a IPC, SEF a RS. Start, běžný provoz, ukončení a obnova mají výslovně vymezené a samostatně ověřované stavy. |

Pro přenosové formáty používáme celočíselné typy s pevnou šířkou a na
rozhraních OS skutečné adresní a velikostní typy MINIXu. Nezaměňujeme ukazatele
s fyzickými adresami nebo adresami zařízení; nativní rozložení struktury
není přenosový protokol. Výslovně respektujeme pořadí bajtů a požadované
zarovnání. Adaptér hardwaru a společný datový model musí jít testovat
samostatně. Nové sdílené rozhraní zavádíme až při potřebě více skutečných
připojení; nevytváříme předem univerzální kompatibilní běhovou vrstvu.

## Integrace služeb MINIXu

Využíváme existující rozhraní MINIXu pro PCI, prostředky a knihovny ovladačů.
Nepřenášíme mechanismy autokonfigurace, zámků jádra, bus-space/DMA ani wscons
z NetBSD. Experimentální službu připojujeme jen výslovným povolením příslušného
profilu. Oprávnění služby a ověřené vlastnictví prostředků zůstávají oddělené
od společného kódu. Před tvrzením o obnovitelnosti služby dokončíme a otestujeme
start, ukončení, uvolnění prostředků a obnovu prostřednictvím RS/SEF. Změna
softwarového stavu nedokazuje zastavení zařízení; vlastnictví hardwarových
prostředků a dokončení operací vyžadují samostatný důkaz. Neaktivujeme
neověřený přenos ani nezavádíme automatický start při bootu pouze na základě
úspěšných testů společného jádra.

## Příklady v současném stromu

Příklady odpovídají snapshotu `ef00fc47dbb45ac85d0a196c139ded0420b527b1`;
následující popis nedokazuje fungování na fyzickém hardwaru.

- USB2: [deskriptor zařízení](../../minix/drivers/usb/usb2hcd/device_descriptor.c)
  a [metadata hubu](../../minix/drivers/usb/usb2hcd/hub_metadata.c) oddělují
  interpretaci dat od přístupu k řadiči.
  [Služba USB2](../../minix/drivers/usb/usb2hcd/README.md) má dílčí podporu řízení
  a metadat; neprokazuje nativní funkčnost USB disků ani USB HID za běhu.
- VirtIO: [sestavení libvirtio](../../minix/lib/libvirtio/Makefile) sdílí
  transportní část a samostatná jádra rodin zařízení, například
  [přípravu dat entropie](../../minix/lib/libvirtio/virtio_rng_core.c).
  Připravené jádro neznamená funkční zařízení v hostovaném systému; viz
  [ověření VirtIO](VIRTIO.cs.md).
- ALE: [evidence front](../../minix/drivers/net/ale_probe/ale_queue.c)
  je oddělena od [experimentální řídicí služby](../../minix/drivers/net/ale_probe/ale_probe.c).
  [Dokumentace ALE](../../minix/drivers/net/ale_probe/README.md) vysvětluje
  diagnostická omezení. Nejde o ověřené síťové rozhraní na Eee PC 1000H.

## Sestavení a ověřování

Zachováváme shellový `build.sh` a nástroje bmake. Cíl volíme při zahájení
sestavení, nikoli v jádru protokolu: i386 používá dvojici stroj/architektura
`i386/i386`; samostatný port amd64 používá `amd64/x86_64`. Nástroje, objektové,
cílové i release adresáře oddělujeme. [Návod pro i386](BUILD.cs.md) popisuje
ověřené sestavení. Výběr cíle amd64 je součástí vývoje portu; neznamená hotové
nativní 64bitové vydání. Python může zůstat v existujících testovacích
nástrojích, nesmí se však stát systémem sestavení ani výběru architektury.

Pro každý PR ovladače:

1. Zaznamenat zdrojovou revizi, zamýšlený model zařízení, dotčená rozhraní,
   stav připravenosti a případné závislosti na architektuře.
2. Spustit společné C testy s přísnými varováními překladače, podle vhodnosti
   i UBSan a statickou analýzu. Samostatně sestavit skutečné objekty s cílovými
   hlavičkami pro ELF32 a ELF64, pokud to stav portu umožňuje, a dle potřeby
   v konfiguracích UP/SMP. Porovnat veřejné ABI a rozložení přenosových formátů.
3. Samostatnými kvalifikačními testy doložit linkování služby, start a
   běžný provoz ve virtuálním systému s pozorovatelnými výsledky. Prověřit
   běžné ukončení a obnovu RS, nejen inicializační hlášení. QEMU je primární
   virtuální cíl; bhyve, Xen a fyzický hardware ověřovat zvlášť.
4. Neověřenou funkčnost ponechat vypnutou. Výsledek označit podle úrovně:
   hostitelský test, cílový objekt/linkování, virtuální provoz nebo fyzický
   provoz. Žádná úroveň automaticky nedokazuje další. Stabilní master ponechat
   beze změny, dokud požadované úplné CI neprojde pro přesný začleněný commit.

Existující lokální vstupní testy zahrnují
`sh releasetools/test_usb2hcd.sh`,
`sh releasetools/test_virtio_rng_core.sh` a
`sh releasetools/test_ale_probe.sh`. Ověřují dílčí etapy, nikoli kompletní
funkčnost zařízení.

## Reference NetBSD a licence

Používáme neměnný [referenční strom NetBSD 11](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064).
U každého portu zaznamenáme zdrojový repozitář, přesný commit, soubor a
revizi, co bylo adaptováno a co bylo nezávisle implementováno podle veřejné
specifikace. Zachováváme příslušná autorská práva, licence a vyloučení
odpovědnosti jednotlivých souborů; tam, kde to licence vyžaduje, i oznámení
pro binární distribuci. Nepředpokládáme stejnou licenci všech souborů.
Místní úpravy vedeme samostatně, aby se daly zopakovat budoucí kontroly
proti zdrojové verzi.

Koncepční reference: [návod NetBSD k bus space](https://wiki.netbsd.org/tutorials/bus_space_tutorial/)
a [driver(9)](https://man.netbsd.org/driver.9). Popisují model ovladačů v jádře
NetBSD; pro MINIX adaptujeme pouze rozdělení odpovědnosti.

### Společné PCI a x86 IRQ hlavičky pro úložiště AMD64

Původní definice PCI registrů MINIXu mají jediný veřejný
architektonicky nezávislý zdroj `minix/pci_regs.h`. Obě hlavičky
`machine/pci.h` na něj odkazují. Společná x86 hlavička přerušení
zachovává původní hodnoty PIC/APIC a vektorů i386, zatímco veřejná
hlavička AMD64 popisuje současných šestnáct hardwarových IRQ bez
převzetí historických softwarových bran i386. Instalační seznamy
hlaviček a vydání obsahují nové cesty právě jednou.

Ze skutečného produkčního Makefile AHCI lze přeložit běžný objekt
`ahci.o` s přísnou kontrolou formátovacích řetězců proti
instalovaným hlavičkám ELF32 a ELF64, pro oba nativní profily IPC AMD64
a varianty UP/SMP. Diagnostické argumenty používají přesné celočíselné
typy. Původní kontrola rozsahu 32bitového PCI BAR zůstává zachována
před typově správným převodem na ukazatel. Importy PCI/VM/IRQ
zůstávají skutečnými závislostmi služeb. Jde o ověření překladu,
nikoli aktivaci zařízení ani DMA. Produkční start úložiště AMD64
zůstává nezměněn, dokud nebudou ověřeny skutečné PCI služby,
poskytovatelé přerušení a mapování a běžný diskový vstup/výstup.
Instalace ani restart zatím nejsou ověřeny.

### Připojení VirtIO RNG

Volitelná [služba RNG](VIRTIO.cs.md) vlastní PCI/DMA/IRQ; random service
vlastní svůj pool. Sdílená staging část nedokazuje zastavení hardwaru.
Ověřený grant s omezenou délkou přenáší dokončené bajty bez rozšíření
IPC zprávy či přiznání entropie zařízení. Test objektů a guest test
zůstávají samostatné.

### Připojení VirtIO Console

Oddělené RX/TX fronty a grantové raw znakové rozhraní vlastní volitelný
ovladač. PTY adaptér využívá line discipline stávající PTY služby
namísto duplikace terminálového chování v HW ovladači. Nejde o
přesměrování bootovací konzole ani důkaz funkčnosti v guestu.

### Připojení VirtIO-SCSI

SCSI příkazy používají společný PCI transport a oddělenou DMA bounce
oblast. Existující blockdriver a parser oddílů obsluhují požadavky
MINIXu; do grantů se kopírují pouze ověřená dokončená data. První
volitelný profil má jeden pevný target/LUN na řadič, nikoli dosud
kvalifikované guest či fyzické zařízení.

### Připojení VirtIO 9P

Volitelná souborová služba pouze pro čtení vlastní PCI transport,
DMA buffery, 9P relaci a fidy. Existující fsdriver zajišťuje rozhraní
VFS a datové granty. Identita z protokolu se kontroluje před předáním
nativních čísel inode, oprávnění hostitele se nepřebírají. Izolovaný
export nepovoluje zápis, odkazy, vnořené ani kořenové připojení.
Hostitelský test protokolu není důkazem provozu v guestu.

### Připojení VirtIO-FS

Volitelný FUSE klient používá společný moderní PCI transport,
požadavkovou a prioritní frontu pro životní cyklus uzlů. VFS adaptér
pouze pro čtení omezuje evidenci uzlů a handle, odděluje počty lookup
od lokálních referencí; nepřebírá oprávnění hostitele a nepodporuje
měnící operace ani DAX. Provoz s guestem a daemonem čeká na ověření.

### Připojení VirtIO Input

Volitelný driver vlastní moderní VirtIO fronty událostí a stavů,
DMA buffery a překlad hostitelských kódů na existující USB HID
rozhraní inputdriver. Vlastnictví zařízení a směrování do TTY
náleží input serveru; kontrolované schopnosti, omezené zpracování
a uvolnění stisknutých kláves oddělují stav zařízení od systému.
Hostitelský test nenahrazuje guest kvalifikaci.

### Připojení VirtIO GPU

Volitelný 2D framebuffer používá společnou moderní PCI řídicí frontu
a vlastní backing paměť zdrojů. Existující framebufferové ioctl
a granty jsou oddělené od životního cyklu GPU zdroje. Fenced transfer,
změna scanoutu, detach a unref chrání vlastnictví DMA; při chybě
reset předchází uvolnění. Klientům se nepředávají fyzické adresy.
Hostitelské testy a kompilace guest probe nejsou důkazem provozu
skutečného obrazu.

### Připojení VirtIO Sound

Volitelná PCM služba implementuje existující znakové audio ABI
nezávisle na nepřetržitém hardwarovém DMA modelu libaudiodriver.
Společný moderní PCI transport nese control, event, TX a RX.
Stavy streamů, kontrola dokončení a privátní DMA buffery oddělují
vstupní a výstupní operace od grantů aplikací. Nízká latence ani
reálný provoz s hostitelským audio backendem nejsou kvalifikovány.

### Synchronizace s i386 CI 146 (31. 12. 2026)

Kandidát AMD64 zahrnuje ověřený i386 master
`c69c67fec88030175d35212b39153e1acd0c0bc1`. Produkční seznam VM
obsahuje i společný objekt evidence vlastnictví fyzických stránek,
manifesty libminc zahrnují společnou funkci explicitního nulování.
Strukturovaný start AMD64 zachovává odmítnutí při selhání konfigurace;
úspěšný postup používá informační prefix rozpoznávaný BIOS testem i386.
Integrace zdrojů sama nedokazuje aktivaci úložiště ani start nainstalovaného
AMD64 ze SATA.
