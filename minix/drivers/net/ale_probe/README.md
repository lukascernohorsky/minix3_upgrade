# Experimental Atheros L1E control-plane qualification

The `ale_probe` MINIX service is the first stage of a native driver for
PCI 1969:1026 (AR8121/AR8113/AR8114). The Eee PC 1000H may have this
device, but confirm its PCI ID on the actual hardware. The existing
`atl2` service targets L2 (1969:2048) instead.

The service is deliberately **not an Ethernet interface**. It does not
register with the network stack, allocate DMA, use IRQs or enable PCI
bus mastering. It reserves exactly one matching PCI controller, refuses
invalid BAR/capability or active MSI configurations, disables bus mastering
and INTx before MMIO, then resets the PHY and Ethernet controller, loads
and validates the station address, and reads PHY identity and link state
with bounded polls. Any failure is an error, not a successful link probe. Quiescence now
requires readback of the interrupt mask and all documented TX/RX queue,
DMA completion-mailbox and MAC enable fields, both before and after the
bounded idle poll. A dropped write, inaccessible register or enable field
that reappears during the idle poll fails the probe; zero idle status alone
is not enough. PCI cleanup also verifies memory-decode restoration while
keeping bus mastering disabled and INTx masked. It retains pending cleanup
when the command-register readback cannot be established. This is still a
control-plane check, not a proof of PCI DMA drain or safe live driver stop.

On a dedicated test Eee, from the installed image with the new service:

    minix-service up /service/ale_probe -label ale_probe -config /etc/system.conf.d/ale_probe

Look for `ale_probe:` output on the console or the system log. Note the
PCI revision, chip revision, MAC, PHY ID, BMSR and BMCR. A disconnected
physical link is valid (link=down). The new media status line is a
one-time diagnostic PHY snapshot: resolved 10/100/1000 Mbps and duplex
are reported only for recognized Attansic/Atheros PHY identities and an
operational, resolved link. Inactive, disconnected, still-negotiating or
unknown PHY states do not report a speed. A second current-link sample
is taken before publishing resolved media. This does not configure the
MAC, change PHY advertisements or prove packet transmission.
For a stable, known copper full-duplex autonegotiated sample, the
probe additionally reports the negotiated pause direction (RX, TX,
both, none or unknown). Forced/half-duplex modes are not applicable.
The peer must acknowledge a qualified base-page exchange; the probe
rechecks control, speed/duplex and link after collecting the sample
before reporting it. Both final status reads must indicate completion
of autonegotiation, and a pending restart is treated as unresolved.
This is diagnostic only and never sets MAC flow control. For a resolved
autonegotiated 1000BASE-T PHY, the probe also reads its clock
master/slave status, requiring matching advertised duplex, both
receiver-status indications and no timing-role fault. Non-Gigabit
links do not read these additional registers. The idle-error count
is not reported. This is diagnostic only and does not change PHY timing
role, advertisement, test mode or MAC configuration. Copper PHY
media abilities (10T/100TX and other standard base modes) are now
reported separately from negotiated speed, with extended 1000T
ability sampled only on a recognized, active PHY with the BMSR
extended-status indicator. Unknown/unsampled extended abilities
are not labeled unsupported. Static capability masks that change
during the recheck are not reported. This diagnostic can assist in
confirming the hardware model on an Eee, but says nothing about
packet transfer or the MAC's supported operating modes.
Then release its PCI reservation:

    minix-service down ale_probe

Starting this service resets the selected controller and disables its
DMA and interrupts; do not run it on a controller in active use. It
keeps the PCI reservation until stopped even though MMIO is unmapped
after the probe. PCI bus mastering remains disabled and INTx masked;
the previous memory decoding state is restored. No automatic startup
or netconf registration is added. Do not select this for normal networking.

Host regression: `sh releasetools/test_ale_probe.sh`. Set `ALE_UBSAN=1`
for the host undefined-behavior checks and `ALE_TARGET_COMPILE=1` on an
x86 Linux compiler host for actual MINIX i386 UP/SMP driver object checks.
The host fixture exercises the exact MMIO control core and PCI cleanup
function with fake registers, including failed writes and later retry.
Physical qualification is still required: QEMU's ordinary Ethernet
models do not establish AR81xx PHY/DMA compatibility.

The probe now reports a CPU-only standard Ethernet queue sizing plan:
256 TX entries (255 usable), two RX pages with a separately sized backing
tail and completion-mailbox sizes/alignment. This plan follows the
non-jumbo NetBSD L1E geometry. No backing memory or physical addresses
are allocated, mapped or passed to the device. Host fixtures exercise
the software-only TX cursor, leaving one unused entry to distinguish
full and empty and checking ordinary ring wrap. The cursor is not a hardware completion decoder. An ordered CPU-only
packet metadata FIFO now groups slot reservations by software packet,
with up to 32 slots per packet (or fewer when ring capacity is smaller).
Peek/pop retire entire independently qualified software packets only;
the FIFO stores counts, not packet contents or hardware addresses.
Host fixtures cover mixed slot counts, full/empty states, FIFO order
and ring wrap. A CPU-only prefix retirement helper batches complete packet
metadata records within a software-qualified slot budget, leaving any
partially covered record pending. The budget counts from the present
software consumer, not a raw device index or a delta from a previous
call. The helper is not a hardware completion or buffer-release path.

The next TX building block, `ale_tx_wire.c`, implements the actual
16-byte little-endian AR81xx TX descriptor wire layout from the same
pinned reference: 64-bit address, 14-bit length and EOP only on the last
segment. Ordinary frames use no checksum offload, VLAN insertion or TSO;
14–1518 bytes before hardware FCS are accepted, with automatic padding
still a prerequisite for short frames when hardware is eventually enabled.
The generic CPU ring has 255 usable entries, but actual TX staging keeps
three entries unused (253 of 256), matching NetBSD's strict admission rule.
Each admitted CPU staging batch has a non-reused ordered ticket;
only after independently verified bus publication may its metadata be marked
published. The core itself never publishes to hardware. A synchronized
CPU-owned CMB copy (10-bit consumer field) or 16-bit MMIO index sample must
remain within the published prefix and cannot move backwards through a
partially completed packet. Only complete software packet records retire;
partial progress is retained. A conflicting publication ticket, impossible
index, or inconsistent prefix fails without retirement. On hardware
publication failure the future binder must quarantine/reset the mapping;
reinitializing the software queue must invalidate outstanding tickets.
These checks neither prove actual DMA ownership/synchronization nor release
buffers, and cannot qualify a stale sample across device reset or ring reuse.
The driver remains a probe, not a network interface.

The CPU-only RX record planner calculates aligned record sizes for
ordinary standard Ethernet frame lengths, including the status header
and FCS accounting. The opt-in diagnostic reports the maximum aligned
record size. A logical RX page cursor stops when it reaches the nominal
page end (including any final record's backing tail); it never recycles
pages or transfers ownership to a device. Geometry tests use numeric
frame lengths only, never raw packets, descriptor contents or DMA
memory. This is not a hardware receive/completion parser. The two
logical RX page labels now have a serialized CPU-only accounting
lifecycle: finishing one page does not switch automatically, no
partially accounted page can be abandoned, and an exhausted page can
only be reinitialized explicitly while inactive. Tests exercise both
pages and exhaustion/reinitialization using only software metadata.
These operations never allocate, map, release or change ownership of
real backing memory. Neither the size plan nor these tests qualify DMA,
hardware ownership, interrupts or packet transfer.

The RX wire building block, `ale_rx_wire.c`, now decodes the real 16-byte
little-endian return status preceding each frame. It checks the global
16-bit sequence (including wrap), 14-bit reported wire length including
FCS, complete status/payload coverage within the monotonically observed
producer copy, and 32-byte alignment with the distinct backing tail. The
producer is a byte extent: alignment padding need not be received data.
A complete record first becomes pending; a matching one-time retirement
after the caller copies or discards it advances cursor and sequence.
Physical error records (including flagged runts shorter than FCS) advance
only bounded record geometry and have a zero copy length. Checksum-only or
protocol-length errors remain for software validation; no hardware
checksum is trusted. VLAN-stripped status is discarded until tag handling
is available. Untagged or in-band-tagged standard frame bytes are not
modified. An oversized or inconsistent status requires error recovery,
not unbounded skipping.

Each initial/recycled page is prepared with a unique ticket and may be
marked published only after independent bus-layer publication confirmation.
The decoder refuses unpublished pages, stale tickets, backwards producer
samples and mismatched sequence/retirement records. It switches only from
an exhausted page to a published alternate page, and recycling requires an
exhausted **inactive** page plus independently verified device ownership and
lifetime. Verified whole-controller reset invalidates pending records while
preserving ticket progression. The caller must provide CPU-owned stable
page and CMB copies; this core neither synchronizes DMA, clears a mailbox,
writes RXF_VALID nor releases or grants ownership of actual buffers.
The fixtures cover every length from 0 to 1522 under both raw-end and
aligned producer samples, the maximum backing-tail record and two-page
sequence progression. None of this is live hardware reception.

The next bus-integration building block, `ale_dma_plan.c`, joins those TX
and RX software flows to the pinned NetBSD DMA layout without executing
any MMIO. It requires the exact Atheros PCI identity and accessible BAR,
a caller-supplied independently verified cold-reset/ownership epoch and
quiescent state (PCI memory decode enabled, bus mastering disabled, INTx
masked, MSI/MSI-X independently inactive, interrupt mask and idle status
zero, TX/RX queues, MAC and completion-mailbox enables clear). These are
preconditions, not physical DMA-drain proof. All six mapped regions must
be independently qualified single-segment, pinned, CPU-exclusive, zeroed
and pre-synchronized; their distinct lease identifiers must match the
reset epoch. The plan rejects absent/unaligned/overflowing/overlapping
physical ranges (including the MMIO BAR), incorrect mapped sizes or a
region crossing the shared high-word window. It follows the reference's
page-aligned allocations, includes each RX backing tail, and refuses
non-pristine or already published TX/RX state. Native i386 planning is
strictly 32-bit (`phys_bytes`); the explicitly named wire-model entry
can test common 64-bit high-word encoding only, not qualify native i386
DMA or an AMD64 driver.

The exact inert register sequence is:

| Order | Register | Width | Planned purpose |
| --- | --- | --- | --- |
| 1 | `0x1540` | 32 | Shared high address word |
| 2 | `0x154c` | 32 | TX descriptor ring low address |
| 3 | `0x155c` | 32 | Ring entry count |
| 4–5 | `0x1544`, `0x1548` | 32 | RX page 0/1 low address |
| 6–8 | `0x1840`, `0x1820`, `0x1824` | 32 | TX CMB and RX CMB 0/1 low address |
| 9–10 | `0x15f4`, `0x15f5` | 8 | **Deferred** page-valid records |
| 11 | `0x1558` | 32 | Nominal RX page bytes, excluding backing tail |
| 12 | `0x1534` | 32 | **Deferred** DMA-block-load record |

These are data records in a software plan, not MMIO instructions to execute.
The planner has no MMIO executor or hardware/DMA callback and does not
publish either flow, turn on bus mastering, mark a real page valid, load
actual DMA blocks, enable IRQs/MAC/queues, or release any DMA ownership.
Plan revalidation compares the actual layout, lease/reset/page tickets and
exact ordered fields against the current independently qualified inputs.
Host tests exercise all 248 legal ring sizes, an inert byte-array register
map, and rejected layouts/partial states. This is not a hardware test.

The dormant bus preparation layer, `ale_dma_prepare.c`, now extracts a
separate exact nine-element **32-bit layout-only** subset of the full
validated plan (address, count and nominal size). It cannot accept
RXF_VALID, DMA_BLOCK_LOAD, MAC/queue/CMB enable, interrupt or arbitrary
register writes. Its abstract callbacks are not connected to the MINIX
probe, nor to any physical device. The mock-bus test is their only user.
Before and after every attempted write it verifies live PCI command
(bus mastering off, memory decode on, INTx masked), independently
reported MSI/MSI-X inactivity, accessible master and idle, interrupt mask,
and all stopped control fields as in the cold-reset precondition. It also
revalidates the same captured generation/leases/TX/RX tickets; a newly
valid but different plan is not permission to continue an old transaction.

Every baseline layout value is captured before touching any register.
The pinned reference writes these layout registers as dwords but does not
establish exact readback capability; the dormant binder therefore treats
inaccessible, floating or nonmatching readback as failure, not evidence
of physical support. Each attempted write is journaled before invocation
because a failed callback may still have reached hardware. Immediate and
whole-prefix verification can detect dropped writes or register aliasing.
On failure, only the attempted safe-register prefix is restored, in reverse
order, with the same live checks and exact readback. An uncertain restore
retains the journal and its remaining prefix; a later retry requires the
same independently verified reset/lease/ownership context and renewed
quiescence. An unexpected competing layout writer or externally changed
applied layout stops all further writes, including rollback, and retains
conflict evidence for independent reset/ownership recovery. A restored
journal records attempted fields only; it is not proof of DMA drain,
actual buffer ownership or readiness. No control register is written by
this layer and it does not try to repair or re-enable a non-quiescent device.
The host fixture exercises 99 per-register write/readback and live-state
fault cases, unsafe-subset rejection, late alias, conflict and stale-epoch
rollback. None of these tests executes a real bus operation.

The repeatable media building block `ale_media_refresh` reuses the actual
qualified PHY sampling core. It takes the previously successful probe
information and an independently retained, serialized MDIO mapping. It
reads the captured PHY ID values before and after the sample, never resets
or configures the PHY, and keeps controller identity and sizing information
unchanged. An inaccessible or changed PHY ID, MDIO timeout or other failed
sample clears current media speed, duplex, pause, Gigabit role and cached
capabilities and returns the underlying error. A down or not-yet-resolved
link also cannot carry over the previous speed/duplex. Matching PHY ID
values are only model identity evidence, not proof of an unchanged physical
device, mapping, reset generation or DMA ownership; those lifetime checks
remain the caller's independent responsibility.

The associated `ALE_LINK_UP`, `ALE_LINK_DOWN`, `ALE_LINK_CHANGED` and
`ALE_LINK_UNCHANGED` outcomes distinguish gaining/losing a qualified
resolved link from changes in its media properties, while suppressing
duplicate reports for repeated observations. They are diagnostic outcomes,
not commands, and losing a resolved sample does not necessarily mean the
physical cable disconnected. The existing one-shot probe shares the
initialization of sample fields. A future binder can call refresh only
after its own mapping qualification; the current diagnostic service does
not poll the device after its one-shot probe. The host fixture exercises
ordinary link up/down, autonegotiation, speed, duplex, pause and inactive
transitions, timeouts, recovery and model identity changes, and asserts
that refresh requests only MDIO reads. Nothing in this layer enables
interrupts, DMA, TX/RX or network registration. All existing ALE host tests
and real target ELF32 UP/SMP compile/partial-link checks are retained.

Next stage: implement bounded DMA allocation, actual descriptor/page ring
binding and independently verified hardware publication, packet copy/receive callbacks, DMA lifetime,
interrupt masking/acknowledgment, netdriver callbacks,
link negotiation, safe stop/restart and actual packet tests. No DHCP,
IP traffic or network performance claim is made by this probe.

Register definitions and PHY setup sequence are adapted from NetBSD
`sys/dev/pci/if_alereg.h` and `sys/dev/pci/if_ale.c` at commit
[`654655e59c0a07a220db08a3e12954e2dd33b064`](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/pci).
Read-only media decoding also follows NetBSD `sys/dev/mii/atphy.c`,
`mii.h` and `miidevs.h` from the same commit. Pause direction decoding
uses the copper base-page rules of `mii_physubr.c` from that commit.
Their BSD license is retained in source and the installed service
configuration.

## Česky

První fáze nativního ovladače Atheros L1E. Službu spusť ručně dle
příkazu výše pouze na vyhrazeném testovacím stroji. Ověří PCI, reset,
MAC a PHY; u rozpoznaného a vyjednaného PHY vypíše také vzorek rychlosti
a duplexu. Nejde o nastavení MAC ani funkční linku pro provoz paketů;
síťové rozhraní zatím neposkytuje. Plán velikostí TX a RX front i test
softwarového počítadla popisují pouze CPU metadata, nic nemapují
ani neaktivují na zařízení.
Nové jádro TX připravuje skutečný 16bajtový little-endian formát
popisovače AR81xx (64bitová adresa, 14bitová délka a EOP pouze u posledního
segmentu). Pro budoucí hardware nechává tři položky rezervované; běžný
rámec nepoužívá offload ani vkládání VLAN. Čísla potvrzení staged dávek
jsou jedinečná a pořadová; dokud budoucí PCI vrstva neověří skutečné
zveřejnění dávky, nelze ji uznat za dokončenou. Vstup CMB nebo MMIO je
pouze nezávisle synchronizovaný vzorek indexu; kontroluje se platný
publikovaný rozsah, postup indexu a celé dokončené softwarové pakety.
Částečný paket se neuvolňuje. Nic z toho nezapisuje do DMA, nemění
vlastnictví paměti ani nespouští síťový provoz.
Nové RX jádro dekóduje skutečný 16bajtový little-endian stav RRS před
rámcem, globální 16bitovou sekvenci včetně přetečení, 14bitovou délku s FCS,
monotónní hranici dostupných bajtů a zarovnání na 32 bajtů včetně přesahu
stránky. Platný záznam čeká na jednorázové potvrzení zpracování; chybné
fyzické rámce a označené krátké rámce se účtují bez kopírování, chyby
kontrolního součtu se ponechávají softwaru. Stav odstraněné VLAN značky se
zatím zahodí. Každá stránka má jedinečné potvrzení přípravy a ověřeného
zveřejnění. Přepnutí vyžaduje vyčerpanou aktuální a již zveřejněnou druhou stránku;
obnovení vyžaduje neaktivní vyčerpanou stránku a nezávislé ověření
vlastnictví. Po nezávisle ověřeném resetu se čekající záznamy zneplatní a
čísla potvrzení se neopakují. Vstupem jsou výhradně stabilní CPU kopie
stránky a CMB. Nejde o synchronizaci ani zápis DMA, vymazání skutečné
schránky CMB, změnu RXF_VALID, uvolnění paměti či fyzický příjem paketů.
Nové jádro `ale_dma_plan.c` propojuje připravené TX/RX fronty s přesným
rozložením šesti DMA oblastí podle NetBSD. Kontroluje PCI identitu a BAR,
nezávisle potvrzený reset a klidový stav, vypnutý bus mastering a přerušení,
jednosegmentové zarovnané oblasti s odděleným potvrzením výhradního CPU
vlastnictví, inicializace a synchronizace. Odmítá překryvy, přetečení,
chybnou velikost, zastaralou generaci a již zveřejněné či nečisté stavy, které
nesplňují podmínky čerstvé inicializace. Nativní i386 přijímá pouze
32bitové adresy; 64bitový společný horní registr je testován jen jako
samostatný model kódování. Výstupem je přesně dvanáct datových položek
plánu (viz tabulka výše), včetně výslovně odložených osmibitových
RXF_VALID a DMA_BLOCK_LOAD. Neexistuje kód pro provedení těchto položek
na hardware. Hostitelský test ověřuje 248 povolených velikostí TX fronty
a napodobené registry v obyčejném byte poli, nikoli fyzické DMA či síť.
Nová neaktivní vrstva `ale_dma_prepare.c` odděluje z plánu přesně devět
32bitových bezpečných zápisů rozložení adres/počtů/velikostí. Odmítá
odložené RXF_VALID/DMA_BLOCK_LOAD i zapínací nebo jiné zápisy. Před a po
každém pokusu o zápis znovu ověřuje stav PCI, vypnuté IRQ včetně
nezávislého potvrzení MSI/MSI-X, zastavené fronty/MAC, klid a shodnou
generaci resetu, potvrzení vlastnictví a TX/RX. Nejprve načte původní hodnoty,
po zápisu vyžaduje jejich ověřitelný readback a nakonec ověří celý rozsah.
NetBSD sice používá 32bitové zápisy, ale čitelnost těchto registrů výslovně
neprokazuje, proto je neověřený readback chybou. Pokus o zápis je zaznamenán
předem; při selhání se bezpečně ověřené původní hodnoty obnovují v opačném
pořadí. Při neověřeném úklidu zůstává stav čekající na potvrzené obnovení
stejného vlastnictví a klidu. Konfliktní cizí zápis zastaví i další pokusy o
obnovu do nezávislého resetu. Zkoušky 99 chybových případů používají pouze
napodobené callbacky; žádný není připojen ke skutečnému PCI zařízení.
Nedochází k aktivaci DMA, IRQ, MAC ani k uvolňování paměti.
Ověření vypnutí nově čte zpět masku přerušení a bity aktivace TX/RX front,
DMA completion mailboxů a MAC před i po časově omezeném čekání na klid.
Ztracený zápis, nedostupný registr či opětovná aktivace znamenají chybu,
i když registr stavu hlásí klid. PCI úklid kontroluje obnovení původního
memory decode, vypnutý bus mastering a maskované INTx; při neověřeném
výsledku zachová stav čekajícího úklidu. Neprokazuje vyprázdnění fyzického
DMA ani bezpečné zastavení aktivního síťového ovladače.
Po testu službu zastav; karta zůstává bez PCI bus masteringu a s
maskovaným přerušením. Test na skutečném Eee zatím neproběhl.

### Dormant six-region backing allocation / Neaktivní alokační vrstva

`ale_dma_backing.c` now derives all six region sizes from the actual queue
geometry and reserves page-rounded independent extents. It verifies nonzero
32-bit addresses, page alignment, inclusive last-byte overflow, unique
allocation identity and non-overlap with all previous rounded extents and
MMIO. The backend must prove pinned CPU-exclusive ownership, zero the entire
rounded extent and establish pre-sync; it cannot be substituted with a
synthetic flag. On ordinary failure the acquired prefix is released in
reverse order while still private. Failed cleanup preserves its journal for
retry; corrupt allocator output or uncertain ownership blocks cleanup.
Export marks the backing permanently retained *before* returning a layout;
there is no post-exposure reclaim path, not even after register rollback.
The host fixture crosses the actual planner boundary using mock allocations.

The existing MINIX `alloc_contig` uses preallocated contiguous anonymous
mapping and `sys_umap`, panics if translation fails, and `free_contig`
uses `munmap`. These do not provide retained allocation ownership on process
exit or a verified device drain. Internal VM `dma_lease` retains pages, but
has no driver IPC/mapping/reclaim and allows at most one 16-page (64 KiB)
lease per BDF. Each ALE RX region needs 198144 visible bytes, 200704 rounded
bytes. PCI containment is explicitly not a DMA-drain certificate. Thus no
production allocator is bound, nor any real DMA memory allocated or freed.

`ale_dma_backing.c` odvozuje všech šest velikostí z geometrie front a pracuje
s celými oblastmi zaokrouhlenými na stránky. Ověřuje 32bitové adresy,
zarovnání, poslední bajt bez přetečení, jedinečné identity a nepřekrývání
celých oblastí ani s MMIO. Backend musí nezávisle potvrdit výhradní vlastnictví
CPU a připnutí, vynulovat celou oblast a potvrdit synchronizaci. Při běžné
chybě se dosud neveřejné oblasti uvolňují v opačném pořadí; selhání úklidu
zachová záznam, neplatná alokace či nejisté vlastnictví brání uvolnění.
Export označuje paměť jako trvale zadrženou ještě před předáním adres.
`alloc_contig`/`free_contig` nezaručují zachování paměti po zániku procesu ani
vyprázdnění DMA. Interní VM lease nemá rozhraní pro ovladač a omezuje jednu
PCI funkci na jedinou oblast nejvýše 64 KiB; každá RX oblast potřebuje
198144 B, zaokrouhleně 200704 B. PCI containment není potvrzením vyprázdnění
DMA. Proto není připojen skutečný alokátor; testy používají pouze napodobený
backend a skutečný plánovač. Nejde o aktivní síťový ovladač.

Opakované diagnostické čtení `ale_media_refresh` sdílí skutečné jádro
kvalifikovaného vzorku PHY. Vyžaduje předchozí úspěšné ověření, nezávisle
zachované mapování zařízení a serializovaný přístup MDIO. Před i po vzorku
porovnává původní hodnoty identifikace PHY, nemění konfiguraci ani reset PHY.
Při chybě čtení, neodpovídající identifikaci nebo timeoutu zneplatní rychlost,
duplex, pause, gigabitovou roli i uložené schopnosti a vrátí původní chybu.
Odpojená nebo dosud nevyjednaná linka rovněž nezachovává předchozí rychlost.
Shodné hodnoty identifikace prokazují pouze model PHY, nikoli zachování
fyzického zařízení, mapování, generace resetu či vlastnictví DMA; nezávislá
kontrola životnosti zůstává odpovědností volajícího.
Výsledky `ALE_LINK_UP`, `ALE_LINK_DOWN`, `ALE_LINK_CHANGED` a
`ALE_LINK_UNCHANGED` odlišují získání či ztrátu kvalifikované vyjednané linky,
změnu jejích vlastností a opakovaný neměnný vzorek. Nejde o pokyny pro MAC;
ztráta kvalifikovaného vzorku nemusí znamenat odpojený kabel. Stávající
jednorázová diagnostika sdílí inicializaci polí vzorku, ale zařízení po
jednorázovém ověření dále nečte. Hostitelská kontrola ověřuje běžné změny
linkového stavu, rychlosti, duplexu, pause, vyjednávání, neaktivní stav,
chybu čtení, zotavení a změnu identifikace PHY. Ověřuje také, že opakované
vzorkování vyžaduje pouze čtení MDIO. Žádné DMA, přerušení, TX/RX ani síťová
registrace nejsou aktivovány. Zůstávají všechny dosavadní ALE kontroly a
skutečný překlad a částečné linkování ELF32 pro UP a SMP. Fyzický ovladač
ani síťový provoz dosud kvalifikovány nejsou.
