# MINIX AMD64 – uzavření linkování kernelu (28. 12. 2026)

## Volitelný kořen s programem login nad #593 (28. 12. 2026)

Na Debianu 13 vzniklo pomocí GCC 14.2 a GNU ld 2.44 devět statických
MINIX ET_EXEC pro každý profil (i386 IPC56, AMD64 IPC56 a IPC120).
Jde o hostitelský model. Zbývá MINIX Clang, boot a skutečná systémová
volání. [Nový manifest](../../releasetools/x86-login-objects.manifest)
pokrývá rcorder (2), login (3), sleep (1), sysenv (1), expr (1), stty (6)
a 67 dalších knihovních objektů včetně resolveru a skupin libc, login
a sockaddr_snprintf z libutil a floor z libm. NBMake generuje copyrightstr.c
a expr.c. Sestavení sdílí shell, libcrypt, CSU a podporu překladače.
Před odstraněním nepoužitých sekcí zbývá u všech šesti aplikací pouze
symbol linkeru _end. Finální testy kontrolují vstup, konstruktory,
destruktory, importy, NX, W^X, IPC a příslušné funkce libc. Loader ověřil
všech 18 instalačních ELF64.

| Dvanáct skutečných obrazů včetně 352 stránek tabulek | IPC56 | IPC120 |
|---|---:|---:|
| Původní varianta se shellem (1605632 bajtů) | 2765 | 2887 |
| Varianta s login (2400256 bajtů) | 2944 | 3065 |
| Zbývá z 3072 stránek s login | 128 | 7 |

Volitelná varianta optimalizuje velikost (-Oz), odstraňuje nepoužité
sekce a pro C na AMD64 vynechává asynchronní tabulky pro rozvinutí
zásobníku. Omezuje to trasování. Po každé integraci včetně změn VM
přepočítejte stránky. IPC120 má rezervu jen 28 KiB. Výchozích 524288
bajtů zůstává. Pátý argument tvůrce MFS vybírá nový obraz s 586 bloky,
z toho 16 volnými. Kontrola prochází strom, ověřuje práva, vlastníky,
čísla zařízení a shodu obsahu souborů. Výpis je v session/manifest.cksum.

Použijte nové cesty a NBMAKE a SDK podle postupu níže. HASHFILE je
absolutní cesta k soukromému souboru s jediným čerstvým testovacím
otiskem bcrypt $2a$ s cenou 12–14. Dodržte limit 32 znaků pro getpass.
Soubor, obrazy a memory.elf uchovávejte neveřejně. Mezi vstupy patří
i sůl. nbpwd_mkdb -L -p -V 1 vytvoří obě databáze v dočasném adresáři.
Všechna zděděná hesla jsou zamčená. Test ověřuje root, účet bootqa podle
jména i UID a skrytí hesla ve veřejné databázi.

```sh
set -eu
umask 077
for p in 56 120; do
    X86_IPC_PAYLOAD=$p X86_VM_BOOT_EXPORT_DIR="$PWD/base-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
done
X86_LOGIN_ROOT=yes X86_LOGIN_HASH_FILE="$HASHFILE" \
  sh releasetools/test_x86_shell_matrix.sh "$NBMAKE" \
  /tmp/minix-sdk56 /tmp/minix-sdk120 base-56/mfs.elf base-120/mfs.elf session
for p in 56 120; do
    d="$PWD/session/amd64-$p"
    X86_IPC_PAYLOAD=$p X86_TTY_LINK=yes X86_LOGIN_HASH_FILE="$HASHFILE" \
      X86_QUALIFICATION_USERLAND="$d/install" X86_VM_BOOT_EXPORT_DIR="$PWD/login-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
    cmp "$d/imgrd.mfs" "login-$p/imgrd.mfs"
done
```

### Závislosti a mezery při startu

1. INIT potřebuje fork, řídicí /dev/console a exec sh /etc/rc autoboot.
   rc načítá rc.subr a rc.conf s výchozími hodnotami a vyžaduje rc_configured.
   rc_real_work předává data rourou do rc_postprocess. Potřebuje signály,
   čekání, přesměrování a /var/run/rc.log. stty nastaví status a sleep
   běží na pozadí. Pro časová razítka chybí date. Při absenci ps a sysctl
   skript použije $$ a nulu. rcorder -s nostart řadí /etc/rc.d/*.
   Instalován je jen minixrc. BEFORE DISKS může vyvolat varování.
2. load_rc_config a run_rc_command spustí sh /etc/rc.minix start.
   Selhání volá stop_boot. sysenv načítá parametry a expr vyhodnocuje
   volby. Pro běžný start zbývá zajistit minix-service s RS, readclock.drv
   a readclock nebo date, fsck -x /, mount -a s fstab, printroot, rm
   a devmand. Zápis do utmp a utmpx je povinný. Bez skip_boot_config=1
   upravuje RS služby rs/vm/pm/sched/vfs/ds/tty/memory/mib/pfs/init
   a kořenovou službu pomocí mtab, cat, grep a cut.
3. Podle konfigurace chybí rc.ramdisk pro bootramdisk nebo umount
   a ramdisk pro uvolnění disku, random a urandom, dd, wc a rc.cd pro CD,
   mv pro úpravu fstab v EFI, is pro ladicí klávesy, loadkeys pro mapu
   klávesnice, intr pro jednoho uživatele a cp pro /dev/ram.
4. ttys povoluje console a ttyc1–3. TTY a VFS musí podporovat řídicí
   terminály, termios a /dev/tty. getty default používá gettytab
   a /usr/bin/login -p (04555 root). Před přechodem do shellu bootqa
   (-sh, UID/GID 1001, /home/bootqa s právy 0700) jsou potřeba soubory
   NSS, group, shells, spwd.db, crypt, initgroups, setgid a setuid.
   Evidence přihlášení používá /var/run a /var/log. Issue, MOTD a pošta
   jsou volitelné.

### Dosud neověřený běh v QEMU

Použijte jeden CPU a -accel tcg -d exec,nochain -D qemu.exec. Spusťte
`sh releasetools/check_amd64_login_qemu.sh "$d" "$trace" "$phase" qemu.exec`
zvlášť nad záznamy do fáze rc (15 událostí), console (20) a login (33).
Důvěryhodný pozorovatel musí poskytovat dokončené operace ve formátu
test_amd64_login_trace.sh včetně předka rc přes subshelly, globálního
pořadí exec, úspěšných ukončení, velikostí čtení a efektivních oprávnění.
Po přihlášení pošlete novou šestimístnou výzvu a vyžadujte výpočet
součtu s 17. Heslo nezaznamenávejte. Kontrola navíc vyžaduje odpovídající
pořadí adres bloků CPL3 podle ELF. Proběhly pouze testy parseru.
Zbývá důvěryhodný pozorovatel, funkční fork/exec a skutečný záznam.

## Volitelný shell a kořenový systém, 28. 12. 2026

Základem je #587. Hostitelské GCC a GNU binutils na Debianu sestavily ze
zdrojů MINIXu s nainstalovanými hlavičkami statické ET_EXEC pro init, sh a getty.
Ve všech třech variantách jsou bez silných importů a bez INTERP a DYNAMIC.
Kontroly zahrnují pole konstruktorů CSU, vstup shellu a práva segmentů.
Samostatné ověření pomocí MINIX Clang zůstává nutné. Běh v hostovaném
MINIXu zatím nebyl ověřen.

| Profil | sh se symboly | instalovaný sh | MFS v bajtech | 10 služeb + 2 testovací obrazy, stránky / 3072 |
|---|---:|---:|---:|---:|
| AMD64 IPC56 | 705144 | 599448 | 1605632 | 2893 |
| AMD64 IPC120 | 705144 | 599448 | 1605632 | 3005 |
| i386 IPC56 | 901392 | — | — | — |

NBMake sestaví nbm4, nbyacc, nblex, nbperf a nbtic. Shell využívá 31
objektů a devět generovaných souborů. Libedit a shell používají profil
kompilátoru z testu INIT. V režimu AMD64 se po úvodní kontrole importů
optimalizují knihovny, getty a shell na velikost.
[Seznam objektů](../../releasetools/x86-shell-objects.manifest) zahrnuje
libl (2), libedit (25), terminfo (9) a 52 dalších objektů libc.
Výstup obsahuje seznamy členů archivů a mapu sh.map. Shell nepotřebuje
symboly curses ani samostatné libsys. Volání MINIXu využívají IPC z libc.
Archivy i386 obsahují rutiny compiler-rt. Stávající setpgid podporuje
jen omezený případ odpovídající setsid.

```sh
# NBMAKE and SDKs as in the header setup below. Use new output paths.
set -eu
for p in 56 120; do
    X86_IPC_PAYLOAD=$p X86_VM_BOOT_EXPORT_DIR="$PWD/base-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
done
sh releasetools/test_x86_shell_matrix.sh "$NBMAKE" \
  /tmp/minix-sdk56 /tmp/minix-sdk120 base-56/mfs.elf base-120/mfs.elf root-check
for p in 56 120; do
    d="$PWD/root-check/amd64-$p"
    X86_IPC_PAYLOAD=$p X86_QUALIFICATION_USERLAND="$d/install" \
      X86_VM_BOOT_EXPORT_DIR="$PWD/expanded-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
    sh releasetools/check_amd64_embedded_mfs.sh "expanded-$p/memory.elf" "$d/imgrd.mfs"
done
```

Původní MFS má nadále 524288 bajtů. Čtvrtý argument skriptu pro tvorbu
obrazu vybírá instalační adresář. Pro každý profil použijte odpovídající
službu MFS. Samotné ELF nemají nezávislou značku IPC. Instalační kopie
jsou bez symbolů, kontrolují se programové hlavičky a mapované bajty
kromě údajů o tabulce sekcí. Původní ELF slouží ke kontrole adres.
Větší MFS má 64 inodů, bloky 4 KiB, jednoduché nepřímé adresování
a 16 volných bloků. Limit generátoru je 16 MiB. Loader přijal všech šest
instalačních souborů se zkušebním zásobníkem 64 KiB. Před integrací do
firmwaru přepočítejte paměť se skutečnými TTY a INIT. Test nedokládá
boot dvanácti služeb.

Kořen zahrnuje konzolová zařízení, ttys, gettytab, rc, rc.subr, rc.conf,
výchozí konfiguraci, rc.minix a rc.d/minixrc. Chybí mimo jiné rcorder,
úplná sada skriptů a utilit, login a databáze účtů.
Po zprovoznění fork a exec lze použít
`sh releasetools/check_amd64_shell_trace.sh USERLAND_DIRECTORY OBSERVER_TRACE`.
Důvěryhodný pozorovatel na hostiteli musí dodat filtrovaný záznam s úvodem
`QEMU amd64` a poli pořadí, PID, rostoucí generace exec, událost a dva
argumenty. exec-commit označuje dokončenou výměnu obrazu (cesta, PID rodiče),
user-pc vykonanou instrukci (malá hexadecimální adresa bez předpony, CPL)
a read-done/write-done dokončený návrat VFS (rozlišená cesta, kladný počet
bajtů). Sledujte vstup a main shellu, čtení rc následované parsecmd,
pak vstup a main getty, zápis a čtení konzole. Pozorovatel dosud chybí.
Jednotkové testy používají umělé záznamy. Kontrola neověřuje původ
záznamu ani úspěšné dokončení rc.

## Předchozí kontrola kernelu

Výchozí stav: rozpracovaný PR #552, commit
`8f207eca82846c97ab624d03c3cf0a0e96e8d09b`.
Jde o skutečný mezník sestavení kernelu, nikoli o hotovou instalační distribuci.

## Provedené změny

* Standardní start kernelu nyní používá skutečnou inicializaci paměťové mapy,
  systémových volání, IRQ, časovače, CPU a FPU před vstupem do plánovače.
  Testovací EFI cesta ji již nenahrazuje.
* Doplněny nativní funkce pro FXSAVE64, diagnostiku, čekání na přerušení,
  reset/zastavení CPU, sběr vzorků TSC, informační stránku kernelu,
  ukončení pevně přiděleného kořene adresního prostoru a kontrolované
  nulování fyzických stránek VM bez trvalého zapisovatelného aliasu.
* Nativní návrat ze signálu zachovává SysV red zone, kontroluje stav registrů,
  segmenty, příznaky, TLS a MXCSR. Přidána skutečná libc trampolína
  `__sigreturn` a testy obnovy kontextu včetně odmítnutí chybných vstupů.
  Trasování jednotlivých instrukcí/systémových volání není zatím kvalifikováno.
* Bmake skládá všechny produkční objekty kernelu přímo do high-half ELF64
  bez CRT, userland knihoven, ignorování neurčených symbolů či odstraňování
  nepoužitých sekcí při finálním linku. Zůstává oddělený zákaz vydání celého
  AMD64 systému přes build.sh, dokud nebude ověřen zbytek systému.

## Ověřené výsledky

| Kontrola | IPC 56/64 B | IPC 120/128 B |
|---|---|---|
| Původní neuzavřené symboly | 29 | 29 |
| Po opravách, před finálním linkem | 2 značky linkeru | 2 značky linkeru |
| Po finálním linku skutečného kernelu | 0 | 0 |
| Produkční bmake kernel | PASS | PASS |
| Hostitelské testy plánovače, metadat a kontextu | PASS | PASS |
| Sestavení EFI testu, kernelu a VM, bez spuštění | PASS | PASS |

Obě značky (`usermapped_end`, `usermapped_nonglo_start`) poskytuje
existující linkerový skript. Bmake vytvořil nativní ELF64 kernel bez
testovacích hooků. ELF má tři segmenty RX/R/RW, bez dynamického interpretu.
Na i386 prošla kontrola grafu sestavení a kompilace skutečných upravených
jednotek proc, main, debug, clear, memset a trace. Nativní libc C/assembler
pro signal return prošly kompilací i relokovatelným linkem. Rozšíření linku
init v etapách 1–2 prošlo; etapa 3 a getty vyžadují skutečné NetBSD yacc/lex,
které v tomto prostředí nejsou k dispozici.

Přesné reprodukční příkazy jsou v [anglickém dokumentu](AMD64-NATIVE-LINK-CLOSURE.md).
Příkazy používají oddělené SDK a výstupy pro obě velikosti IPC, bez nových
Python závislostí.

## Další postup

V lokálním prostředí není QEMU/OVMF, takže úspěšný boot až k loginu ani
instalaci nelze prohlásit. Cílené CI pro 10 skutečných boot služeb s kontrolou
VM SEF a RS je mezník, nikoli přihlašovací konzole (TTY/INIT jsou v tomto testu
stále kvalifikační náhrady). Následuje vyhodnocení série UEFI, dokončení
obsluhy IRQ/portů/mapování TTY, běžného životního cyklu adresních prostorů
VM včetně fork/exec/page fault, libc ucontext a linku init/getty/shellu.
Teprve potom vytvořit ISO/IMG, provést čistou SATA instalaci, restart,
ověřit přihlášení a spustit kompletní regresi i386. Master a stable se nemění.

První cílený CI běh 52297914246 skončil při přísném linkování kvůli
chybějící sekci `.note.GNU-stack` v převzatém assembleru strncmp.
Opraveno u všech osmi převzatých řetězcových rutin; kontrola linkeru nebyla
potlačena. Po opravě znovu lokálně prošly obě varianty produkčního bmake
kernelu a test IPC56 včetně kontextu.

Druhý cílený běh [52298690013](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52298690013)
(job 161739836507) prošel přísným produkčním bmake linkem, sestavením
deseti kandidátů služeb a EFI předáním při 512 MiB i 6144 MiB RAM. VM
kvalifikační obraz dosáhl CPL3, funkčního časovače a skutečné informační
stránky kernelu. Potom selhal na kontrole 10: nativní kontrola dosud
nepřijatého kořene RS odmítne i neblokující IPC k RS (ENOTSUP), ale
starý test očekával výsledek společného IPC ENOTREADY. Test nyní
odděleně vyžaduje ENOTSUP před přijetím kořene, EINVAL pro ANY a
ENOTREADY po přijetí kořene před výměnou zpráv s RS. Kontroly kořenů
ani produkčního IPC nebyly vypnuty. Běh nedosáhl reálného VM/RS SEF
testu ani přihlašovací konzole.

Dříve selhávající hostitelský integrační test
`test_x86_native_kernel_vm_root.sh` nyní prošel pro oba SDK, včetně
RO/NX veřejného aliasu, odmítnutí nepřípustného mapování, životního
cyklu VMCTL a kompilace ELF32 SYS_FORK/VMCTL. SMP není kvalifikováno.
Upravený firmware test se sestavil a slinkoval s oběma SDK; jeho běh
je nutno znovu kvalifikovat.


### Úspěšný mezník QEMU UEFI

[Běh 52299449375](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52299449375),
job 161742383282, commit `63ff9d7ac3b2fe029e3c27bd4d7a6cea98514a25`
(IPC56, Ubuntu 24.04, QEMU q35/TCG, OVMF, jedno virtuální CPU): **PASS**.
Produkční bmake link kernelu prošel. Samostatný firmware test prošel
předáním řízení při 512 MiB a 6144 MiB, VM/RS testem, PIT/SYS_TIMES,
kontrolou dvanácti různých kořenů adresních prostorů a oběma očekávanými
odmítnutími neplatného/chybějícího obrazu. V pokusu s deseti skutečnými
obrazy při 512 MiB běžely skutečné VM a RS v CPL3. Kernel ověřil
nastavení kvanta a předání oprávnění PM od RS, kopii grantu z RS do VM
a úspěšné přijetí asynchronní odpovědi VM SEF. Poslední sériový marker:
`NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK`.

Test v tomto mezníku končí. Nepotvrzuje dokončenou inicializaci PM/VFS
ani přihlášení. TTY a INIT jsou ještě kvalifikační obrazy. IPC120
má lokální ověření sestavení a hostitelské regrese, nikoli tento běh
QEMU. Následuje rozšíření kontroly skutečných služeb za uvolnění PM,
produkční IRQ/port I/O, životní cyklus VM a nahrazení zbývajících dvou
maket, potom login, shell, ISO/IMG a SATA instalace. Plné CI ani
odstranění brány vydání zatím není odůvodněno.

### Pokračování produkční inicializace

Počáteční kořen VM vlastní kernel, nejde o zapisovatelnou privátní
tabulku VM. Vlastní libc `brk()` VM nyní skutečně alokuje haldu přes
existující rozhraní MAP_SELF/UNMAP_SELF určené výlučně VM. Nuluje nové
stránky, eviduje jejich fyzické vlastníky, při neúplném růstu provede
rollback a při zmenšení odpojí mapování před vrácením rámců alokátoru.
Počáteční halda má limit 64 MiB a je oddělena od stávající 100MiB oblasti
slab mapování. Kernel stále odmítá kolize i rámce mimo mapu volné RAM.
Implementace i386 se nemění.

PM předává chybu převzetí plánování INIT místo úspěšné odpovědi SEF.
VFS kontroluje úplnost tabulky bootovacích procesů (slot, endpoint, PID,
duplicity, počet) i odeslání synchronizační odpovědi. RS ověřuje
odpovídající službu a její stav a odečítá čekající inicializaci až po
úspěšném potvrzení (VM má nadále asynchronní odpověď).

Lokálně prošel hostitelský link produkčních ELF64 služeb včetně TTY pro
IPC56 a IPC120. Plán deseti služeb a dvou maket potřebuje 2578 a 2692
stránek, vejde se do rezervy 3072. Všechny změněné společné jednotky
PM, RS, VFS a VM se zkompilovaly s připravenými hlavičkami i386.
Nejde o ověření startu i386.

Volitelný režim `AMD64_TRANSFER_INIT_CHECK=yes` vyžaduje SEF kontrolu
i všech deset skutečných obrazů. Sleduje kernelové doručení všech
zpráv PM→VFS včetně konce tabulky a potvrzení OK zpět do PM.
Neúspěšná volání vypisují endpoint, operaci a stav. CI používá prefix
větve `tests/amd64-efi-transfer-real-rs-pm-vfs-full-images-ten-sef-init-`.
Nový marker musí vzniknout reálným během; samotný build nestačí.
Test ještě používá makety TTY a INIT a končí před další inicializací
VFS; nejde o login, shell ani instalátor.

Zbývá nativní halda a anonymní mapování ostatních služeb včetně
chráněných zásobníků vláken, širší životní cyklus VM a pagefaulty,
hardware IRQ/port I/O TTY a produkční start INIT/userlandu.
Brána vydání zůstává uzavřená do úspěšných runtime a instalačních testů.

Samostatná hostitelská regrese produkčního správce haldy VM prošla pro
obě konfigurace IPC. Adaptér hostitelského syscallu mapuje skutečné
zapisovatelné testovací stránky a vnáší chyby alokace/mapování. Test
ověřuje nulování, zachování stávajících dat, rollback, zmenšení a
opětovné použití. Nenahrazuje běh kernelu a firmwaru.

```sh
sh releasetools/test_x86_native_vm_heap.sh /tmp/minix-sdk56
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_vm_heap.sh /tmp/minix-sdk120
```

Také rozšířené firmware-test kernely byly sestaveny a slinkovány pro
obě velikosti payloadu s `AMD64_TRANSFER_BUILD_ONLY=yes`,
`AMD64_TRANSFER_SEF_CHECK=yes AMD64_TRANSFER_INIT_CHECK=yes` a deseti
reálnými ELF vstupy. Lokální QEMU/OVMF nejsou dostupné.

### Společný kandidát produkční inicializace

Navazující větev vychází z PR #552, commit
`886d150ab57b6fa14013c3d6d7d7fd154934573a` a zachovává nový skutečný
řadič haldy VM, kontroly inicializace PM/RS/VFS a produkční link jádra.
Běh firmware [52303368834](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52303368834)
(#62) dosáhl reálného SEF VM/RS, ale nedokončil potvrzení tabulky PM/VFS.
Deset skutečných obrazů stále používalo testovací náhradu TTY; předchozí
běh druhé vývojové větve ukázal potřebu skutečného obrazu.

Přenesen je dříve ověřený předávací parametr sériové konzole EFI,
omezený skutečný TLB cyklus pro vlastní adresní prostor počáteční VM
a diagnostika paniky nativních služeb. Volitelný test 11 skutečných
obrazů nyní používá skutečný ELF TTY a ponechává požadované kontroly
SEF/PM/VFS. Neumožňuje neověřené I/O, IRQ, kopírování mezi procesy či
IPC operace. Při chybě zachová omezený konec sériového výstupu služeb.

Lokálně prošel skutečný link produkčního kernelu přes NBMake i test
haldy VM pro IPC56 a IPC120. V obou profilech se slinkovalo 11 skutečných
statických obrazů služeb. Plány loaderu využívají 2624 a 2746 z 3072
stránek včetně 352 stránek tabulek služeb. EFI i oddělené firmware
testovací jádro s jedenácti obrazy prošly sestavením. Prošel také
manifest závislostí produkčních služeb a jádra i386.
Nejde dosud o úspěšný boot ani instalaci; synchronizace PM/VFS,
start MEMORY, hardware TTY a skutečný INIT mají samostatné runtime brány.

### Soukromá počáteční halda systémových služeb

Firmware CI [#63](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52306941703)
ověřilo skutečné potvrzení tabulky PM/VFS. Současně odhalilo příčinu
dalšího blokátoru: VM sestavovalo počáteční nativní adresní prostory
z ELF bez původních regionů využívaných běžným `brk()`. MFS tak
nemohla alokovat počáteční pole vyrovnávací paměti.

Nativní loader neaktivního obrazu nyní zaznamená přesný konec posledního
zapisovatelného ELF segmentu a pro počáteční systémové služby předem
skutečně alokuje soukromou RW/NX rezervu 256 KiB. Stránky jsou nulované,
ověřené a dočasné mapování je odstraněno před běžným přijetím adresního
prostoru. Selhání alokace nedokončený obraz vrátí zpět. VM umožní změnit
logický break pouze v hranicích této rezervy u odpovídajícího ověřeného
bootovacího adresního prostoru. Stránky zůstávají vlastní službě do jejího
ukončení; nejde o obecný allocator aktivních adresních prostorů, demand
paging ani mmap. Počáteční VM má vlastní samostatnou dynamickou haldu;
i386 zůstává beze změny.

Oba IPC profily prošly skutečnými hostitelskými testy loaderu včetně
oprávnění stránek, nulování, nedostatečné kapacity a rollbacku. Prošly
také oba produkční kernely, 11 obrazů služeb a firmware build. Nový
runtime scénář kromě PM/VFS vyžaduje skutečnou odpověď VM_BRK službě MFS,
její úspěšnou čerstvou SEF inicializaci a potvrzení RS. Úspěch tohoto
běhu je nutné ověřit; plný boot, MEMORY, hardware TTY a kompletní
životní cyklus procesů zatím nejsou kvalifikovány.

### Serializované vyčištění vlastních odkazů IPC při bootu

Firmware CI [#64](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52310305354)
ověřilo skutečnou alokaci MFS, její SEF odpověď a potvrzení RS současně
s PM/VFS. MEMORY stále selhávala při vlastním IPC resetu použitém
startem chardriver. Původní nativní dispatcher neuchovával po potřebnou
dobu registrované asynchronní tabulky pro společnou funkci zrušení.

Nativní adaptér předem ověří živé záznamy oprávnění a známé čekající
registrované asynchronní tabulky při resetu vlastních IPC odkazů
přijaté systémové služby. Uchová pouze ověřené záznamy po dobu
serializovaného společného handleru a poté dočasný rozsah zruší.
Původní masky volání, pravidla rušení jednotlivých zpráv a ověření
vlastnictví adresních prostorů nadále platí. Neumožňuje libovolné
kopírování mezi procesy ani obecné stavové požadavky. Oba nativní
kernely i rozšířený firmware test se sestavily pro oba IPC profily.
Runtime ověření vyžaduje skutečný úspěšný reset MEMORY, její čerstvou
SEF odpověď a potvrzení RS při zachování PM/VFS/MFS. Hardware TTY a
obecný životní cyklus VM/IPC zatím nejsou kvalifikovány.

### Kvalifikace kořenového souborového systému

Firmware CI #72 (kandidát s PR #575) přijalo všech dvanáct skutečných
bootovacích obrazů, spustilo nativní INIT a ověřilo odpovědi UID 0 a PID 1.
Prošly také dřívější kontroly TTY přerušení a stavové tabulky MEMORY.
Nejde ještě o test přihlášení ani instalace.

Rozšířené CI #73 (PR #576) používá deterministický kvalifikační MFS
ramdisk s ověřeným znakovým zařízením konzole. Běhová kontrola vyžaduje
skutečný požadavek READSUPER pro kořen, odpověď s adresářovým inode,
vyhledání konzolového zařízení v MFS a úspěšnou odpověď VFS procesu INIT.
CI #73 se zastavilo před připojením: anonymní mmap VFS vracelo úspěch
pro líně alokované oblasti a následné brk narazilo na pevný limit haldy.

Nový kandidát nativního VFS používá reálně alokované soukromé anonymní
oblasti a samostatné omezené rozšíření haldy. Jádro kontroluje změny
vůči přesnému neaktivnímu adresnímu prostoru VFS, zatímco VFS čeká na VM.
Fyzické stránky vlastní stávající alokátor VM. Ochranné stránky zůstávají
rezervované a nemapované; před uvolněním stránek se mapování odstraní.
Zatím jde o omezenou podporu počátečního VFS, nikoliv obecné stránkování,
fork/exec nebo životní cyklus všech procesů. Připojení kořene potvrdí
teprve úspěšný nový QEMU test.

CI #74 skončilo v hostitelském testu linkování ještě před spuštěním
hostovaného systému. CI #75 (PR #578) přijalo všech dvanáct skutečných
obrazů a dosáhlo dřívější kontroly identity INIT, avšak skutečný alokátor
libc služeb MFS a DS odmítl neúspěšné anonymní mmap. Nový kandidát
používá stejný nezávisle omezený mechanismus anonymních oblastí
a rozšíření haldy pro počáteční VFS, DS, MFS a PFS. Každá služba má
vlastní adresní prostor i evidenci haldy; nové soukromé rámce se nesdílejí.
Podporuje také stávající požadavek MAP_ANON|MAP_PREALLOC blokové cache
MFS. Pouze VFS může nahradit začátek existujícího zásobníku nepřístupnou
ochrannou stránkou. Kvalifikace nyní vyžaduje skutečné mapování MFS a DS,
původní READSUPER kořene a přístup INIT ke konzoli. Obecná výměna služeb,
fork/exec, stránkování na požádání, instalace na disk ani přihlášení
zatím nejsou kvalifikovány.

CI #76 (PR #579) ověřilo skutečné anonymní alokace MFS a DS,
inicializaci MFS, devět pracovních vláken VFS a ochranné mapování
zásobníku. Poté byl MFS doručen skutečný požadavek READSUPER na kořen.
RS přešlo do běžné hlavní smyčky a požádalo o GET_MACHINE, který užší
bootovací dispečer dosud nepřijímal. Nový kandidát umožňuje stávající
čtecí volání společného jádra pro přijatou kořenovou systémovou službu,
ověřuje velikost výstupu a porovnává přenesenou strukturu se stavem
jádra. Test kořenového souborového systému vyžaduje skutečné úspěšné
odpovědi brk a mmap ochranné stránky VFS. Značka dynamického rozšíření
haldy vzniká pouze při skutečném překročení výchozí rezervy.
Odpověď READSUPER a přístup ke konzoli zůstávají povinné.

**Ověřený milník, 28. 12. 2026:** nativní firmware
[CI #77](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52337913834)
prošlo na commitu `73062f4eb80d02d030684677ed074eb6259692ae`.
Běh v QEMU UEFI AMD64 s 512 MiB používal 56bajtový payload IPC a všech
dvanáct skutečných bootovacích obrazů. VFS doručilo MFS kořenový
READSUPER a skutečná odpověď MFS byla úspěšná. INIT (PID 1, UID 0)
požádalo o přístup k /dev/console, MFS vyhledalo znakové zařízení
a VFS vrátilo úspěch. Nezávisle byly potvrzeny informace o stroji pro
RS, anonymní mapování DS/MFS i skutečné odpovědi brk a ochranného
mmap VFS. Je kvalifikován kořenový MFS z RAM disku a vyhledání
konzole, nikoliv úplná nativní release, instalace na fyzickém disku,
otevření/čtení/zápis konzole, následné fork/exec nebo přihlášení.
Experimentální 120bajtový payload IPC (128bajtová celková zpráva)
prošel stejným nativním testem kořene v QEMU také v
[CI #78](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52339189006)
na commitu `efc657b6447db733c4d63616eb2a50d0d2128354`. Oba profily
mají skutečné ověření kořenového MFS a vyhledání konzole.

Volitelný test po připojení kořene (`AMD64_TRANSFER_INIT_POSTROOT_CHECK=yes`,
s aktivní kvalifikací kořene) pokračuje skutečným INIT místo ukončení
při ACCESS. Ověřuje odpovědi PM na všechny výchozí registrace signálů
a SIG_SETMASK a odpovědi VFS při zavření deskriptorů 0, 1 a 2
(OK nebo EBADF, INIT zavírá i neotevřené deskriptory). Původní kontroly
kořene, služeb a přerušení zůstávají povinné. Test nenahrazuje ověření
otevření/čtení/zápisu konzole, fork/exec/wait, kompletní nainstalovaný
souborový systém ani přihlášení. Výsledek běhu QEMU je nutné ověřit zvlášť.

CI #79 potvrdilo všechny milníky kořenového MFS a vyhledání konzole,
výchozí masku signálů i odpovědi VFS při zavření deskriptorů 0–2.
Skutečné požadavky registrace signálů v PM však vrátily ENOTSUP
z bootovací obsluhy virtuálního kopírování. Kvalifikace po připojení
kořene tedy dosud neprošla. Další kandidát umožňuje pouze načtení
vstupu určeného skutečně doručeným požadavkem INIT na registraci
signálu, když INIT čeká na odpověď PM. Běžná oprávnění kernel call
zůstávají platná. Oprávnění po spotřebování či ukončení požadavku
zaniká; nejde o obecné kopírování mezi procesy, doručení/návrat
signálů ani úplné vytvoření procesu. Produkční jádro a firmware se
opět slinkovaly v obou IPC profilech; běh QEMU zbývá ověřit.

[CI #80](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52345012326)
prošlo skutečnou inicializací INIT po připojení kořene na commitu
`f7967661d526916de95ee815768556fcd8c9ebca` (56bajtový payload).
Ve skutečných odpovědích služeb bylo potvrzeno všech dvanáct výchozích
registrací signálů, maska a zavření standardních deskriptorů. Široký
profil je sestaven a slinkován, tato další běhová etapa pro něj dosud
nebyla kvalifikována.

Volitelný test `AMD64_TRANSFER_INIT_FORK_CHECK=yes` pokračuje k prvnímu
běžnému fork procesu INIT. Vyžaduje skutečné požadavky PM a VM, nový
odpovídající endpoint v jádře, odpověď VFS, správné PID pro rodiče,
nulovou odpověď pro potomka a následnou běžnou IPC zprávu potomka.
Samotný požadavek nestačí. Nejde dosud o kvalifikované vytvoření procesu,
exec shellu ani přihlášení. Předchozí testy INIT a kořene se nemění.

CI #81 znovu potvrdilo celou inicializaci signálů a deskriptorů po
připojení kořene, poté se ještě před prvním fork zastavilo na odpovědích
ENOTSUP skutečných volání SYS_VIRCOPY služby MIB. Další kandidát přijímá
jen vstupní a výstupní buffery skutečných výchozích požadavků INIT na
vytvoření obou uzlů sysctl a čtení securelevel. Platí standardní kontroly
oprávnění MIB a maska kernel call. Běžné omezené kopírování ověřuje obě
mapování a spotřebuje vstupní rozsah. Výchozí řetězec cesty lze číst
pouze od téhož žadatele v deklarované velikosti. Odpověď rozsah zruší;
obecné kopírování mezi procesy zůstává nepřístupné. Test fork nyní
vyžaduje také skutečné odpovědi na všechny tři sysctl požadavky.
Fork ani přihlášení dosud neprošly.

CI #82 znovu potvrdilo inicializaci po připojení kořene, ale MIB vrátilo
EPERM. Běžné ověření oprávnění MIB požádá synchronně PM před kopírováním
požadovaného uzlu. Předchozí rozsah požadavku byl chybně zrušen při této
vnořené odpovědi. Nový kandidát zachovává tentýž požadavek INIT pouze
při odpovídající odpovědi o PID 1 a efektivním UID 0; jiná či neúspěšná
odpověď jej zruší. Skutečný alokátor dynamických uzlů MIB využije již
existující omezenou privátní arénu bootovacích služeb s nezávislým
vlastnictvím stránek a kontrolou mapování. Obecný přístup mezi procesy
ani přepis bezpečnostní úrovně se nepovoluje; funkční fork zatím
nebyl potvrzen.

CI #83 stále selhalo při MIB. Testovací diagnostika CI #84 potvrdila, že
skutečná odpověď o oprávněních zachovala rozsah vstupu i výstupu a
96bajtový vstup se úspěšně zkopíroval. Před skutečným 96bajtovým výstupem
se však rozsah ztratil. Další kandidát jej zachovává také při odpovídajících
vnořených odpovědích VM alokátoru MIB. Omezené čtecí výchozí dotazy
použijí pouze výstupní buffer deklarovaný skutečným žadatelem. Běžné
kontroly uzlů a oprávnění v MIB platí nadále. Diagnostika uvádí pouze
identifikátory operací, příznaky rozsahu, délky a výsledky, nikoliv adresy
či obsah. Běh fork zatím nebyl potvrzen.

CI #85 potvrdilo skutečné vytvoření obou uzlů sysctl INIT a čtení
securelevel. Poprvé doručilo skutečný fork požadavek z PM do VM.
Dosavadní společná obsluha fork se zastavila na aserci, protože nativní
počáteční proces měl přijatý kořen stránkování, ale nikoli běžné záznamy
paměťových oblastí VM. Potomek nevznikl.

Další kandidát eviduje seřazené skutečné uživatelské stránky obrazu INIT
v AVL stromu oblastí VM. Sousední stránky se stejnými právy seskupuje,
jednotlivé fyzické reference zachovává. Původní vlastník bootovacích
stránek za ně nadále odpovídá; vrácení metadat je nesmí uvolnit.
Připnuté záznamy zachovávají zvlášť právo zápisu a spuštění, nepoužívají
společné COW ani stránkování na požádání a před spuštěním INIT se ověřují
proti všem skutečným mapováním jádra. Dokud není dokončeno přijímání
dynamických kořenů a životní cyklus stránek, fork připnutého kořene vrátí
ENOTSUP ještě před změnou slotů. Izolovaný test oblastí vyžaduje skutečný
inventář, předchozí kontroly MIB/kořene a skutečné odmítnutí VM/PM.
Původní test běžícího potomka zůstává samostatný a přísný. Jde o
předpoklad skutečného fork, nikoli jeho úspěšné dokončení.

### Integrované ověření dvanácti obrazů a userlandu

Kandidát shellu #590 je spojen s #591 (evidence oblastí INIT ověřená
firmwarovým CI #86). Skutečné aplikace se hostitelsky linkují pro i386
IPC56, AMD64 IPC56 i IPC120 bez silných importů; instalovaný shell má
599448 bajtů. Oba rozšířené MFS mají 1605632 bajtů a původní obraz
524288 bajtů nadále projde. ELF služby MEMORY se porovnává s jejím
vlastním vytvořeným MFS, nikoliv s obrazem z jiné binárky MFS.
Skutečný plán loaderu s TTY a INIT namísto obou testovacích obrazů
využívá 2765/3072 stránek v IPC56 a 2887/3072 v IPC120, včetně 352
stránek tabulek služeb. Rezerva se nezvyšuje.

Explicitní přípona testovací větve `fork-regions-shell-*` sestavuje a
ověřuje userland před linkováním skutečné MEMORY a zachovává dřívější
kontroly kořene, MIB a oblastí INIT. Jednotkové testy pozorovatele
odmítnou také neúspěšné načtení symbolů. Test nedokládá úspěšný fork,
exec, spuštění shellu, dokončení rc, I/O getty ani přihlášení; k tomu
je potřeba skutečný běh hostovaného MINIXu. Stabilní i386/master se nemění.

Firmware CI #87 dospělo ke skutečnému finálnímu linkování shellu na
Ubuntu, ale po hlášení GNU ld o spustitelném zásobníku neprošla přísná
kontrola segmentů. Statické linky init, sh a getty nyní explicitně
používají `-z noexecstack`. Každá výsledná binárka musí mít právě jeden
RW/NX GNU_STACK, žádný WX LOAD ani dynamický interpret/segment.
Lokální sestavení GNU ld 2.44 je bajtově totožné s předchozími devíti
binárkami (tři programy ve třech profilech), včetně obou instalačních
sad AMD64. Kontrola přijímá neaktivní NX testovací ELF a odmítá metadata
spustitelného zásobníku; nejde o důkaz běhu v guestu.

### Pokus o oddělený klon prvního fork

CI #88 potvrdilo skutečný rozšířený MFS, 158 stránek INIT v pěti
oblastech, přístup ke konzoli, signály a MIB, doručení skutečného fork
požadavku a jeho explicitní odmítnutí před změnou slotu potomka.
Další kandidát ověřuje nezávislé vytvoření neaktivního kořene pro tento
konkrétní požadavek. Stávající VM alokace a virtuální kopírování používá
jen pro čekajícího rodiče INIT během příslušné PM/VM transakce; jádro
ověřuje aktivní zapisovatelný cíl ve vlastnictví VM a běžnou masku volání.
Každá stránka potomka se musí lišit od všech rodičovských a již získaných
stránek potomka; dočasný zapisovatelný alias se odebere před namapováním
listu s původními právy. Při chybě se po odmapování uvolňují pouze vlastní
neaktivní stránky, nikoliv stránky rodiče. Pokus kořen ověří a uvolní,
poté vrátí ENOTSUP: ještě nevytváří ani neplánuje běžícího potomka.
Původní přísný test skutečného potomka zůstává samostatný; explicitní
test klonu vyžaduje shodný počet stránek s reálným inventářem VM.
Nejde o obecné oprávnění ke kopírování mezi procesy.

Lokální skutečné plány dvanácti obrazů s rozšířeným kořenem a kódem
klonu využijí 2771/3072 (IPC56) a 2893/3072 (IPC120) stránek.
Hypotetický široký plán jedenácti služeb s nepoužitým velkým testovacím
obrazem má 3073 stránek; tento obraz se v běhu dvanácti skutečných obrazů
nenahrává. Přísná kontrola platného plánu zůstává, rezerva se nemění a
kontroly původních testovacích konfigurací zůstávají. Lokální linkování
firmwaru, jádra a služeb prošlo; běh klonu v guestu se zatím neověřil.

CI #89 získalo skutečný výpis VM o ověření a uvolnění klonu všech 158
stránek INIT, poté očekávané explicitní odmítnutí fork. Samotné CI bylo
červené, protože kontrola záznamu považovala dva stejné inventární výpisy
za neplatné číslo. Nově vyžaduje v pořadí počáteční inventář, skutečný
požadavek fork, druhý shodný inventář, jediný shodný klon a jeho uvolnění
a následné explicitní odmítnutí. Skutečný záznam CI a devět odmítaných
jednotkových mutací prošly lokálně. Neprokazují běžícího potomka a tato
oprava nemění produkční kód.

### Začlenění varianty login do ověřeného klonu

Samostatný uživatelský PR #596 je začleněn nad #595 (CI #90). Lokální
Debian 13, GCC 14.2 a GNU ld 2.44 nezávisle sestavily všech 27 aplikací,
devět pro i386 IPC56, AMD64 IPC56 i IPC120. Všechny výsledné ELF mají
explicitní RW/NX zásobník a přísné kontroly. Oba rozšířené MFS mají
2400256 bajtů a jejich soukromé databáze účtů a obsah prošly kontrolou;
původní obraz 524288 bajtů zůstává platný. Otisk ani obraz účtů se
neukládají do Gitu.

Skutečný plán dvanácti služeb s login a kódem odděleného klonu VM
využívá 2950 (IPC56) a 3071 (IPC120) stránek. Jediná volná stránka
neposkytuje robustní rezervu mezi verzemi překladače. Omezený AMD64
firmwarový prostor se proto zvětšuje z 3072 na 3584 stránek (12 na
14 MiB), zbývá 634 a 513 stránek; kontrola skutečného plánu zůstává
povinná. Nemění se i386. Explicitní testovací větev `shell-clone-login-*`
sestaví větší obraz s čerstvě vytvořeným soukromým testovacím otiskem,
ověří ELF a MFS a zachová skutečné kontroly kořene, MIB a klonu. Nejde
o ověření přihlášení; žádné testovací heslo se neuchovává ani obraz
s účty nepublikuje v artefaktech.

### Volitelný rozšířený userland pro start

Nativní shell dosáhl skutečného vstupu v CPL3 v CI #99/#100 a reálného
otevření/dup/close deskriptorů runcom v #104/#105. Běžné čtení z MFS do
bufferu shellu stále není kvalifikováno. Pro další etapu připravujeme
samostatný opt-in, který sestaví původní programy NetBSD `date`, `cat`,
`mkdir`, `rm`, `mv`, `chmod`, `hostname` a `sync` podle skutečných
Makefile a poskytovatelů MINIX libc včetně zděděné kompatibility lchmod.
Neprohlašujeme funkčnost jejich systémových volání za běhu. Neměníme
oprávnění systémových služeb ani masky kernelových volání.

Nastav `X86_STARTUP_UTILITIES=yes` spolu s `X86_LOGIN_ROOT=yes`
a stávajícím `X86_INIT_GETTY=yes X86_INIT_SHELL=yes` pro
`test_x86_init_link_prefix.sh`. Se stejnými dvěma volbami rootu spusť
`stage_amd64_shell_root.sh` nad jeho exportem; rozšířený builder ramdisku
vyžaduje stávající pátý vstup se soukromým testovacím verifierem.
Výchozí volby a obrazy se 3 či 9 programy zůstávají beze změny. Obraz
s účty ani soukromý verifier nepatří do veřejných artefaktů.

Každý z osmi samostatných programů má seznam objektů (9 aplikačních
objektů, 23 nově zařazených objektů skutečné libc/compat), statický link
ELF64 bez nevyřešených symbolů, kontrolu vstupního bodu, konstruktorů,
destruktorů a RW/NX zásobníku. Oba profily IPC56 i IPC120 prošly.
Osm stripovaných obrazů zabírá v obou profilech 1 028 656 bajtů (255
datových bloků po 4 KiB). Rozšířený MFS obsahuje 17 skutečných aplikací
a kontroluje přesný obsah, práva, mapy inodů a zón, zařízení i rezervu.
Jde o volitelný kvalifikační root vytvořený na hostu, nikoli release.
Před ověřením ve firmwaru/hostu je třeba prověřit dodatečnou paměťovou
režii, životní cyklus procesů a běžné spuštění. Pro `ps` ještě potřebujeme
skutečná procesní data a libkvm. Bránu plné nativní release neměníme.

Oba deterministické rozšířené obrazy MFS mají 3 461 120 bajtů a osm
kontrol záměny souborů v každém profilu odmítne chybný obsah. Původní
login obraz 2 387 968 bajtů a minimální obraz 524 288 bajtů stále projdou.
Skutečné vložení do MEMORY a plán loaderu dvanácti obrazů projdou s
3 266/3 584 stranami (IPC56) a 3 386/3 584 (IPC120), včetně 352 stran
tabulek služeb. Jde o výpočet rezervace před startem, ne změřenou
rezervu paměti za běhu či ověřený boot.

Skutečný testovací firmware kernel s rozšířeným rootem se slinkoval
pro oba profily; v této hostitelské etapě se nespouštěl.

### Statické slinkování služby ACPI (2026-12-30)

Stávající kvalifikace úložišť navíc slinkuje skutečných 151 produkčních
překladových jednotek ACPICA do statické služby ELF64 ACPI, v původním
pořadí knihoven MINIX a se skutečným CSU. Kontroluje třídu a typ ELF,
absenci silných nevyřešených symbolů a dynamického loaderu a nepřítomnost
současně zapisovatelných a spustitelných segmentů. Používá výhradně
kombinovaný objekt čerstvě vytvořený stávající kontrolou inventáře ACPICA;
službu neinstaluje ani nespouští. Testy PCI a AHCI zůstávají. Úplná kontrola
linkování úložišť je součástí stávajícího workflow AMD64 runcom.
Přístup k firmwaru ACPI, přerušení, autorizace prostředků, přenos SATA,
instalační médium a boot z nainstalovaného disku čekají na samostatné
provozní ověření.

[Runcom CI #50](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52755538645)
se zastavilo před spuštěním hostovaného systému při sestavení ACPICA
s posílenými kontrolami GCC. Šestibajtové OEM ID a osmibajtové OEM Table ID
jsou pevně široká bajtová pole, nikoli řetězce C. Normalizace kopíruje
nejvýše šířku pole a kratší vstup doplní nulami; zachovává porovnání,
signaturu i validaci tabulek. Hostitelská kontrola objektů výslovně
zapíná fortifikaci, nativní zkouška ověřuje 18 běžných kombinací
identifikátorů a délek polí bez přístupu k firmwaru. Žádné varování,
validace ani oprávnění služby nejsou oslabeny.

### Běžné úložné požadavky AHCI

Stávající ovladač AHCI využívá dostupnou kapacitu fyzických deskriptorů
stávajícího autorizovaného mapovacího volání a rezervuje prostor pro obě
sektorové výplně. Před předáním příkazu ověří úplný počet bajtů, původní
zarovnání a původní 32bitový DMA rozsah. Běžný souvislý i fragmentovaný
buffer přijme pouze při úplném mapování. Neexistující nebo mimo disk ležící
oddíl odmítne před změnou počtu otevření a vláken. Poslední close vrací
skutečnou chybu podporované operace FLUSH, zachovává kontrolu ukončení a
předchozí sémantiku zařízení bez této schopnosti. Autorizace PCI/VM,
aktivace zařízení ani vlastnictví se nemění. Nativní objekty a inertní
hostitelské zkoušky ověřují zdroj pro oba IPC profily, nikoli skutečné SATA I/O.

### Samostatná kvalifikace SATA a flush

Testovací zdroj `releasetools/amd64_ahci_data_probe.c` má oddělený režim
hostitele a MINIXu. Host vytvoří nový výhradní 16MiB běžný soubor
s jedinečným 32znakovým hexadecimálním identifikátorem běhu a po ukončení
hostovaného systému ověří každý bajt. Nativní sonda před zápisem požaduje
uzel celého blokového zařízení, přesnou velikost a nulový začátek oddílu
a zkontroluje celý obsah testovacího disku. Zapíše dva sektory, použije
existující `DIOCFLUSH`, znovu přečte celý obsah a ověří uzavření.
Úspěch vyžaduje skutečný výsledek hostovaného systému i kontrolu hostitele;
samotné sestavení ani test běžného souboru nejsou důkazem provozu AHCI.

Volitelná sonda `X86_AHCI_DATA_PROBE=yes` je slinkována vedle nativních
startovacích nástrojů, ale záměrně není v běžném RAM rootu. Spuštění
vyžaduje bezpečné zprovoznění stávající infrastruktury PCI/ACPI/AHCI a
životního cyklu VM, DMA a přerušení v izolovaném virtuálním stroji.
Poté se ověřuje skutečný root na SATA a instalace včetně restartu.
Pojistka sestavení release i existující oprávnění zůstávají zachovány.

### Přidělování a uvolňování prostředků úložiště

AMD64 před spuštěním úložných služeb výslovně odmítá historické plošné
oprávnění ACPI k fyzické paměti. Jde o konzervativní stav kvalifikace,
nikoli o již dokončenou náhradu správou prostředků firmwaru. Chování i386
zůstává beze změny. Pro spuštění je stále nutný ověřený inventář tabulek
a přidělených prostředků a nezávislé vynucení vlastnictví.

AHCI po rezervaci nezávisle ověřuje nakonfigurovanou třídu PCI SATA/AHCI
a zarovnání BAR. Kontroluje také zarovnání DMA i v release buildu při
zachování dosavadního 32bitového adresního rozsahu. Registrace IRQ může sama odmaskovat linku; registrace i povolení proto
následují až po resetu, ověřeném zamaskování přerušení řadiče a přípravě
a aktivaci prostředků portů. Při ukončení musí být odregistrování IRQ
potvrzeno před uvolněním paměti a odmapováním registrů. Pokud potvrzeno
není, paměť zůstane zachována. Tyto kontroly stávajících rozhraní nejsou
důkazem nezávislé izolace DMA ani skutečného spuštění ovladače.
