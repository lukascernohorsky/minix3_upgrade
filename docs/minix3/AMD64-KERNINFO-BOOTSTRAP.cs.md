# AMD64: informační stránka kernelu a inicializace VM/RS (28. 12. 2026)

Navazující etapa: [nativní plánování startu a SEF](AMD64-BOOT-SCHEDULING.cs.md).

Navazuje na draft PR #552 a [etapu TTY](AMD64-PRODUCTION-TTY.cs.md).
Jde o nativní přírůstek pro UP, nikoli o dokončený boot či vydání.

## Produkční změny

- Linker izoluje skutečnou `.usermapped` do jediné stránky. Počáteční
  VM a každá přijatá bootovací služba nyní dostává uživatelský RO/NX
  alias o jednu stránku nad výlučnou hranicí `kinfo.user_end`, mimo
  alokační prostor VM, přičemž zůstává nezmapovaná ochranná stránka. Fyzickou stránku odvozuje kernel z ověřeného vlastního RW/NX
  mapování, nikoli z adresy dodané VM.
- Kontrola rootu dovoluje výhradně tento jeden fyzický alias, vyžaduje
  úplný manifest, efektivní oprávnění a vlastnictví tabulek a zakazuje
  jiné fyzické či virtuální překryvy. Privátní struktury zůstávají
  neveřejné. `MINIX_KERNINFO` vrací skutečná ABI data, uživatelský
  ukazatel, metadata zásobníku a živé hodiny. Bez falešného ukazatele,
  spustitelné stránky IPC vektorů či vypnutí assertion v libc.
  Snapshot každého bootovacího rootu ověřuje přesně tento veřejný list.
- Nativní libc opravuje pořadí argumentů SENDA (tabulka, počet) na
  společné kernelové ABI (počet, tabulka).
- Serializovaný dispatcher VM/RS používá společný obslužný kód SENDA
  a čekajících příjmů nad ověřenými omezenými tabulkami. Ihned i
  odloženě doručená zpráva se skutečně kopíruje uživateli.
  Kontrolované kopírování mezi připnutými rooty nemění plánování
  blokovaného protějšku. Skutečný obslužný kód safecopy ověřuje
  grant VM od RS, tabulku grantů a endpointy. Bootstrap kopíruje
  omezenou veřejnou tabulku procesů RS; jiné kopie mezi rooty
  zůstávají zakázané. Zatím nejde o obecnou podporu grantů a IPC.
- Opraven link hostitelského VMCTL testu se skutečnými provider funkcemi
  boot VM, copy, procesů, hodin a nativní platformy. Fatální cesty
  hostitelského testu skončí trapem, privilegované přepnutí CR3 je
  obaleno. Nebyla přidána prázdná produkční implementace.

## Ověření

Příkazy jsou v [anglické dokumentaci](AMD64-KERNINFO-BOOTSTRAP.md).
Pro oba profily 56/120 B prošly na GCC/binutils:
- `test_x86_initial_vm_boot.sh`: skutečná konstrukce počátečního
  rootu a veřejné stránky, adresy, živé časové pole a ochranná stránka.
- `test_x86_native_kernel_vm_root.sh`: skutečné VMCTL a přijetí
  rootu, odmítnutí nepovoleného aliasu, jiné VA, zápisu a spuštění;
  sestavení původních ELF32 SYS_FORK a VMCTL jednotek.
- `AMD64_TRANSFER_BUILD_ONLY=yes` + `amd64_transfer/test.sh`:
  sestavení a link kvalifikačního nativního kernelu (včetně skutečného
  safecopy handleru), VM fixture a EFI aplikace.
- Disassembly skutečného objektu libc v obou profilech potvrdilo
  `xchg %rdi,%rsi` před SENDA `int $0xf1`.
- `test_amd64_kernel_core.sh`: sestavení společného kernelového
  kódu a podpory, regresní testy autorizace VMCTL a fork/exec.
- `test_amd64_vm_production_support_link.sh --minc-partial-host`:
  11 skutečných statických ELF64 obrazů v každém profilu (VM, RS,
  PM, VFS, DS, SCHED, MIB, PFS, MFS, memory a TTY). Plán deseti
  služeb a dvou fixture obrazů potřebuje 2546 (56 B) / 2659 (120 B)
  z 3072 rezervovaných stránek. Explicitní hostitelský profil
  nezahrnuje nepovinnou native VM live update; nejde o úplný
  cílový build ani spuštění služeb.

## Zbývající blokátory

QEMU/OVMF na hostiteli není. Změněné IPC/grant cesty jsou sestavené
a slinkované, nikoli vykonané v guestu. Je třeba ověřit skutečné
odmítnutí zápisu z CPL3, živý čas, VM/RS handshake. Firmware test nyní
kontroluje alias a ochrannou stránku všech přijatých rootů, fixture čte
skutečná data libc kerninfo, sleduje PIT a odmítá cílový kernelový zápis
do veřejné stránky. Je třeba rozšířit firmware
test za dosavadní milník nastavení práv až na SEF init/response.
Další kroky RS vyžadují skutečné plánování (`SYS_SCHEDCTL`),
uvolnění práv (`SYS_PRIV_ALLOW`), spuštění PM a dalších přijatých
služeb, notifikace a standardní životní cyklus VM. Omezený dispatcher
nelze bez těchto kontrol prohlásit za produkční scheduler.

Zbývá obecný fork/exec, nativní signály, autorizovaná diagnostika pro
TTY/IS, reálné TTY s ovladači, jednotný cílový build, instalační médium
a reboot z disku. SMP nemá nativní `arch_smp.h`. Plné CI nebylo ručně
spuštěno, celý IPC selector ani cílové readiness brány nejsou
deklarovány za úspěšné. Žádné nové Python závislosti.
