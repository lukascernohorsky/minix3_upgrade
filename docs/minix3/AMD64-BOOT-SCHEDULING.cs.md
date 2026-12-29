# AMD64: produkční plánování startu a SEF (28. 12. 2026)

Navazuje na draft PR #552 a [kernelové informační stránky](AMD64-KERNINFO-BOOTSTRAP.cs.md).
Jde o omezenou nativní UP inicializaci, nikoliv hotový AMD64 systém.

## Produkční změny

* Nativní návrat do CPL3 používá společné plánovací fronty MINIXu.
  Vyčerpané kvantum preemptibilního procesu vede k přesunu na konec fronty,
  předčasná preempce se zbývajícím kvantem na její začátek. Při prázdných
  frontách BSP čeká na IRQ0 v kernelovém adresním prostoru. Návrat ověřuje
  přesný připnutý root, vlastníka práv, rámec, RX kód a RW/NX zásobník.
* Kalibrace TSC vychází z měření skutečného PIT kanálu 2 před spuštěním IRQ0.
  Měření odděluje uživatelský, systémový, kernelový a idle čas; pouze proces
  spotřebovává vlastní kvantum. Publikují se skutečné informace CPU a
  vypočtené tiky. Čas vstupu do společné fronty patří zařazovanému procesu.
* Ukládá a obnovuje se základní x87/SSE stav a FS/GS báze. Kernel zůstává
  bez SIMD instrukcí v C, XSAVE/AVX a FSGSBASE jsou do dokončení jejich ABI
  vypnuté. Obecné TLS, signály a výjimky ještě nejsou dokončené.
* RS používá skutečné společné plánování a uvolnění práv bootovacích služeb.
  Kontroly call masky, vlastnictví statických práv, rootu a nezávislých
  příznaků NO_PRIV/NO_QUANTUM zůstávají. INIT plánuje SCHED na žádost PM;
  nejde o plánovač nahrazující mikrojádro.
* Společné SEND, SENDREC, SENDNB, RECEIVE, NOTIFY a SENDA mohou využít
  ověřené bootovací rooty a buffery. Zprávu lze zařadit službě, která má
  přidělená práva, ale stále je blokována; kopírování její paměti
  tím povoleno není. Scoped kopie do blokovaného či preemptovaného procesu
  jej neuvolní ani nezmění aktuální proces. Přímý safecopy používá standardní
  ověření grantu, přesné endpointy, délku a stránkové kopie. Nepřímé granty a obecná podpora magic/soft-fault
  zůstávají nepodporované do dokončení VM. Omezený kandidát běžného čtení
  souboru popisuje [AMD64-EXEC-STAGE.cs.md](AMD64-EXEC-STAGE.cs.md).
* Kvalifikační kernel registruje reálné handlery SCHEDCTL, SCHEDULE, SETALARM,
  SAFECOPYFROM/TO a VIRCOPY i skutečné knihovní časovače a memmove. Nový
  volitelný SEF test vyžaduje kopii skutečné grantované tabulky RS do VM,
  autentické asynchronní RS_INIT od VM akceptované společným IPC a
  naplánování/uvolnění PM ze strany RS. Neprokazuje, že RS zprávu již
  zpracoval nebo že všechny služby dokončily SEF.

## Ověření

Přesné příkazy pro oba oddělené IPC profily 56 a 120 včetně reálného NBMake
jsou v [anglické dokumentaci](AMD64-BOOT-SCHEDULING.md). Hostitelská regrese
spouští skutečné handlery SCHEDCTL, SCHEDULE a PRIVCTL, fronty, účtování
kvanta, odmítnutí nepovoleného volání a nezávislost blokovacích příznaků.
Jediný substituovaný hardware je kalibrace PIT s deterministickou frekvencí;
neočekávané přístupy do paměti a panika vyvolají trap. Režim build-only
neznamená boot v QEMU. Deset hostem linkovaných produkčních statických
ELF64 služeb se nerovná úplnému cílovému systému; TTY a INIT v tomto
scénáři ještě nejsou produkční.

## Lokální výsledky

| Kontrola | Payload 56 | Payload 120 |
| --- | --- | --- |
| Skutečné kernelové objekty + archiv NBMake | PASS | PASS |
| Hostitelská regrese plánování a kvanta | PASS | PASS |
| Root počáteční VM a veřejná stránka | PASS | PASS |
| Link EFI, VM a kvalifikačního kernelu | PASS | PASS |
| Link SEF scénáře s deseti službami | PASS | PASS |
| Běh QEMU/OVMF | neprovedeno | neprovedeno |

Z 48 nevyřešených importů reálného relokačního kernelu archiv NBMake
uzavřel 19; zbývá 29. i386 kontrola sdíleného buildu prošla (makecontext,
DDEKit, archiv a propagace chyb, unikátní objekty libc); upravený společný
`proc.c` se zkompiloval jako ELF32 s cílovými hlavičkami a testy VM také
kompilují skutečné i386 fork/VMCTL. i386 guest spuštěn nebyl. V lokálním
prostředí není QEMU/OVMF. Bez nových závislostí na Pythonu.

## Další závislosti

1. Spustit QEMU/OVMF s `AMD64_TRANSFER_SEF_CHECK=yes` bez build-only;
   vyžadovat marker `NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK`.
2. Dokončit obecnou životnost adresních prostorů, page faulty, signály,
   výjimky, TTY IRQ a zařízení a skutečnou inicializaci RS/VM/PM/VFS.
3. Uzavřít zbylé importy produkčního kernelu a nativní NetBSD userland
   sjednoceným build.sh/bmake; ochrana proti nekvalifikovanému full linku
   zůstává.
4. UEFI login/shell, ISO/IMG, instalace na prázdný SATA disk, restart,
   funkční testy a plná regrese i386. Plné CI nebylo ručně spuštěno.
