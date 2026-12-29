# Produkční port AMD64 — průběžný stav TTY a knihoven (28. 12. 2026)

[English](AMD64-PRODUCTION-TTY.md)

**Stav: nativní port není dokončen; nejde o vydání ani instalovatelný MINIX.**
Základ je PR [#551](https://github.com/lukascernohorsky/minix3_upgrade/pull/551),
commit `add33ef5519eeb84b682c9bfc91f2194bd0ff8b0`. Před zahájením
byla ověřena větev, novější AMD64 kandidát nebyl nalezen. Poslední
zkontrolovaný firmware běh [CI #48](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52200940368)
(job 161422317074) načetl deset skutečných obrazů služeb a spustil skutečné
VM a RS v uživatelském režimu. Časná volání RS prošla, běh skončil na
`get_minix_kerninfo(): _minix_kerninfo != NULL`. V #551 již řešené
linkování init/getty dále postrádá nativní `__sigreturn`.

## Změny

- NBMake pro i386 a x86_64 vybírá skutečný sdílený PC backend TTY:
  konzoli, klávesnici, UART a font CP437. Nejde o simulovaný ovladač;
  samotný výběr kódu nezajišťuje nativní kernelová přerušení.
- Interní synchronní buffer TTY je plnohodnotný ukazatel, oddělený
  od identifikátoru grantu klienta. Klientský přístup stále prochází
  `sys_safecopyfrom`, sériový ovladač vrací chybu namísto odesílání
  starých dat. Libsys vybírá skutečná PC volání `sys_in`, `sys_out`,
  `sys_voutb`, `sys_readbios`. Kontroly oprávnění kernelu zůstávají
  nutné. Při chybě `sys_in` se výstup nemění.
- Nativní libminc zahrnuje skutečné NetBSD `memcpy_chk` s existujícím
  `__chk_fail` v nativním i bitcode grafu. FORTIFY není vypínáno.
  Neplatná geometrie BIOS konzole je odmítnuta, GOP zůstává samostatný.
- Nový hostitelský regresní test ověřuje produkční pomocné funkce
  s řízenou závislostí na IPC kernelu. Hostitelská sada a IPC selektor
  testují oba payloady. Volitelné statické linkování celého TTY
  používá skutečné zdroje, CSU a knihovny ve stávající výslovně
  omezené kvalifikační cestě. TTY zatím nenahrazuje maketu v boot obrazu.
- Nepřidáváme Python závislosti ani neodstraňujeme produkční AMD64
  pojistky. Master/stable nejsou měněny. Sdílená úprava sériového
  backendu ARM nebyla ověřena cílovým ARM překladačem.

## Ověření a reprodukce

Přesné příkazy pro sestavení NBMake, samostatných SDK, testy a linkování
jsou uvedeny v [anglické dokumentaci](AMD64-PRODUCTION-TTY.md#reproduce-locally).
Lokálně použit Linux x86-64, GCC 14 a GNU binutils. Nebyl dostupný
QEMU/OVMF ani cílový MINIX Clang.

| Kontrola | i386 (56 B) | AMD64 (56 B) | AMD64 (120 B) |
| --- | --- | --- | --- |
| SDK a ABI | prošlo | prošlo | prošlo |
| Skutečné objekty libsys | 135/135 | 122/122 | 122/122 |
| TTY a PC podpora, relokovatelný link | prošlo | prošlo | prošlo |
| Regrese ukazatele, grantu a DEVIO | ELF32 nespuštěno | prošlo na hostu | prošlo na hostu |
| Statické TTY ELF64 bez nedefinovaných silných symbolů, interpretu a W+X LOAD | netestováno | prošlo | prošlo |
| VM boot-only, RS/PM/VFS/DS/SCHED/MIB/PFS/MFS/memory statické ELF64 | netestováno | prošlo | prošlo |
| Plný build, login, shell, instalace a reboot | netestováno | neověřeno | neověřeno |

Manifest libminc: i386 141 nativních objektů / 272 položek bitcode grafu,
AMD64 142 / 274. Linkování VM nezahrnuje nepovinné live update a MFS
ramdisk slouží ke kvalifikaci, nikoliv k produkční instalaci. Existující
plán deseti služeb a dvou testovacích obrazů vyžaduje 2546 (56 B),
resp. 2659 (120 B) stránek z rezervovaných 3072. Nový TTY obraz se do
tohoto výpočtu zatím nezapočítává. SDK a výstupy obou AMD64 ABI zůstaly
oddělené; zpráva i386 má nadále 64 B, AMD64 64/128 B.

SHA-256 místních TTY výstupů:
- 56 B: `1130a65eb43c2ea0e181fd2d5e0e57c4cae4a41f948c7eaa1e73434540f26f43`
- 120 B: `e49e8baf3de1676e7922353967de2ccbc6dabb55b631e6120372819071466861`

Dodatečné lokální kontroly po otevření draftu:

- `sh build.sh -m i386 target-check`: návrat 0. Pro amd64 očekávaný
  návrat 1: port není kvalifikován, readiness inventář uvádí chybějící
  strojové hlavičky memory/ipcconst a fragment libc systémových volání.
- `test_x86_ipc_selector.sh`: návrat 1. Kontrola profilů build.sh,
  samostatných výstupů, odmítnutí přepsání SDK cizím ABI a předchozí
  kontroly wide služeb prošly. Následující hostitelský link testu
  nativního VM rootu selhal na symbolech `amd64_boot_service_ready`,
  `data_copy`, `enqueue`, `amd64_boot_vm_self_map`,
  `amd64_boot_bind_service`. Stejnou chybu (návrat 1) reprodukuje
  samostatný `X86_IPC_PAYLOAD=120 test_x86_native_kernel_vm_root.sh`.
  Produkční VMCTL zdroj a testovací skript a klient se od #551
  nezměnily. Celý selektor tedy není zelený, k novému wide TTY testu
  přes selektor nedošel; přímý TTY test na wide SDK prošel.
  Selhání linkování hostitelského testu samo o sobě neprokazuje, že
  providery chybí v každém cílovém kernelu. Opravit vazbu testu na
  skutečný produkční kód, nikoli doplnit prázdné implementace.
- Nativní SMP test dále uvádí chybějící `arch_smp.h`. SMP není
  kvalifikováno.

Plné CI nebylo ručně spuštěno; celá souhrnná sada ani cílový MINIX
Clang nebyly lokálně ověřeny.

## Pokračování podle závislostí

1. Zpřístupnit skutečnou vyhrazenou nativní stránku kerninfo
   (`minix/kernel/usermapped_data.c`, `arch/x86_64/kernel.lds`).
   Inicializovat veřejná data zásobníku a času, ABI příznaky a uživatelské
   virtuální adresy. V každém uživatelském rootu povolit pouze přesně
   autorizovaný read-only/NX alias. Zachovat kontrolu vlastnictví;
   plošné vypnutí ochrany proti fyzickým aliasům je nepřípustné.
   Privátní strojová data, boot mapa a log kernelu zůstanou neveřejné,
   TTY/IS potřebují autorizovaný omezený diagnostický přístup. Ověřit
   oba payloady, fork/exec, odmítnutí zápisu a aktualizaci času.
   Falešný nenulový ukazatel ani vypnutí assertion v libc není oprava.
2. Nahradit omezený boot dispatch pro VM/RS (`boot_copy.c`) produkčním
   plánováním, IPC a přechody VM rootů/oprávnění. Ověřit granty,
   notifikace, přerušení, časovače, inicializaci služeb, mapování
   paměti, exec/fork. Skutečné TTY připojit po dokončení DEVIO,
   mapování konzole a IRQ; započítat jeho obraz do plánu loaderu
   a ověřit kapacitu rezervy.
3. Doplnit nativní signal frame a `__sigreturn` mezi libc, kernelem
   a PM, včetně obnovy registrů, zásobníku, masky, FPU a odmítání
   neplatného kontextu. Dokončit závislosti init/getty a shellu,
   ověřit celý životní cyklus procesu a produkční link.
4. Dokončit skutečný kernel, linker, toolchain a instalaci služeb
   v jednotném `build.sh`/NBMake. Ochranné AMD64 brány odstranit až
   po funkčním sestavení celku. Zachovat oddělené objektové a
   instalační adresáře a IPC ABI (i386 vždy 56 B).
5. QEMU UEFI: oba profily do přihlašovací konzole a interaktivního
   shellu. Vytvořit instalační ISO/IMG, čistě nainstalovat na prázdný
   virtuální SATA disk, odpojit instalační médium a restartovat z disku.
   Ověřit autentizaci, příkazy, signály, procesy/VM, soubory/disk, čas a
   TTY. Poté i386 regresní build/boot/instalace a jeden koordinovaný
   běh plného CI. Zaznamenat nástroje, firmware, sériové logy,
   kontrolní součty, návratové kódy a zbývající chyby.

Kritéria dokončení zatím nejsou splněna. Tato dokumentace i draft PR
jsou bodem pro pokračování, nikoli podkladem pro povýšení AMD64 na stable.

## Evidence běžného předání vstupu

TTY připraví dávku vstupu před stávající kopií prostřednictvím grantu.
Frontu posune pouze po úspěšném předání. Při chybě kopie zachová
nepředaný vstup a vrátí chybu (nebo skutečný počet bajtů z dřívějších
úspěšných dávek). Hranice kanonického řádku, EOF a krátká čtení v
nekanonickém režimu si zachovávají chování. Cesta grantu, endpoint,
oprávnění a validace zůstávají beze změny.

Test produkčního sestavení kompiluje skutečnou vstupní funkci pro oba
profily IPC a ověřuje běžné řádky, přechod konce kruhové fronty,
dočasně nedostupné předání, částečné předání s opakováním, EOF a krátké
nekanonické čtení. Lokální rozhraní kopie/odpovědi netestuje kernelové
granty, fyzickou konzoli ani přihlášení v hostovaném systému. Dokončení
běžného nativního přenosu VFS/TTY zůstává samostatnou podmínkou kvalifikace.
Lokální běžné testy a testy s UBSan prošly pro IPC56 a IPC120; stejný
test s původní funkcí selhal při nedostupném předání. Upravený zdroj
TTY se přeložil i jako ELF32 bez spuštění CI i386.
