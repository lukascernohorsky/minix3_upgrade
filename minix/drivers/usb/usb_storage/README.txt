-------------------------------------------------------------------------------
*                           INFORMATION:                                      *
-------------------------------------------------------------------------------
README file for "USB Mass Storage driver" that uses DDEkit and libblockdriver.

created march-april 2014, JPEmbedded (info@jpembedded.eu)

-------------------------------------------------------------------------------
*                           KNOWN LIMITATIONS:                                *
-------------------------------------------------------------------------------
-Hardcoded interface number for bulk-only reset.
-Hardcoded configuration number for simple enumeration.
-Call to ddekit_minix_create_msg_q in _ddekit_usb_thread uses base that
 overlaps that of blockdriver's (in mass_storage_task) so initialization
 must be done in fixed order.
-Some of DDEKit's functions are declared in source files as they are missing
 from headers.
-DDEKit has 'init' but no 'deinit' call, so memory is spilled.
-Hardcoded geometry.
-LUN always set to 0.
-SIGTERM handler uses exit instead of DDEkit semaphores.
-mass_storage.conf taken from dde-linux26-usb-drivers.
-Subpartitioning does not seem to work.
-Type ddekit_usb_dev is not defined in any header file but two variants of it
 should exist (client and server).
-Magic number in URB setup buffer assignment as there is no header for that
 (like usb_ch9.h for descriptors).
BOT/SCSI transfer correctness (local regression qualification):
- READ/WRITE(10) CDBs reject a transfer whose ending LBA exceeds 32 bits,
  independently of the blockdriver partition/window check.
- READ CAPACITY big-endian fields are decoded without signed-shift overflow.
- The service records the exact submitted command, direction and actual data
  URB length; failed or already consumed commands cannot accept a status.
  Fixed-size READ/WRITE/CAPACITY and TEST UNIT READY reject incomplete
  processing even if CSW reports GOOD. INQUIRY and REQUEST SENSE may report
  residue when their meaningful prefix covers all fields the parser uses.
  Short actual URBs are still rejected by the existing transport policy.
- `releasetools/test_usb_storage_limits.sh` exercises the actual CDB/CSW
  code and actual adapter bodies with mock URBs. USB_STORAGE_UBSAN=1 and
  USB_STORAGE_TARGET_COMPILE=1 add UBSan and strict i386 UP/SMP objects.
  No physical USB or driver activation qualification is implied.

Opravy BOT/SCSI: READ/WRITE(10) ověřují také poslední LBA, dekódování
READ CAPACITY nepoužívá přetékající znaménkový posun. Skutečný ovladač
kontroluje příkaz, směr, skutečnou délku URB a stav dokončení; neúplné
zpracování pevných přenosů není úspěch ani při CSW GOOD. INQUIRY a REQUEST
SENSE mohou označit nepoužitý konec odpovědi, jsou-li dostupná všechna
čtená pole. Kratší skutečné URB zůstávají odmítány. Zkoušky pracují s
napodobeným přenosem a skutečným zdrojovým kódem, nikoliv hardwarem.

Endpoint enumeration now shares the existing architecture-neutral USB2
configuration and SCSI/BOT class decoder instead of independently walking
packed descriptors. DDEKit's current server binds one interface and the
legacy HCD selects configuration index zero/value one and default alternate
zero. The storage client admits only that exact one-bit claim and a single
SCSI-transparent BOT bulk IN/OUT pair from the selected default alternate.
It checks the complete configuration length, nonzero endpoint numbers,
reserved bits, valid bulk packet sizes and a coherent full/high-speed size
profile. Endpoint state is invalidated before enumeration; the pair is
published only after all checks pass. The legacy 128-byte descriptor request
limit remains: larger configurations fail closed rather than use a prefix.
The request buffer is zeroed before DDEKit copies it. The actual negotiated
speed/setup, controller transport and physical hardware remain unqualified;
this change does not repair the upstream DDEKit claim bitmap creation for
interface numbers outside its supported range.

Enumerace endpointů sdílí existující dekodér USB2 a SCSI/BOT. DDEKit váže
jediné rozhraní; stávající HCD vybírá konfiguraci indexu 0/hodnoty 1 a
výchozí alternativu 0. Klient přijme jen přesné jednobitové označení
rozhraní a jednu dvojici bulk IN/OUT SCSI transparent BOT ze stejné výchozí
alternativy. Kontroluje celé deskriptory, čísla endpointů, rezervované bity
a povolené velikosti paketů. Před enumerací zruší uložené endpointy a
publikuje dvojici až po všech kontrolách. Dosavadní limit 128 B zůstává;
delší konfigurace se bezpečně odmítne. Buffer požadavku se nuluje. Skutečná
rychlost, nastavení řadiče a fyzické přenosy nejsou tímto ověřeny, ani tvorba
bitové masky ve společném DDEKit serveru mimo podporované rozhraní.

LUN0 media admission and geometry:
- The current BOT CBW always encodes LUN zero, so only disk minor 0,
  primary minors 1..4 and MINIX subpartition minors 128..143 are exposed.
  Other drives or negative device minors are rejected before indexing.
- READ CAPACITY retains an independent media size; mutable DIOCSETP
  geometry cannot authorize transfers outside that aligned 512-byte media
  extent. Every open checks a nonempty selected partition, including when
  the disk is already open. An aligned empty partition retains EOF semantics
  for an internal transfer, but cannot be opened as an available partition.
- Conventional synthetic CHS uses 64 heads and 32 sectors, dividing bytes
  by 512*64*32. Invalid or unqualified geometry reports zero cylinders.
- Detachment invalidates endpoint, capacity and partition records while
  preserving the old open count. Existing handles may close, but a newly
  attached medium cannot be opened or used until those counts drain and a
  fresh READ CAPACITY succeeds. Attachment epochs guard successful command,
  data, status and descriptor completions against a changed device.
  This is not a DDEKit outstanding URB cancellation/drain implementation;
  disconnect with a transport that never completes may still block and
  requires separate transport qualification. No physical hotplug is claimed.

LUN0 a geometrie média: příkaz BOT vždy používá LUN 0, proto jsou dostupné
jen minor 0, primární oddíly 1..4 a pododdíly MINIX 128..143. Jiné disky a
záporná čísla se odmítají. Kapacita READ CAPACITY je nezávislá na měnitelné
geometrii DIOCSETP; přenos a každé otevření kontrolují zarovnání a meze
skutečné kapacity. Prázdný oddíl nelze otevřít, ale platný prázdný rozsah
zachová EOF. Fiktivní CHS používá správný dělitel 512*64*32, neplatná
geometrie hlásí nulu válců. Při odpojení zanikne kapacita, oddíly a
endpointy, počty starých otevření zůstávají pro uzavření; nové médium
nesmí být použito do jejich uzavření a nového READ CAPACITY. Generace
připojení kontroluje úspěšné návraty řídicích a datových přenosů. Nejde o
implementaci rušení či vyprázdnění čekajících DDEKit URB při odpojení;
skutečný hotplug ani fyzické zápisy nebyly testovány.
