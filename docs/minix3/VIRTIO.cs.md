# Ověření disku a sítě VirtIO

[English](VIRTIO.md) | **Čeština**

[Sestavení](BUILD.cs.md) · [Testování](TESTING.cs.md)

MINIX zachovává původní PCI transport a tato změna přidává nativní VirtIO 1.x
PCI MMIO pro netranzitivní disk (1af4:1042) a síť (1af4:1041). Tranzitivní
zařízení nadále používají legacy transport. Oba používají dělené fronty
a INTx. Implementace i386 vyžaduje MMIO pod 4 GiB. Packed fronty, MSI-X,
mapování přes IOMMU, více front a síťové offloady nejsou zde ověřeny.

## QEMU

Použijte raw obraz nainstalovaného systému ze stejného sestavení a
odpovídající dvojici OVMF CODE/VARS. Příklad používá názvy 4MiB firmware z Ubuntu 24.04; úplné i386 CI na Ubuntu 24.04 včetně obou větví VirtIO (legacy i modern) prošlo v [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606). Na starším hostiteli nahraď oba soubory odpovídající dvojicí, nekombinuj různé velikosti firmware. Test používá dočasný snapshot disku
a izolovanou virtuální síť. Ověřuje start, zápis do souborového systému,
POSIX testy a dostupnost brány virtuální sítě QEMU.

```sh
work=$(mktemp -d)
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/legacy-vars.fd"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/modern-vars.fd"
python3 releasetools/test_minix_uefi.py --virtio --virtio-net \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/legacy-vars.fd" "$work/legacy"
python3 releasetools/test_minix_uefi.py --virtio --virtio-net --virtio-modern \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/modern-vars.fd" "$work/modern"
```

Moderní test vypíná legacy transport a požaduje alokaci PCI MMIO pod 4 GiB.
Firmware musí tuto volbu podporovat. V `uefi-serial.log` musí být značky
inicializace obou moderních ovladačů a stavový JSON musí potvrdit úspěch.
V úplném CI běží oba testy paralelně z jediného sestavení. Přeskočení
vybraného testu znamená neúspěch akceptace.

## FreeBSD bhyve

Na FreeBSD musí být načten VMM a k dispozici odpovídající UEFI firmware.
Skript vytvoří kopii obrazu v dočasném adresáři, ukončí pouze vlastní VM
a dočasný disk po skončení odstraní.

```sh
sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
# Volitelně použijte již připravené izolované rozhraní TAP.
MINIX_BHYVE_TAP=tap0 sh releasetools/boot_minix_bhyve.sh \
  minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
```

Nastavte adresy izolovaného spoje na hostiteli i v hostovaném systému.
Ověřte `id -u`, `uname -a`, `mount`, `ifconfig` a ping na adresu hostitele.
Skript nevytváří TAP ani bridge a nemění síť hostitele.
Verze bhyve určuje nabízený transport; moderní režim v bhyve zatím nebyl
ověřen skutečným během.

## Služba VirtIO RNG (volitelná, guest test dosud neproveden)

Sestavení i386 instaluje samostatnou uživatelskou službu
`/service/virtio_rng`, využívající existující legacy/modern PCI transport
se split frontou a INTx (1af4:1005 a 1af4:1044). Ovladač zařazuje jeden
zarovnaný zapisovatelný DMA buffer 256 B, ověřuje vlastnictví dokončení a
počet skutečně předaných bajtů a předává je službě `random` grantem pouze
pro čtení. Příjemce kontroluje identitu odesílatele podle RS/DS, délku i
grant. Přimíchává bajty do SHA-256 poolu nula s **nulovým** přiznáním
entropie. Nemění se požadovaný práh seedování ani stávající zdroje
náhody jádra; samotné RNG tedy neodblokuje dosud neseedovaný systém.

Ovladač záložně kontroluje frontu jednou za sekundu a omezuje nové
požadavky na jeden za alarm. Prázdné dokončení nic nepřidává, krátké
přidá pouze vrácené bajty. Při timeoutu, chybném dokončení či ukončení
nejprve provede reset transportu a až poté uvolní DMA paměť. Nepotvrzený
reset není důkaz zastavení DMA. Nemění se rozložení IPC zprávy; služba se
při běžném bootu automaticky nespouští.

```sh
sh releasetools/test_virtio_rng_service.sh
VIRTIO_RNG_UBSAN=1 sh releasetools/test_virtio_rng_service.sh
sh releasetools/test_virtio_rng_core.sh
```

Hostitelský test používá skutečný ovladač, příjemce, SHA-256 pool a
staging s testovací frontou a granty. Produkční objekty se sestaví
pro i386 UP/SMP i AMD64 IPC 56/120. Není to link celé služby ani
důkaz provozu v hostovaném systému. Guest test se spustí s nově
sestaveným HDD obrazem a odpovídajícím OVMF podle [EN postupu](VIRTIO.md#virtio-rng-service-opt-in-guest-qualification-pending)
(profil `--virtio-rng`, resp. `--virtio-rng --virtio-modern`). Vyžaduje
dva starty a ukončení služby, skutečné doručení do random poolu a
čtení 32 B z `/dev/urandom` po každém startu. QEMU a bhyve zůstávají
neověřené.

## Staging část konzole VirtIO (historická příprava)

Druhá CPU pomocná část ukládá nezměněné bajty jednoportové konzole
ve dvou bufferech po 256 bajtech. Příjem rezervuje nejvýše volnou
kapacitu před převzetím nezávisle dokončené posloupnosti s odpovídajícím
číslem příjmu. Krátká či prázdná dokončení uvolňují nevyužitou rezervaci;
čtení vydává pouze přijaté bajty v pořadí bez konverze. Dříve uložená
data lze číst i při čekání na jednu rezervaci příjmu. Číselné řady
příjmu a vysílání jsou nezávislé.
Vysílání rezervuje jeden logický úsek bez odebrání dat a přidělí
rostoucí číslo v rámci instance; odebere jej pouze při odpovídajícím
dokončení až po nezávislém potvrzení transportu. Nesouvisející číslo
zastaví pomocnou část namísto odebrání nesprávného úseku.
Číslo není identifikátorem zařízení ani oprávněním transportu. Obě cesty hlásí nedostatek
kapacity namísto tichého zahazování dat. V této etapě není přístup k PCI,
aktivace front, DMA, služba, uzel zařízení, napojení na hostitelský
terminál ani systémovou konzoli. Zastavení pomocné části není důkaz
zastavení hardwaru.

```sh
sh releasetools/test_virtio_console_core.sh
```

Test ověřuje nezávislý příjem a vysílání, částečné čtení a zápis,
rezervaci a odebrání dat a zastavení, včetně produkčního objektu
ELF32. Skutečná služba zařízení a QEMU/bhyve testy zůstávají další etapou.

Samostatný dekodér konfigurace konzole zpracuje konzistentní snímek
modern/x86 v paměti procesoru: rozměry portu nula při příznaku SIZE a
ohlášený maximální počet portů při MULTIPORT. Bez příznaku není příslušný
údaj platný; nulové rozměry zůstávají nulové. Funkce nevyjednává příznaky,
nevytváří porty, neprovádí řídicí zprávy, nezapisuje nouzový výstup a
nepřipojuje terminál. Viz
[VirtIO 1.3, oddíl 5.3](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).
Test konzole ověřuje platnost polí podle příznaků a běžný rozměr 132×43.

Pomocná funkce společné konzole navíc popíše ohlášenou textovou
mřížku portu nula a odliší přítomný nulový rozměr od chybějícího
údaje. Nenulový počet řádků a sloupců určí nominální počet
znakových buněk, nikoli bajtovou velikost zásobníku, připravenost
zařízení, událost změny velikosti nebo alokaci. Výchozí rozměry
se nevymýšlejí. Běžné testy pokrývají 132×43, 80×25, dílčí
a chybějící rozměry.

## Příprava metadat VirtIO 9P pouze pro čtení (nezapnutá)

CPU pomocná část protokolu 9P2000.L připravuje vyjednání verze
(zprávy 4–64 KiB) a pevný dotaz na metadata pro fid předem oprávněný
budoucím volajícím. I na i386 zachovává 64bitové velikosti a
identifikátory souborů; nepodporovaná metadata neoznačuje jako platná.
Tato etapa neobsahuje session, attach, průchod cestou, otevření,
čtení či zápis souboru, aktivaci transportu, mount ani službu zařízení.
Budoucí služba musí samostatně vynutit export pouze pro čtení a
vlastnictví fid/tag. Vstup dekodéru tvoří dokončený CPU buffer, nikoli
živé zařízení.

Formát byl ověřen vůči definicím [QEMU v10.2.0 9P](https://github.com/qemu/qemu/blob/v10.2.0/hw/9pfs/9p.h),
[obsluze version a getattr](https://github.com/qemu/qemu/blob/v10.2.0/hw/9pfs/9p.c)
a [formátům Linux v6.12](https://github.com/torvalds/linux/blob/v6.12/net/9p/protocol.c).
Pomocná část představuje samostatnou implementaci těchto formátů.

```sh
sh releasetools/test_virtio_9p_core.sh
```

Test ověřuje běžné verze a metadata, soubor větší než 4 GiB a
produkční objekt ELF32. Běh v QEMU nebo bhyve a integrace souborového
systému zůstávají další etapou.

Společná pomocná funkce navíc shrnuje již dekódované atributy 9P2000.L
jako popis obyčejného souboru, adresáře, symbolického odkazu, jiného či
neznámého typu a volitelnou ohlášenou velikost v bajtech. Používá
typové bity přenosového formátu místo nativních konstant a rozlišuje
chybějící velikost od ohlášené nuly. Neinterpretuje oprávnění,
identitu objektu, cíl odkazu ani cestu a neprovádí operace se
serverem, souborem ani přenosem. Reference typových bitů:
[Linux v6.12 stat UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/stat.h).

Samostatný volitelný dekodér časových údajů zachová 64bitové sekundy
přenosového formátu a ověřený nanosekundový zlomek pro přítomné časy
přístupu, změny obsahu, změny atributů a vzniku v již dodané odpovědi.
Chybějící údaje zůstanou nepřítomné. Nemění pevnou masku požadavku,
nepřevádí čas na nativní typ, neposuzuje důvěryhodnost hodin a
nepřistupuje k souboru, serveru ani přenosu. Testy obsahují zlomkové
časy i ohlášené sekundy přesahující rok 2038. Reference rozložení:
[Linux v6.12 struktury 9P](https://github.com/torvalds/linux/blob/v6.12/include/net/9p/9p.h).

## Příprava metadat disku VirtIO-SCSI (nezapnutá)

CPU pomocná část dekóduje nezávisle zkopírovanou moderní konfiguraci
VirtIO-SCSI little-endian a standardní metadata disku s přímým
přístupem INQUIRY a READ CAPACITY(10)/(16) v pořadí bajtů SCSI
big-endian. Na i386 zachovává 64bitovou poslední LBA, počet bloků a
kapacitu v bajtech, rozpoznává sentinel capacity-10, odmítá kapacitu
mimo reprezentovatelný rozsah a zachovává surová pole výrobce,
produktu a revize. Nevytváří ani neposílá SCSI příkazy. Nevytváří
fronty, alokace, DMA, přerušení, úložnou službu, uzel zařízení ani mount.
Parametry fyzických sektorů, ochrana dat, podporované logické velikosti
bloků a vlastnictví skutečného transportu vyžadují zvláštní ověření.

Formáty byly porovnány s existujícím MINIX USB storage a AHCI
SCSI/ATAPI, s připnutým NetBSD 11
[definicemi scsipi disk](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_disk.h),
[definicemi INQUIRY](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_all.h)
a [konfigurací Linux v6.12 VirtIO-SCSI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_scsi.h).
Pomocná část představuje samostatnou implementaci pouze těchto formátů.

```sh
sh releasetools/test_virtio_scsi_core.sh
```

Test ověřuje běžná metadata, jednoblokové médium, disk větší než
4 GiB a 64bitovou LBA při 4096bajtových logických blocích, včetně
produkčního objektu ELF32. Nejde o běhovou zkoušku SCSI zařízení
v QEMU nebo bhyve.

Pomocná funkce společné SCSI identity navíc odvodí čitelné popisky
z již dekódovaných polí inquiry pevné šířky. Zachová vnitřní mezery,
odstraní koncové výplňové mezery, bajty mimo tisknutelné ASCII zobrazí
otazníkem a ukončí každý řetězec. Původní přenosová metadata nemění.
Popisky nejsou jedinečná identita, cesta k zařízení, rozhodnutí
o přístupu ani disková operace. Běžné testy pokrývají názvy s výplní
i plnou šířkou a neuvedenou revizi.

Volitelný dekodér geometrie READ CAPACITY(16) samostatně interpretuje
ohlášený exponent počtu logických bloků na fyzický blok a hodnotu
nejnižšího zarovnaného logického bloku, pokud tato pole verze odpovědi
definuje. Číselné bajtové hodnoty odvodí z již dekódované délky logického
bloku. Jde pouze o ohlášenou geometrii, nikoli důkaz skutečného fyzického
zarovnání či požadavek na I/O; ochranná a provisioning pole neinterpretuje.
Reference rozložení:
[hlavička SCSI z neměnného NetBSD 11](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_disk.h).
Samostatný test metadat pokrývá 4096bajtové logické/fyzické bloky
a 512bajtové logické bloky s ohlášenými 4096bajtovými fyzickými jednotkami.

Samostatná porovnávací funkce uvádí pořadí a přesný neznaménkový
rozdíl počtu bajtů dvou již dekódovaných kapacit, vedle shody
velikosti a počtu logických bloků. Stejná bajtová kapacita nemusí
znamenat shodnou logickou geometrii. Test porovnává nezávislé popisy
5 GiB při 512 a 4096 bajtech na blok, shodná metadata a větší nominální
kapacitu. Nedokládá identitu zařízení, operaci, výměnu, změnu velikosti
ani přípustnost I/O či pravidla zarovnání.

## Příprava schopností VirtIO input (nezapnutá)

CPU pomocná část dekóduje nezávisle získaný konzistentní snímek
moderní konfigurace VirtIO input: surový název zařízení, little-endian
identifikační pole, omezené bitmapy vlastností a schopností událostí
a rozsahy absolutních os se znaménkem. Prázdná bitmapa zastupuje
nedostupnou skupinu schopností. Neprovádí přístup k výběrovým
registrům; transport musí před dekódováním potvrdit konzistenci a
vlastnictví. Tato etapa negeneruje, nepřijímá ani nepublikuje události
klávesnice/myši, neprovádí jejich překlad, aktivaci front, DMA,
přerušení, službu zařízení ani napojení na HID. Sériový identifikátor
není součástí této etapy.

Formáty byly porovnány s
[konfigurací VirtIO input Linux v6.12](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_input.h)
a [jejím využitím v ovladači](https://github.com/torvalds/linux/blob/v6.12/drivers/virtio/virtio_input.c).
Pomocná část samostatně implementuje pouze dekódování metadat.

```sh
sh releasetools/test_virtio_input_core.sh
```

Hostitelský test ověřuje běžné bitmapy klávesnice a relativního
pohybu, prázdné skupiny a osy tabletu/joysticku včetně záporného
minima. Překládá také produkční objekt ELF32; nejde o běhové
ověření zařízení v QEMU nebo bhyve.

Společná funkce absolutních os navíc přepočítá hypotetické číselné
souřadnice na logický rozsah indexů zadaný volajícím. Krajní hodnoty
se zobrazí přesně a dílčí indexy se zaokrouhlují dolů; pro výpočet
se znaménkovou osou používáme široký mezivýsledek. Jde pouze o výpočet
souřadnic z metadat, nikoli kalibraci, předávání událostí, pohyb
ukazatele ani přiřazení k displeji. Testy používají běžné rozsahy
tabletu a znaménkového joysticku.

## Příprava metadat displeje VirtIO GPU (nezapnutá)

CPU pomocná část dekóduje moderní little-endian snímek konfigurace
a nezávisle dokončenou odpověď DISPLAY_INFO bez fence s nulovým
kontextem. Zaznamenává čekající příznaky displeje, počet podporovaných
výstupů (nejvýše 16), surový počet sad schopností a obdélníky aktivních
displejů. Vypnuté výstupy nejsou režimy displeje. Logické rozměry
kontroluje bez alokace prostředků. Nepotvrzuje události, nevytváří
ani neposílá příkazy, nevykresluje, nealokuje zdroje, nemapuje
framebuffer, neaktivuje fronty, DMA, přerušení ani službu ovladače;
není napojena na současný MINIX framebuffer. Budoucí transport musí
samostatně doložit vlastnictví a dokončení; ověření režimu,
formátu a stride je zvláštní etapa.

Formát byl porovnán s
[Linux v6.12 VirtIO GPU UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_gpu.h).
Jde o samostatnou implementaci pouhého dekódování metadat.

```sh
sh releasetools/test_virtio_gpu_core.sh
```

Test ověřuje běžnou geometrii dvou displejů, vypnutý výstup,
konfiguraci bez displeje a změnu na jeden displej. Zároveň překládá
produkční objekt ELF32; nejde o běhové ověření nebo vykreslování
v QEMU či bhyve.

Společné jádro displeje navíc vypočítá ohraničující obdélník zapnutých
výstupů. Jde pouze o popis ohlášené topologie, včetně nenulového počátku
a překrývajících se výstupů. Host bez displeje nemá žádný obdélník.
Nejde o alokaci ani parametry framebufferu. Test ověřuje sousedící,
překrývající se výstupy a stav bez displeje.

Pomocná geometrická funkce umí přiřadit místní souřadnici pracovní plochy
k zapnutému výstupu a jeho lokální souřadnici. Při překryvu se použije
nejnižší index výstupu. Bod mimo výstupy, včetně mezer v ohraničujícím
obdélníku a stavu bez displeje, nemá přiřazení. Jde pouze o výpočet
souřadnic; nemění zvolený výstup a nevytváří vstupní ani vykreslovací události.

Zapnutý výstup lze také popsat přesným zkráceným poměrem logické
šířky a výšky, například 16:9 nebo 9:16. Vypnutý výstup nemá poměr.
Jde pouze o geometrický údaj, nikoliv tvar fyzického pixelu, velikost
framebufferu, výběr režimu ani vykreslování. Testy pokrývají širokoúhlé,
portrétní, čtvercové a kompaktní rozměry.

## Příprava stavových metadat VirtIO balloon (nezapnutá)

CPU pomocná část dekóduje základní moderní little-endian konfiguraci
(požadovaný a hlášený počet stránek) a již dostupnou posloupnost
základních statistických záznamů v CPU paměti. Používá pevnou 4KiB
jednotku protokolu, včetně hodnot nad 4 GiB na i386, a rozdíl v
bajtech se znaménkem uvádí pouze jako stavovou informaci. Zpětný
převod vyžaduje přesný reprezentovatelný počet. Statistiky zachovávají
původní jednotky a bitmapu přítomnosti; chybějící či nepodporované
hodnoty nejsou označeny jako platné. Neprovádí alokaci ani uvolnění
paměti, změnu vlastnictví, zkoumání paměti hosta, práci s volitelnými
poli konfigurace, publikaci statistik, zápis do zařízení, aktivaci
front, DMA, přerušení ani integraci VM/RS. Rozdíl není pokynem
k uvolnění paměti.

Formát byl porovnán s
[Linux v6.12 VirtIO balloon UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_balloon.h).
Jde o samostatnou implementaci pouhého dekódování metadat.

```sh
sh releasetools/test_virtio_balloon_core.sh
```

Test ověřuje běžné stavové hodnoty a statistiky, 4KiB jednotky v
reprezentovatelném rozsahu a produkční objekt ELF32. Nejde o běhové
ověření balloon zařízení v QEMU nebo bhyve.

Pomocná funkce společných statistik porovná dva dodané snímky čítačů,
pokud je nezávisle doložen stejný zdroj a životní cyklus čítačů.
Vrací numerické rozdíly bajtů swapu a počtu výpadků stránek pouze
pro přítomné neklesající čítače. Nedostupný nebo klesající čítač
nemá rozdíl; aktuální velikosti paměti se za čítače nepovažují.
Nejde o výpočet rychlosti, posouzení tlaku na paměť ani alokaci či
uvolňování paměti. Viz
[VirtIO 1.3, oddíl 5.5.6.4](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

Diagnostický souhrn paměti odděluje čtyři ohlášené bajtové hodnoty
(celkem, volná, dostupná a cache) od čítačů událostí. Zachovává
příznaky přítomnosti a uvádí numerický rozdíl celkem minus volná
jen při dodání obou porovnatelných hodnot. Záměrně nedopočítává
chybějící údaj dostupné paměti ani nepovažuje rozdíl za rozhodnutí
o využití, tlaku či uvolnění paměti. Běžné testy pokrývají velkou
dvojici hodnot a dílčí report dostupné paměti/cache.

## Příprava inicializačních metadat VirtIO-fs (nezapnutá)

CPU pomocná část dekóduje moderní little-endian konfiguraci
(bajty tagu a surový počet front požadavků) a dokončenou plnou
odpověď FUSE 7.23–7.41 INIT na x86. Zachovává 64bitový identifikátor
požadavku a surové limity a příznaky včetně rozšířených příznaků,
pokud jsou přítomny. Tag zůstává omezeným bajtovým polem, není cestou.
Metadata sama nevybírají schopnosti, neopravňují přístup ani
nedokládají limity alokace. Tato etapa nevytváří požadavky, session,
průchod cestami, přístup k souborům, mount, službu, aktivaci front,
DMA, přerušení, DAX ani mapování. Budoucí transport musí samostatně
prokázat vlastnictví a identitu odpovědi a služba souborového systému
musí vynutit přístupovou politiku. Starší varianty INIT nebyly
kvalifikovány.

Formáty byly porovnány s Linux v6.12
[konfigurací VirtIO-fs](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_fs.h)
a [FUSE UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/fuse.h).
Jde o samostatnou implementaci pouhého dekódování metadat.

```sh
sh releasetools/test_virtio_fs_core.sh
```

Test ověřuje běžný krátký a plnošířkový tag, základní a rozšířená
metadata INIT, identifikátor požadavku nad 32 bitů a produkční
objekt ELF32. Nejde o běhové ověření zařízení v QEMU nebo bhyve.

## Příprava schopností VirtIO sound (nezapnutá)

CPU pomocná část dekóduje základní moderní little-endian počty
konfigurace a jeden nezávisle dokončený informační záznam PCM,
konektoru nebo mapy kanálů. Zachovává 64bitové bitmapy formátů a
vzorkovacích frekvencí, směr, rozsah počtu kanálů, surová metadata HDA,
stav připojení a nejvýše 18 pozic kanálů. Tyto záznamy popisují pouze
inzerované schopnosti: nevybírají zvukový formát, nekvalifikují
buffer vzorků ani nepovolují záznam či přehrávání. Tato etapa
nevytváří řídicí požadavky, nezpracovává vzorky ani události,
neaktivuje fronty, DMA, přerušení, službu, mixer ani nenapojuje
existující MINIX zvukový ovladač. Volitelné ovládací prvky a
vlastnictví/dokončení transportu vyžadují zvláštní ověření.

Formát byl porovnán s
[Linux v6.12 VirtIO sound UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_snd.h).
Jde o samostatnou implementaci pouhého dekódování metadat.

```sh
sh releasetools/test_virtio_snd_core.sh
```

Test ověřuje běžné bitmapy schopností PCM, popisy směru, metadata
připojení konektoru a stereo mapu, včetně produkčního objektu ELF32.
Nejde o přehrávání, záznam ani běhové ověření v QEMU nebo bhyve.

Společné zvukové jádro navíc vypočítá aritmetické údaje pro ohlášené
kombinace lineárního celočíselného PCM: počet kanálů, platné bity vzorku,
fyzickou velikost vzorku, velikost rámce, vzorkovací frekvenci a číselný
datový tok. Rozlišuje zabalený 24bitový vzorek od 24 platných bitů uložených
v 32bitovém kontejneru. Nevybírá parametry zařízení, neurčuje limity
zásobníku, nezpracovává vzorky a nezahajuje přehrávání ani záznam.
Běžné testy pro stereo a mono používají frekvence CD a 48 kHz. Viz
[VirtIO 1.3, oddíl 5.14.6.6.2](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

Výpočet délky rámců převádí číselný počet rámců a nenulovou frekvenci
na samostatné celé sekundy a zlomek v nanosekundách (zaokrouhlený dolů).
Délka tedy nemusí být vyjádřena jediným nanosekundovým čítačem. Funkce
neměří hodiny zařízení, neurčuje termín plánovače a neovládá zvukový proud.
Test ověřuje běžné délky při 44,1/48 kHz, zlomek sekundy, nulový počet
a dlouhý čítač nad 32 bity.

Další pomocná funkce společného jádra vypočítá průnik ohlášených formátů,
frekvencí lineárního celočíselného PCM a rozsahů počtu kanálů dvou záznamů.
Vrací pouze identifikátory s podporovanou číselnou geometrií. Jde o popis
společné reprezentace dat, nikoli výběr formátu, směrování signálu,
oprávnění, vyjednávání ani zvukovou operaci. Běžné testy porovnávají
překrývající se schopnosti stereo a různé rozsahy mono/stereo.

Pomocná funkce společného PCM jádra navíc rozloží číselný počet bajtů
na celé rámce a zbývající bajty při nenulové ohlášené velikosti rámce.
Zachová přesný zbytek bez zaokrouhlení nahoru, přístupu k zásobníku,
volby délky přenosu či ovládání proudu. Běžné testy pokrývají stereo
16bitové a zabalené 24bitové, prázdnou hodnotu a počet nad 32 bity.

## Příprava konfiguračních metadat VirtIO memory (nezapnutá)

CPU pomocná část dekóduje moderní little-endian snímek konfigurace:
64bitovou velikost bloku, adresu a velikost oblasti, využitelnou,
připojenou a požadovanou velikost a jejich přesné počty bloků.
Identifikátor uzlu NUMA je zveřejněn pouze tehdy, když volající
nezávisle zná přítomnost schopnosti ACPI PXM. Kontroluje
reprezentovatelnou aritmetiku oblasti a zarovnání na bloky. Metadata
nad 4 GiB zůstávají i na i386 64bitová; adresa je číslem, nikoli
ukazatelem pro dereferenci. Rozdíl požadované a připojené velikosti
není operací připojení/odpojení paměti. Tato etapa nevytváří
požadavky, neprovádí akce zařízení, integraci VM/RS, mapování,
alokaci, uvolnění, změnu vlastnictví, zkoumání paměti, aktivaci
front, DMA ani přerušení.

Formát byl porovnán s
[Linux v6.12 VirtIO memory UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_mem.h).
Jde o samostatnou implementaci pouhého dekódování metadat.

```sh
sh releasetools/test_virtio_mem_core.sh
```

Test ověřuje běžné snímky velké oblasti, změnu požadované velikosti,
volitelný identifikátor uzlu a prázdnou využitelnou oblast, včetně
produkčního objektu ELF32. Nejde o běhové ověření ani hotplug
paměti v QEMU nebo bhyve.

## Příprava metadat VirtIO persistent memory (nezapnutá)

Dekodér PMEM pracuje s konzistentním konfiguračním snímkem moderního
VirtIO v paměti procesoru. Z číselných hodnot začátku a velikosti odvodí
konec oblasti bez zúžení na 32bitový ukazatel. Prázdné oblasti ani rozsahy,
jejichž výlučný konec nelze vyjádřit, nezveřejní. Samostatný režim sdílené
paměti zatím nepodporuje. Neprovádí mapování, pokyny zařízení, alokaci,
flush ani ukládání dat a nepotvrzuje jejich trvalost. Viz
[VirtIO 1.3, oddíl 5.19](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

```sh
sh releasetools/test_virtio_pmem_core.sh
```

Test ověřuje běžné údaje oblasti nad 4 GiB, nepodporovaný režim sdílené
oblasti a překlad skutečného objektu MINIX i386 ELF32.

### Stav lokálních zásobníků

Pomocné funkce RNG a konzole poskytují snímek stavu jen pro čtení pro
budoucí plánování jednovláknové služby. RNG uvádí fázi, počet vyžádaných
a dostupných bajtů; konzole uvádí čitelné a rezervované bajty, volnou
nerezervovanou kapacitu a čekající TX včetně rezervovaného začátku.
Zastavené instance nemají čekající data ani kapacitu. Interní struktury C
neobsahují data ani čísla rezervací, nejde o formát IPC ani o potvrzení
připravenosti nebo dokončení zařízení. Běžný životní cyklus ověřují
existující testy RNG a konzole.

## Kontrola společného jádra v obou datových modelech

```sh
sh releasetools/test_virtio_core_models.sh
```

Stejné zdrojové soubory C jednotlivých rodin se sestaví jako skutečné
objekty MINIX i386 ELF32 a hostitelské objekty x86-64 ELF64. Ověřujeme
tedy přenositelnost společného kódu v paměti procesoru bez zdvojování
implementace. Kontrola ELF64 používá standardní hostitelské hlavičky,
nikoli nativní hlavičky MINIX amd64, které jsou v samostatném portu.
Linkování pro nativní amd64, obnova služby a provoz v hostovaném systému
zůstávají samostatnými kvalifikačními etapami. Testy jednotlivých rodin
s UBSan jsou nadále povinné. Všech jedenáct samostatných kontrol i společná
kontrola datových modelů používají stejný ověřovač ELF: inspektor musí
skončit úspěšně a potvrdit očekávanou třídu, architekturu a typ
relokovatelného objektu. Přenos chyb ověříme skutečnými samostatnými testy
(bez přístupu k zařízení):

```sh
sh releasetools/test_virtio_core_elf_status.sh
```

Pro doplňující překlad objektů se skutečnými cílovými hlavičkami MINIX
amd64 použijeme místně staženou neměnnou revizi portu, například:

```sh
git fetch --depth=1 origin 1c4deea5ddf71207c9ae8224b2c928bc2f810e3b
MINIX_AMD64_HEADER_REF=1c4deea5ddf71207c9ae8224b2c928bc2f810e3b \
  sh releasetools/test_virtio_core_models.sh
```

Volitelný režim vyjme pouze hlavičky z této přesné místní revize a
přeloží stejné společné zdroje bez náhradních hostitelských hlaviček libc.
Nepřepíná větve, nemění port ani nelinkuje službu MINIX amd64. Bez volby
zůstává samostatná kontrola hostitelského LP64 beze změny.

## Výkon a omezení

Porovnávejte shodné obrazy, počet CPU, RAM a úložiště hostitele pomocí
čtení a zápisu do dočasného souboru a přenosu proti řízenému síťovému
protějšku. Neprovádějte zápisový benchmark na fyzickém disku.
Zaznamenejte propustnost, latenci, zatížení CPU a správnost výsledků.
Hostitelské testy registrů a front samy o sobě výkon nedokládají; je nutné
měření v QEMU a bhyve.

Volitelná inventura dvojic obrazových výstupů rozlišuje přesně shodné
obdélníky, překryv s nenulovou plochou a oddělené obdélníky (i dotyk
hran). Shodná geometrie není důkazem skutečného zrcadlení. Vypnuté
výstupy se nepočítají. Jde pouze o popisná metadata, nikoli pravidlo
vykreslování nebo příkaz hardwaru.

Inverzní diagnostická funkce absolutní osy vrací uzavřený interval
celočíselných souřadnic odpovídajících zadanému logickému indexu.
Některé indexy nemusí mít žádnou odpovídající souřadnici. Jde pouze
o aritmetiku, nikoli kalibraci, pohyb ukazatele nebo vstupní událost.

### Ověření otevření zařízení VirtIO Block na i386

Otevření neexistujícího či prázdného oddílu po běžném načtení tabulky oddílů
nově vrátí `ENXIO`, aniž zvýší počet otevření nebo rozšíří fond vláken.
Platná otevření celého disku, primárního oddílu a pododdílu zůstávají
zachována, stejně jako odmítnutí zápisu na zařízení pouze pro čtení.
Test skutečných funkcí s inertní geometrií ověřuje první i opakované otevření,
změnu tabulky oddílů, neplatná čísla zařízení a evidenci vláken a otevření.
Samostatně se sestavují skutečné objekty ELF32 a testuje přenos do paměti;
nejde o ověření fyzického hardwaru ani trvalého zápisu na disk.

### Stav zápisu při posledním zavření

Pokud zařízení vyjednalo podporu FLUSH, VirtIO Block nyní předá chybu
vyprázdnění vyrovnávací paměti při posledním zavření v odpovědi ovladače.
Selhání neudržuje otevřenou referenci, nebrání zmenšení počtu workerů
ani požadovanému ukončení ovladače. Zařízení bez FLUSH se zavírají jako
dříve; výslovný požadavek FLUSH stále vrací `EOPNOTSUPP`.
Regrese skutečného ovladače nad paměťovým diskem pokrývá ne-poslední
a poslední zavření, úspěšný FLUSH, chybu I/O, chybu zařazení do fronty,
nepodporovaný FLUSH, opakované zavření a čekající ukončení. Samostatně
se ověřují skutečné objekty a linkování ELF32 UP/SMP. Nejde o ověření
trvalého zápisu na fyzickém disku ani o živý test zařízení v QEMU.

### Evidence fyzických úseků při čtení a zápisu

Existující rozhraní `sys_vumap` může jeden virtuální vektor rozdělit na
více fyzických úseků a při naplnění pole deskriptorů vrátit jen počáteční
část. VirtIO Block nyní před zařazením ověřuje přesný požadovaný počet
bajtů přes všechny vrácené úseky a zachovává zarovnání, kapacitu
deskriptorů a původní oprávnění mapování podle směru čtení/zápisu.
Neúplné mapování vrátí chybu bez zařazení přenosu a bez hlášení
nepřenesených bajtů jako dokončených. Test paměťového disku ověřuje
rozdělené čtení/zápis, data i směr deskriptorů a omezenou počáteční část,
vedle souvislého přenosu, EOF a FLUSH. Skutečné objekty a linkování
ELF32 UP/SMP se ověřují samostatně od běhu hostovaného systému;
nejde o důkaz trvalého zápisu ani funkčnosti fyzického SSD.

### Volitelná jednoportová konzole a PTY adaptér

Experimentální služba i386 `virtio_console` (1af4:1003/1043) využívá
samostatné RX/TX fronty, zarovnané DMA buffery a grantové znakové
rozhraní (major 135, minor 0). Podporuje blokující i neblokující I/O,
zrušení požadavků a oznámení select. Při chybě dokončení či timeoutu TX
nejprve resetuje zařízení, až poté uvolňuje DMA. Nečinná RX fronta
není timeout. Prázdné RX dokončení při přerušení odloží další RX až
do periodické kontroly, i při mezilehlém čtení či dokončení TX.
Při zastavení a restartu se odklad zruší. Nenahrazuje bootovací konzoli.

Volitelný program `vconsole-tty` zpřístupní existující MINIX PTY
line discipline (kanonický vstup, echo, termios) přes obousměrný
přenos raw konzole. Vypíše cestu ke slave PTY; nespouští přihlášení
ani shell. Zařízení a služba nejsou automaticky aktivovány.
Testy a manuální postup pro legacy/modern QEMU jsou v
[EN dokumentaci](VIRTIO.md#optional-single-port-console-service-and-pty-adapter).
Hostitelský test skutečného ovladače s testovacími frontami a granty,
skutečný host PTY test a objekty ELF32 UP/SMP a ELF64 56/120 jsou
ověření odlišná od dosud neprovedeného nativního linku a MINIX guest
testu (QEMU/bhyve).

### Volitelná služba VirtIO-SCSI

Experimentální `virtio_scsi` (1af4:1004/1048) obsluhuje jeden vybraný
target, LUN 0, na jedné instanci řadiče. Příkazy INQUIRY, TEST UNIT
READY a READ CAPACITY(10/16) ověřují skutečný disk. Čtení a zápis
používají READ/WRITE(16), omezenou DMA bounce oblast 32 KiB,
kontrolu grantů, délky, rezidua a SCSI stavu. Vynucený zápis
nastavuje FUA; DIOCFLUSH i poslední uzavření po zápisu používají
SYNCHRONIZE CACHE(10). Chyba se neinterpretuje jako úspěch a zápisy
se automaticky neopakují. Timeout či neplatné dokončení znamená reset
před uvolněním DMA paměti. Při čekání se fronta kontroluje pollingem
s omezeným počtem iterací; INTx zůstává obslouženo.

Volitelný disk má major 136, minor 0. Existující parser oddílů je
použit pro 512B logické bloky; 4Kn je zpřístupněn jen jako celý disk.
Podpora hotplug, multiqueue, více současných LUN/targetů a boot z tohoto
disku není součástí tohoto profilu. Hostitelské testy, UBSan a objekty
ELF32/64 nejsou důkazem skutečné perzistence ani nativního linku.
Postup dosud neprovedeného QEMU testu je v
[EN dokumentaci](VIRTIO.md#optional-virtio-scsi-direct-access-disk-service).

### VirtIO 9P – souborová služba pouze pro čtení (guest kvalifikace čeká)

Volitelná uživatelská služba `virtio_9p` využívá stávající PCI transport
se split frontou. Vyjednává 9P2000.L a skutečné DMA požadavky attach,
walk, getattr, lopen, read, readdir a clunk. Rozhraní fsdriver poskytuje
připojení pouze pro čtení, vyhledávání, metadata, obsah souborů a
výpis adresářů s pozicemi. Povolený je pouze pevný tag `minix-ro`;
zápisové nebo kořenové připojení je odmítnuto, žádné měnící RPC není
implementováno. Adresáře vlastní root s právy 0500, soubory 0400;
symlinky a speciální soubory nelze otevřít. Dot-dot se řeší lokálně
uvnitř exportu. Podporováno je nejvýše 256 evidovaných uzlů; oddělené
fidy pro walk/open; vadná odpověď nebo timeout vede k resetu před
uvolněním DMA. Časová metadata, xattr a vnořené mountpointy chybí.

Hostitel musí nezávisle exportovat **izolovaný testovací adresář
pouze pro čtení**, bez citlivých dat a odkazů. Postup QEMU
(legacy/modern), `mount -r -t virtio_9p none /mnt/p9`,
`ls`, `cat`, odmítnutí zápisu a `umount` je v anglickém
[VIRTIO.md](VIRTIO.md#virtio-9p-read-only-filesystem-service-guest-qualification-pending).
Skutečný guest ani nativní link zatím ověřeny nebyly.

```sh
sh releasetools/test_virtio_9p_core.sh
sh releasetools/test_virtio_9p_service.sh
VIRTIO_9P_UBSAN=1 sh releasetools/test_virtio_9p_service.sh
```

Hostitelský test skutečného zdroje ověřuje protokol, životní cyklus
fidů, 64bitové QID, pozice v adresáři, čtení od offsetu, odmítnutí
zápisu, vadné odpovědi a timeout/reset. Kompilace s hlavičkami MINIXu
pro i386 UP/SMP a AMD64 56/120 prošla; nejde o test skutečného DMA,
grantů nebo VFS v guestu.

### VirtIO-FS – souborová služba pouze pro čtení (guest kvalifikace čeká)

Volitelná služba `virtio_fs` implementuje nativní FUSE nad moderním
VirtIO PCI transportem (typ 26). Používá jednu požadavkovou a jednu
prioritní frontu. Vyžaduje tag `minix-ro` a jednu požadavkovou
frontu. Vyjednává FUSE 7.23–7.31 a provádí skutečné protokolové
operace INIT, GETATTR, LOOKUP, OPEN/OPENDIR, READ/READDIR,
RELEASE/RELEASEDIR, FORGET a DESTROY. Prioritní FORGET bez odpovědi
čeká na dokončení. Kontrolují se identifikátory, generace, počty
lookup, pozice adresářů a identita dokončení. Evidence nejvýše
256 uzlů spojuje reference VFS a serveru, release předchází forget.
Dot-dot je vyřešen lokálně. Root vlastní adresáře 0500 a soubory 0400.
Zápis, symlinky, speciální soubory, kořenové či vnořené připojení,
DAX, xattr, časová metadata a writeback nejsou podporovány.
Při vadném dokončení či timeoutu reset předchází uvolnění DMA.

Hostitelský daemon musí nezávisle vystavit izolovaný export pouze
pro čtení. QEMU/virtiofsd potřebují sdílenou paměť guestu.
[VIRTIO.md](VIRTIO.md#virtio-fs-read-only-filesystem-service-guest-qualification-pending)
obsahuje konfiguraci, `mount -r -t virtio_fs none /mnt/vfs`,
výpis, čtení a unmount. Skutečný guest ani nativní link zatím ověřeny nebyly.

```sh
sh releasetools/test_virtio_fs_core.sh
sh releasetools/test_virtio_fs_service.sh
VIRTIO_FS_UBSAN=1 sh releasetools/test_virtio_fs_service.sh
```

Hostitelský test skutečného kódu ověřuje protokol FUSE, lookup
a forget, otevření a ukončení, čtení, adresáře, chyby a reset.
Kompilace i386 UP/SMP i AMD64 56/120 prošla; nejde o důkaz
skutečného provozu VFS, virtiofsd nebo DMA v guestu.

Samostatné opt-in CI `minix-i386-virtio-fs-qualification.yml` používá
přesný obraz z CI 149 (commit `91c434bb`) se SHA před i po běhu.
Hostitelský démon virtiofsd zachovává namespace sandbox a exportuje
pouze nově vytvořený syntetický adresář přes ověřené read-only bind
připojení. Dva cykly v moderním VirtIO-FS ověřují adresář a vnořený
soubor, porovnání celého vícestránkového souboru, odmítnutí zápisu
a vytvoření adresáře, odpojení, dvě potvrzení ze skutečného ovladače
a nezměněný hostitelský export i diskový obraz. První skutečný test
CI 1 navázal moderní PCI spojení, ale připojení skončilo EPROTO.
Démon virtiofsd 1.10.0 nabízí FUSE 7.38; původní klient místo sjednání
nižší podporované verze odmítal odpověď nad 7.31. Oprava vyjedná
nižší verzi; stále nevyžaduje žádné volitelné příznaky a odmítá
nevyžádaný příznak, neplatnou verzi, identitu nebo délku odpovědi.
Regrese prokáže chybu původního kódu pro partnera 7.38 a funkční
sjednání 7.31 i 7.27. Přístupová pravidla zůstávají stejná.

Značka `[minix-virtio-fs-fresh]` na develop spustí nový i386 build
a skutečný test nového ovladače. Historický test se značkou
`[minix-virtio-fs]` používá starší obraz a novou opravu nekvalifikuje.
Výsledek opraveného guest testu zatím čeká.

### VirtIO Input (guest kvalifikace čeká)

Volitelná uživatelská služba `virtio_input` používá moderní VirtIO PCI
(typ 18), frontu skutečných přijímaných událostí a stavovou frontu.
`instance=N` vybírá PCI instanci; každé zařízení má vlastní službu.
Z bitmap schopností a rozsahů os vznikají skutečné HID události pro
existující MINIX input server: klávesy, modifikátory a opakování,
tlačítka myši, relativní X/Y a kolečko, absolutní X/Y v rozsahu
0..65535. Podporované LED používají stavovou frontu. Vadné dokončení
nebo timeout vede k resetu před uvolněním DMA. Při SYN_DROPPED či
ukončení se uvolní evidované stisknuté klávesy a tlačítka. Neznámé
události, neplatné rozsahy, multitouch a nepodporované typy se
nepředávají; IRQ doplňuje omezené periodické čtení fronty.

Konfigurace QEMU (`virtio-keyboard-pci`, `virtio-mouse-pci`,
`virtio-tablet-pci`) a spuštění jednotlivých instancí jsou v
[VIRTIO.md](VIRTIO.md#virtio-input-service-guest-qualification-pending).
PS/2 driver zůstává zachován. Guest, nativní link i skutečná
komunikace s input serverem zatím neověřeny.

```sh
sh releasetools/test_virtio_input_core.sh
sh releasetools/test_virtio_input_service.sh
VIRTIO_INPUT_UBSAN=1 sh releasetools/test_virtio_input_service.sh
```
Hostitelský test skutečného kódu pokrývá klávesnici, myš, tablet,
opakování, ztracené události, LED, chyby a reset; kompilace
i386 UP/SMP a AMD64 56/120 prošla.

### VirtIO GPU 2D framebuffer (guest kvalifikace čeká)

Volitelná znaková služba `virtio_gpu` využívá moderní VirtIO PCI (typ
16) a společné split fronty. Zjišťuje aktivní scanout, vytváří 32bitový
B8G8R8X8 zdroj, připojuje vlastní fyzickou paměť, přenáší dotčené
řádky obrazu a provádí flush. Existující framebufferové čtení,
zápis a ioctl FBIOGET/PUT_VSCREENINFO, FBIOGET_FSCREENINFO a nulový
FBIOPAN_DISPLAY pracují s granty. Změna módu nejprve alokuje nový
zdroj; neúspěšná alokace zachová původní mód. Fence potvrzuje
dokončení před detach/unref a uvolněním backing paměti; chyba nebo
timeout vede k resetu před uvolněním obou zdrojů. Jeden scanout,
nejvýše 2048 pixelů na rozměr a 8 MiB; bez mmap DMA, 3D,
hardwarového kurzoru, panningu a automatické změny módu při hotplug.

Na i386 lze volitelně použít původní framebuffer major 19 a
`/dev/fb0`. Konfigurace QEMU a spuštění služby jsou v
[VIRTIO.md](VIRTIO.md#virtio-gpu-2d-framebuffer-guest-qualification-pending).
`releasetools/virtio_gpu_guest_probe.c` nastaví rozlišení 800x600,
zapíše barevné pruhy, ověří zpětné čtení a provede flush. Obraz je
nutné ověřit ve skutečném QEMU okně. Guest test a nativní link
dosud neproběhly.

```sh
sh releasetools/test_virtio_gpu_core.sh
sh releasetools/test_virtio_gpu_service.sh
VIRTIO_GPU_UBSAN=1 sh releasetools/test_virtio_gpu_service.sh
```
Hostitelský test skutečného kódu kontroluje obsah přenesených pixelů,
flush a fence, změnu módu, odmítnutí grantu a alokace, potvrzené
detach/unref a reset. Zdroj služby i guest probe se kompilují
pro i386 UP/SMP a AMD64 56/120.

### VirtIO Sound PCM (guest kvalifikace čeká)

Volitelná znaková služba `virtio_snd` používá moderní VirtIO PCI
(typ 25) a čtyři split fronty: control, event, TX a RX. Zjišťuje
schopnosti streamů, vybírá jednu vstupní a výstupní linku a provádí
PCM_SET_PARAMS, PREPARE, START, STOP, RELEASE a přenos skutečných
PCM dat. Základní profil je signed 16 bit LE, 48 kHz, mono/stereo
dle schopností, jedna blokující aplikace na `/dev/audio` minor 0.
Perioda 3840 B, kratší zarovnaný výstup se doplní tichem,
nezpracovaný zbytek vstupní periody zůstává pro další read.
Záznam se při otevření pouze pro zápis nespouští. Podporovány jsou
základní DSP ioctl; nepodporované formáty, mixer, komprimovaný zvuk,
nízkolatenční a bezvýpadkový provoz nejsou součástí tohoto profilu.
STOP předchází RELEASE, chyby a timeout vedou k bezpečnému resetu
před uvolněním DMA; XRUN se zpracuje před další periodou.

Konfigurace QEMU a postup testu uživatelem dodaných raw PCM dat
a autorizovaného vstupního zdroje jsou v
[VIRTIO.md](VIRTIO.md#virtio-sound-pcm-service-guest-qualification-pending).
Skutečný guest, hostitelský audio backend a nativní link dosud
nebyly ověřeny.

```sh
sh releasetools/test_virtio_snd_core.sh
sh releasetools/test_virtio_snd_service.sh
VIRTIO_SND_UBSAN=1 sh releasetools/test_virtio_snd_service.sh
```
Hostitelský test skutečného kódu kontroluje PCM bajty, směr TX/RX,
stav streamů, cache záznamu, XRUN, granty, vady a timeout/reset.
Kompilace i386 UP/SMP a AMD64 56/120 prošla.

## Společná kvalifikace a zbývající blokéry

Osm služeb RNG, Console, SCSI, 9P, FS, Input, GPU a Sound prošlo
hostitelskými testy skutečného zdroje, UBSan a kompilací i386
UP/SMP a AMD64 IPC 56/120. GCC `-fanalyzer` s i386 hlavičkami MINIXu
a chybami při varování nezjistil diagnostiku (bez too-complex
hlášení). Běžely také hostitelské regrese Block/Network, testy PCI,
moderního transportu, životního cyklu, všech jedenácti kódovacích
jader a VM DMA lease registru. Po opravě výběru IPC hlaviček se
skutečný i386 VM lease wrapper kompiluje a linkuje; jeho spuštění
na tomto hostu není dostupné. Ani jeden z těchto výsledků není
kvalifikací skutečného guestu.

Volba CI `virtio_devices` přidává do stávajících legacy/modern
běhů skutečné guest testy RNG, SCSI a 9P. Při nativním release
buildu kontroluje spustitelné ELF32 služby. SCSI používá izolovaný
testovací disk, jehož bajty se kontrolují na hostiteli po ukončení
QEMU; 9P dočasný read-only export a dva cykly mount/read/unmount.
Větev `draft/i386-virtio-devices-20261230` spouští tuto cílenou CI
pouze s označením commitu `[minix-virtio-devices]`; běžné commity
nespouštějí build. Dokud CI nedoloží výsledek, jde o neověřené
guest testy. Console, FS, Input, GPU a Sound potřebují samostatné
testy reálných backendů.

### Společná správa vlastnictví fyzických stránek ve VM (zatím nezapnutá)

Ve VM nyní existuje společná implementace přímo nad skutečnou
bitmapou alokátoru. Popis rozhraní a bezpečnostních invariantů je v
[`PHYS-OWNERSHIP.md`](../../minix/servers/vm/PHYS-OWNERSHIP.md).
Identita obsahuje úplný endpoint včetně generace, systémové ACL,
PCI BDF, typ zařízení a generaci rezervace. Oddělená důvěryhodná
registrace vyhrazuje celý externí rozsah. Konfliktní přímá fyzická
mapování a běžné uvolnění držených stránek se odmítají.

* **Balloon:** rezervace mimo adresní prostor procesu, nezávislé
  ověření ukončení DMA a vynulování před odesláním PFN; recyklace
  až po potvrzené deflaci a novém vynulování.
* **Memory:** přidání do alokátoru až po potvrzení PLUG a vynulování.
  Před UNPLUG musí být celý blok volný a nezávisle odpojený od
  předchozích DMA přístupů. Při prokazatelném NACK se stále
  připojená RAM vrátí do alokátoru. Ztráta vlastníka zmrazí
  všechny jeho online bloky včetně později uvolněných stránek.
* **Persistent Memory:** oddělená trvalá rezervace, omezený interní
  fyzický přenos dat, evidence změn a FLUSH. Potvrzení zařízení
  nestačí bez nezávislého potvrzení zápisu CPU cache a pořadí
  operací. PMEM se nikdy nepřidává do běžné RAM ani se nenuluje.

Každá operace má unikátní ID a jednorázové povolení k odeslání.
Při nejistém výsledku není vlastnictví automaticky obnoveno.
Nezavádí se veřejné VM IPC, žádný grant ani plošné oprávnění.
Hostitelský test linkuje skutečný alokátor, registr, kontrolu
mapování, AVL a ACL; kompiluje i386 UP/SMP a AMD64 IPC 56/120:

```sh
sh releasetools/test_vm_phys_owner.sh
```

Stále chybí důvěryhodný PCI/RS broker, zdroj pozitivně autorizovaných
platformních rozsahů, skutečná DMA/CPU fence a kvalifikace obnovy
po pádu. Bez nich se ovladače nezapínají. Současný fyzický alokátor
je na obou architekturách omezen hranicí 4 GiB; odebrání bloků
s živými stránkami zatím odmítá, nemigruje je. Hostitelské testy
nejsou důkazem funkčního zařízení v guestu ani perzistence PMEM.

### Integrovaná kvalifikace i386 (2026-12-30)

Větev ovladačů již obsahuje předchozího kandidáta VirtIO Block s opravou
mapování segmentů. CI #130 skončilo před sestavením vydání v samostatném
pomocném testu vlastnictví stránek VM: ochranná makra řetězcových volání
se rozbalila uvnitř definic dvou testovacích funkcí. Uzavření názvů
funkcí do závorek zachová ochranu volání, produkční kód VM i dosavadní
kontroly. Původní test projde bez fortifikace, s ní selže; opravený test
prochází v obou režimech (ELF32 překlad/link; ELF64 běh a UBSan).
Hostitelské testy osmi služeb a kontroly cílových objektů prošly.
Experimentální správce fyzické paměti nemá aktivovanou hardwarovou cestu;
nové služby vyžadují skutečné ověření vybraných testů v hostovaném systému.

### Kvalifikace nativního linku služeb (2026-12-30)

[Plné i386 CI #131](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52738519596)
prošlo hostitelskými kontrolami a cross-toolchainem, skončilo při linku
nativní služby random. Existující implementace NetBSD `explicit_memset`
chyběla v minimální knihovně C pro služby MINIXu. Do produkčního manifestu
libminc včetně bitcode grafu přidáváme původní společný zdroj; volání
bezpečného nulování zůstávají zachována. Nový předtest překládá skutečný
objekt produkčním receptem libminc a ověřuje vyřešení symbolu pro cílové
objekty random, VirtIO RNG a VirtIO SCSI v obou datových modelech. Běží
pouze běžný lokální test nulování bufferu, nikoli zařízení v guestu.
Plné vydání a skutečná kvalifikace v guestu stále zbývají.

### i386 CI #142: počáteční statistika souborového systému 9P

Oba transporty QEMU dokončily zápis SCSI, kontrolní čtení a ukončení služby.
Služba 9P připojila izolovaný export, ale VFS vrátil ENOSYS: po úspěšném
READSUPER vyžaduje STATVFS, který chyběl v tabulce služby. Standardní callback
podle existující konvence VTreeFS vrací příznaky pouze pro čtení a bez zkracování
názvů a limit délky názvu. Kapacitu hostitelského souborového systému nezveřejňuje;
neznámé počty zůstávají nulové ve struktuře inicializované knihovnou fsdriver.
Nepřidává nový RPC požadavek ani oprávnění a nemění zákaz zápisu. Hostitelská
zkouška ověřuje registrovaný callback před připojením, během něj i po odpojení
bez dalšího RPC. Skutečné připojení/čtení/odpojení v QEMU a nezávislá kontrola
zápisu na testovací disk zůstávají povinné; síťové timeouty jsou samostatná chyba.

### Stable i386 #145 a životní cyklus VirtIO Input

[Plné i386 CI #145](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52928758711)
prošlo všemi 25 úlohami. Oba transporty VirtIO Block/Network i RNG/SCSI/9P
prošly skutečnými zkouškami v QEMU. Prošly také instalace BIOS/UEFI,
USB/SATA, reinstalace a rozšířené testy včetně SMP. Stable je ověřený
commit `7c4283b5`; zdroje a hostitelské testy ostatních služeb samy
nedokládají běh zařízení v hostovaném systému.

Nový kandidát VirtIO Input při úklidu a před novým vyjednáním schopností
vynuluje typ zařízení, bitmapy, osy i stav zahozeného rámce. Dříve část
těchto údajů nuloval samotný test, takže při další inicializaci zakrýval
chybný starý typ zařízení. Nyní skutečná funkce projde postupnou
inicializací klávesnice, myši, tabletu, samotného kolečka, odmítnutím
zařízení bez podporovaných schopností a opět klávesnice. Samotné
ohlášené relativní kolečko je podporovaná schopnost ukazovacího zařízení;
neohlášené osy se nadále ignorují. Nemění se oprávnění ani pravidla
front a směrování událostí. Hostitelská zkouška a překlady cílových
objektů nenahrazují skutečný provoz VirtIO Input v QEMU.

### Opakované nastavení formátu zvuku

Opakované nastavení platného stávajícího mono/stereo formátu již
nezastavuje PCM streamy a nezahazuje nepřečtený záznam. Skutečná změna
počtu kanálů nadále vyžaduje zastavení a uvolnění obou streamů;
nepodporované nastavení je stále odmítnuto. Hostitelská zkouška skutečné
služby ověřuje pokračování přehrávání, přesné čtení zbývajícího záznamu
bez další periody a normální přechod na mono. Prošly běhy sh a Bash
s UBSan i bez něj a překlady ELF32 UP/SMP a ELF64 IPC56/120.
Skutečný provoz zvukového zařízení v QEMU tím není ověřen.

### Stav připojení VirtIO-FS

Služba FUSE pouze pro čtení potřebuje stejný standardní callback
STATVFS jako 9P. VFS jej vyžaduje po úspěšném READSUPER a jinak
libfsdriver vrací ENOSYS. Vrací místní příznaky pouze pro čtení
a bez zkracování názvů a limit délky názvu; neznámé počty zůstanou
nulové. Nepřidává další RPC, přístup ani změnu souborů. Běžný hostitelský
test skutečné služby ověřuje registrovaný callback před a po připojení,
při připojení a po existujícím zastavení transportu, bez požadavku na
hostitele. Prošly běhy sh a Bash s UBSan i bez něj a překlady ELF32
UP/SMP a ELF64 IPC56/120. Skutečné připojení VirtIO-FS v QEMU zatím
ověřeno není.

Předtest zdrojového kódu prochází všechny tabulky fsdriver pro
připojování souborových systémů. Devět běžných tabulek registruje
STATVFS (MFS, EXT2, ISOFS, PTYFS, 9P, VirtIO-FS, PUFFS, SFFS a
VTreeFS); ProcFS, HGFS a VBFS používají společné tabulky. PFS je
záměrná výjimka: interní služba rour používá zvláštní cestu READSUPER
a VFS ji z výpisu statistik vynechává. Chybějící či nulový callback
běžného FS ukončí předtest chybou. SFFS a PUFFS nadále vyžadují
funkční backend. Statická kontrola nenahrazuje skutečný provoz.

### Izolovaná kvalifikace konzole v hostu

Volitelná služba VirtIO Console a nativní adaptér `vconsole-tty` mají
hostitelské testy přenosu a objektů. Samostatná volitelná kvalifikace
hosta používá přesný obraz i386 CI #146 ověřený SHA-256 místo nového
úplného buildu. Legacy i modern VirtIO blokový snapshot připojí
samostatný soukromý socket konzole bez sítě nebo exportu souborového
systému hostitele. Host ověří instalovaný adaptér, vytvoří dočasné
zařízení, dvakrát spustí službu a adaptér, počká na skutečný PTY
a pošle odlišnou odpověď na výzvu. Hostitel vyžaduje úplnou přesnou
odpověď, nikoli odraz vstupu, a dvě čistá ukončení a značky spuštění.
Obraz po ukončení QEMU musí být nezměněný.

Nové CI běží pouze na větvi `tests/i386-virtio-console-qualification-*`.
Ověří přesný zdrojový běh a SHA a samostatně oba transporty; nepatří
zatím mezi povinné úlohy plné i386 matice. Používá dříve kvalifikovaný
obraz, nikoli nový build ovladače. Lokální modely příkazů a odpovědí
(včetně skutečného páru soukromých socketů), odmítnutí kombinací
parametrů a syntaxe CI prošly. Skutečný běh MINIX hosta se prokáže
teprve po dokončení vybraných vzdálených úloh.

První izolované CI #1 dosáhlo skutečného přihlášení a ověřilo první
nezávislý obousměrný přenos konzole/PTY v obou režimech PCI. Selhalo
při ukončení: shell hosta ohlásil ukončenou asynchronní podskupinu,
a `wait` proto nedovolil pokračovat úklidu. Test nyní spouští binární
adaptér přímo jako jednoduchý asynchronní příkaz a obnoví umask
rodičovského shellu. Zachycený PID musí patřit skutečnému adaptéru;
požadavek na nulový návratový kód a úklid služby zůstává. Hostitelská
regrese nezávisle ověřuje PID, soukromá oprávnění výstupu a úspěšný
SIGTERM/wait. Druhý cyklus v hostu a úplná kvalifikace stále čekají.

### Konfigurace moderního Input a kvalifikace klávesnice z nového obrazu

První izolovaný boot moderní klávesnice ze zreferencovaného obrazu CI
#146 odhalil nesoulad konfiguračního rozhraní ještě před připraveností
služby Input. Typovaný dotaz je určen pouze pro inicializaci ověřené
konfigurační oblasti vstupního zařízení. Zpracovává definované šířky polí,
deklarovaný payload a soulad snímků; výstup zveřejní jen při úspěchu.
Obecné zápisy do moderní konfigurace zůstávají odmítnuté. Transportní
i servisní zkoušky kontrolují běžné operace a chybové stavy bez fyzického
zařízení.

Volitelný marker `[minix-virtio-input-fresh]` na develop (nebo explicitní
vstup workflow_dispatch `virtio_keyboard`) sestaví nový i386 obraz bez
obnovení obrazové cache a ve stejném CI běhu po běžném UEFI bootu ověří
obě soukromé dvojice stisku/uvolnění, restart služby a nezměněný hash
zdrojového obrazu. Historický obraz CI #146 se nepoužívá jako důkaz nové
opravy. Skutečná kvalifikace guestu čeká na úspěšný běh.

CI #148 potvrdila, že skutečná moderní klávesnice QEMU již dosáhne stavu
ready (32 slotů událostí); počáteční synchronizace LED ale vyvolala opakované
resety před zachycením klávesy. QEMU 8.2.2 hlásí na status frontě osm bajtů
přečtené pevné události, zatímco MINIX očekával pouze nula zapsaných bajtů.
Pro potvrzení LED se stejnou identitou požadavku se přijímají pouze délky
0 nebo 8; žádná délka neurčuje přístup k datům. Kontrola příjmové fronty,
identity, timeoutu i resetu zůstává beze změny. Hostitelská regrese skutečné
služby před opravou na běžném osmibajtovém potvrzení selže a po opravě
prochází včetně tří LED aktualizací obou konvencí, běžných stisků kláves,
odmítnutých délek/identit a čistého restartu. Skutečné zachycení klávesy
v hostu zůstává samostatnou kontrolou.

### Samostatná kvalifikace moderní relativní myši

CI #149 úspěšně ověřila dvě soukromá zachycení stisku/uvolnění kláves a
čistý restart služby ve skutečném UEFI HDD hostu. Následující test používá
přesný nový obraz tohoto CI pouze po ověření úspěšného výsledku celého
výchozího běhu (všech deset vybraných jobů včetně balení prošlo) a jeho SHA.
Volitelný marker `[minix-virtio-mouse]` ve
větvi develop (nebo `profile=mouse` ve workflow) nepotřebuje další plný
build. Zabalený obraz musí stále existovat; ověřuje se integrita gzip i
přesný SHA-256 rozbaleného obrazu.

`--virtio --virtio-modern --virtio-mouse` připojí jedinou moderní
relativní VirtIO myš k jednorázovému HDD snapshotu bez další sítě či
exportu hostitele. Oba starty musí najít právě jeden nový samostatný
`/dev/mouseN`, zachytit pevnou soukromou QEMU sekvenci pohybu X/Y a
stisku/uvolnění levého tlačítka jako čtyři přesné 20bajtové záznamy
včetně identity a příznaků. Po obou cyklech musí služba skončit a obnovit
původní inventář uzlů; kontrolní součet obrazu zůstane nezměněn.
Hostitelské regrese odmítají neúplná, nesprávná nebo přeuspořádaná data,
chybné uzly a chybové odpovědi monitoru. Skutečná kvalifikace myši v
QEMU prošla v CI #2; kolečko a fyzický hardware zůstávají neověřené.
Oprávnění a produkční chování ovladače se nemění.

### Samostatná kvalifikace moderního absolutního tabletu

Volitelný marker `[minix-virtio-tablet]` (nebo workflow `profile=tablet`)
používá stejný přesný úspěšně kvalifikovaný obraz CI #149 a ověřuje
jeho SHA-256 před i po testu. `--virtio --virtio-modern --virtio-tablet`
připojí jeden moderní VirtIO tablet v izolovaném HDD snapshotu. Dva
pevné vektory QEMU v rozsahu 0..32767 se ověřují jako souřadnice MINIX
v rozsahu 0..65535: (0,65535) a (32768,16384), spolu se stiskem a
uvolněním tlačítka. Každý cyklus musí vrátit právě jeden nový
`/dev/mouseN`, čtyři přesné 20bajtové záznamy a čistý návrat inventáře
po restartu služby. Test ovladač ani oprávnění nemění; skutečný QEMU
průchod tabletu zatím čeká. Kolečko, multitouch a fyzický hardware se
tím nekvalifikují.

### Kvalifikace konzole v trvalé vývojové větvi

Test konzole/PTY se nově vybírá značkou `[minix-virtio-console]`
při změně workflow nebo testu ve větvi `develop` nebo ručně v této
větvi. Nevyžaduje dočasnou větev ani další plný i386 build. Používá
úspěšný CI #161 (běh 53164509373, zdroj 5d2450debc6ed7b9ed124d17fb6244a109482ef6),
artefakt 18414664253 s přesným publikovaným digestem
`sha256:f7aad482840d5ef9826420b847db340507a1e0e901a22b355a777e0bfff28328`.
Oba transporty musí splnit nezměněný požadavek na dvě úplná předání dat,
čistý restart služby/PTY a shodu SHA-256 původního obrazu před a po běhu
soukromého snapshotu. Jde o připravenou hostovanou kvalifikaci již
sestaveného i386 obrazu, nikoliv důkaz úspěšného průchodu v QEMU.
Ovladače, oprávnění ani chování AMD64 se nemění.

### Ověřené výsledky nativních zařízení a kvalifikace kolečka

Byly znovu ověřeny skutečné výsledky hostovaných úloh: moderní
absolutní tablet CI #3 (53104505551) dokončil oba privátní záznamy
a úklid; Sound CI #1 (53150588623) dokončil oba cykly PCM přehrávání
a záznamu i restart; i386 CI #156 (53143322791) dokončilo dva
privátní cykly VirtIO-FS pouze pro čtení včetně metadat a odpojení.
Console CI #3 (53191353900) prošlo v legacy i modern PCI, v každé
úloze dvě skutečná spojení konzoly a PTY, restart služby a úklid
i kontrola nezměněného obrazu. Jde o QEMU, nikoli fyzický hardware.

Navazující izolovaná moderní myš rozšiřuje předchozí pohyb a stisk
tlačítka o jeden běžný krok kolečka (nahoru při prvním spuštění,
dolů při druhém). QEMU 8.2.2 při stisku generuje relativní krok
se znaménkem; existující MINIX ovladač překládá REL_WHEEL na
HID General Desktop Wheel (0x38). Na jeden cyklus požadujeme pět
celých záznamů, původní pohyb a tlačítko, identitu zařízení,
znaménkovou hodnotu kolečka a relativní příznak, následně nezměněné
ověření zavření, ukončení služby a inventáře uzlů. Tablet má
nadále čtyři záznamy. Myš používá přesný ověřený obraz CI161
s publikovaným hashem artefaktu, kontrolou gzip a nezměněného
raw hashe. Skutečné CI #9 (53198757761, úloha 164740809207)
potvrdilo oba směry kolečka, přihlášení a čistý restart, obraz zůstal
nezměněný. Hostitelské testy QMP nově ověřují fragmentovaný a slučovaný
JSON/CRLF stream i skutečnou výměnu přes lokální anonymní socketpair pro
klávesnici, myš a tablet. Všech 14 hostitelských testů prošlo; fyzický
hardware, ovladač ani oprávnění se nemění.

### Opakovaná výměna konzoly během jednoho spuštění služby

Navazující cílená kvalifikace vyžaduje čtyři samostatné výměny mezi
hostem a PTY, dvě při každém živém spuštění adaptéru, včetně řádku
s mezerou. Druhá výměna ověřuje, že původní adaptér stále běží;
teprve poté následuje dosavadní čisté ukončení a restart. Všech sedm
hostitelských testů prošlo, včetně čtyř skutečných výměn generovanými
shell příkazy přes lokální PTY a postupné výměny přes soukromý socketpair.
Zůstává přesný obraz CI161 a oba PCI transporty. Čtyřnásobný průchod
v QEMU dosud není ověřen.

Console CI #4 (53220113294) ověřilo oba transporty, čtyři soukromé
výměny, dvě na každý start služby, všech 18 příkazů a nezměněný
zdrojový obraz. GPU kvalifikace nově přenáší 2048 střídajících se
pixelů červená/modrá nebo zelená/žlutá ve dvou blocích po 4096 bajtech.
Přechází přes hranici řádku při obou rozlišeních a vyžaduje přesnou
shodu guestu i celého obrazu. Šest hostitelských testů prošlo; nový
izolovaný FullHD běh v QEMU zatím čeká.

GPU FullHD CI #5 (53224364039) potvrdilo skutečné přihlášení,
dva přesné snímky 1920×1080 s přenosem 2048 pixelů přes hranici
řádku, všech 17 příkazů a nezměněný diskový obraz. Následující Sound
kvalifikace zachovává plné PCM periody 3840 bajtů a při každém startu
přidává šest zarovnaných přenosů po 1280 bajtech v obou směrech.
Záznam musí mít přesně 7680 bajtů a odpovídat tiché referenci; oba
výstupy se uklidí. Čtyři hostitelské testy prošly, skutečný QEMU test
čeká. Tichý backend neprokazuje zvukový výstup na fyzickém zařízení
ani počet DMA period.

Sound CI #6 (53225339154, job 164825516943) potvrdilo skutečné
přihlášení, všech 19 příkazů, čtyři dílčí přenosy 1280 × 6 a nezměněný
zdrojový obraz. Nová VirtIO-FS kvalifikace ověřuje při dvou připojeních
přesné čtení 4096 bajtů od offsetu 3072, devítibajtový konec souboru
a přesný výpis 128 souborů. Dosavadní kontroly pouze pro čtení, metadat,
odpojení, exportu a obrazu zůstávají. Všech šest hostitelských testů
prošlo, včetně skutečného seekovatelného anonymního souboru a
referenčního výstupu shellu; nové QEMU ověření zatím čeká.

VirtIO-FS CI #9 (53226692403) skutečně potvrdilo dvě připojení,
nenulový offset, krátký konec souboru a přesné vyjmenování 128 souborů
při nezměněném privátním exportu a obrazu. Nová 9P kvalifikace přidává
stejné běžné operace pro oba transporty a dvě rozdílné položky ve
vnořených adresářích. Všech pět hostitelských testů prošlo; skutečná
9P kvalifikace čeká na plný i386 běh.

Jedinou úplnou kvalifikaci bez cache na stávajícím develop spouští
explicitní kombinace `[minix-extended]`, `[minix-clean]`,
`[minix-virtio-devices]`, `[minix-network]`, `[minix-virtio-input-fresh]`
a `[minix-virtio-fs-fresh]` v commit zprávě. Čistý marker platí pouze
na develop; běžné commity stále nespouštějí plný build.

### Nezávislé pozice otevřených souborů VirtIO-FS

Cílený běh moderního VirtIO-FS využívá přesný úspěšný
[i386 CI #169](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53228367020)
(27a9454a4bc0cb8eaa997a782528b5be90433d5d, všech 25 úloh prošlo),
artefakt vydání `18440424035` s publikovaným otiskem
`sha256:b51aa68e0d7b9b4a222a6bb8b18735734dcdc34e91a7e45d9f12cf07cb279757`.
Soukromý export obsahuje prázdný běžný soubor, třířádkový soubor a dvě
odlišné stejnojmenné položky ve vnořených adresářích. Na každém ze dvou
připojení pouze pro čtení musejí dva samostatně otevřené deskriptory téhož
souboru oba vrátit první řádek a nezávisle poté druhý; po uzavření
deskriptorů shellu a opětovném otevření musejí vrátit všechny tři řádky od
začátku. Čtení prázdného souboru musí vrátit nula bajtů a vnořené soubory
svůj odlišný obsah. Předchozí kontroly přesných bajtů, offsetu, EOF a výpisu
adresáře, obou připojení, hostitelského exportu jen pro čtení a SHA-256
původního obrazu zůstávají povinné. Použije se stávající marker develop
`[minix-virtio-fs]` bez dalšího plného sestavení. Skutečné QEMU ověření
nových běžných operací zatím čeká; produkční ovladač se nemění.

VirtIO-FS CI #10 (úloha 164977980637, zdroj 99df73b34294d69bb03ade63daf54177c0405a90)
potvrdilo skutečné přihlášení, všech osm nových značek ze dvou připojení
pouze pro čtení i předchozí kontroly; původní export a obraz zůstaly
nezměněné.

### VirtIO GPU přepis od nenulového offsetu

Cílený test moderního GPU nyní používá stejný přesný kvalifikovaný
artefakt CI169. Po každém dosavadním přenosu a porovnání 8192 bajtů
v guestu navazuje zápis 4096 bajtů od offsetu 4096, který obrátí fázi
střídajících se pixelů pouze v druhé polovině zapsaných dat. Úplné
kontrolní čtení v guestu i celý skutečný RGB obraz QEMU musejí odpovídat
smíšenému vzoru včetně nedotčených černých pixelů za touto oblastí.
Ve FullHD přepis zasahuje do prvního a druhého řádku obrazu. Oba starty
služby a úklid zůstávají povinné. Stávající marker develop
`[minix-virtio-gpu-fullhd]` vybere 1920×1080 bez dalšího plného buildu.
Skutečná kvalifikace přepisu zatím čeká; produkční kód, oprávnění
zařízení a AMD64 se nemění.

GPU FullHD CI #6 (53276313308, zdroj 0278c2ac7f5a2119a9c7b45c8fc34fdc6edaf919)
potvrdilo oba skutečné snímky 1920×1080 s přepisem od nenulového offsetu
po přihlášení i dosavadní úklid.

### VirtIO Sound střídavý obousměrný přenos PCM

Moderní zvukový test nyní používá přesný kvalifikovaný obraz CI169.
Dva dříve ověřené plné a dílčí přenosy PCM zůstávají. Při každém
spuštění služby nově jediný otevřený deskriptor pro čtení i zápis
musí postupně provést přehrání 3840 bajtů, tři čtení záznamu po 1280
bajtech, tři zápisy přehrávání po 1280 bajtech a čtení záznamu 3840
bajtů. Mezi operacemi se deskriptor nezavírá a služba nerestartuje.
Po uzavření musí přesně 7680 bajtů záznamu odpovídat tiché referenci;
dočasné soubory i služba se uklidí. Stávající marker develop
`[minix-virtio-snd]` spouští samostatnou kvalifikaci bez plného buildu.
Hostitelský model prověřuje obě postupné výměny přes soukromý socketpair;
skutečný obousměrný QEMU test zatím čeká. Tichý backend neověřuje
slyšitelný výstup, souběžné zpracování hardwarem ani počet DMA period.
Produkční kód, oprávnění zařízení a AMD64 se nemění.
