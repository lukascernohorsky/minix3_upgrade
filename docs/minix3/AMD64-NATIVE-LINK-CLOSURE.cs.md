# MINIX AMD64 – uzavření linkování kernelu (28. 12. 2026)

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

### Matice statického linkování init/getty

Dosud neověřená třetí linkovací etapa nyní lokálně proběhla pomocí
hostitelského GCC 14.2, GNU binutils 2.44, skutečného NetBSD nbyacc 1.9
a nblex 2.5.39 a produkčně instalovaných veřejných hlaviček.
Nový `releasetools/test_x86_boot_userland_matrix.sh` provádí kontrolu
všech profilů jedním příkazem a odmítne již existující výstupní adresář.

```sh
sh releasetools/test_x86_boot_userland_matrix.sh \
    /cesta/k/nbmake /cesta/k/nbyacc /cesta/k/nblex /tmp/minix-boot-links
```

Ve všech třech konfiguracích (i386 IPC56, AMD64 IPC56, AMD64 IPC120)
byly sestaveny skutečné init a getty, včetně generovaného NSS parseru
a lexeru: šest statických ELF spustitelných souborů, žádné nevyřešené
symboly, žádný interpret ani dynamický segment, oddělené spustitelné
a zapisovatelné segmenty a nespustitelný zásobník. Oba AMD64 profily
mají odlišné binární soubory. Skript zachová hlavičky, ELF a nezávislé
výsledky readelf/nm. Ověřené relevantní zdroje zahrnují produkční změny
PR #552 z commitu `f632952d5e4b055672b72699647b5b27493f69c8`.

Jde o statické linkování v hostitelském modelu, nikoli kvalifikaci
cílového toolchainu, spuštění procesů v MINIXu, přihlášení či instalaci.
Ještě zbývá kvalifikace produkčního startu VM/RS, konzole a životního
cyklu procesů. Brána úplného release zůstává zachována.
