# Nativní 32bitový a 64bitový MINIX 3

[English](ARCHITECTURE.md) | **Čeština**

[Sestavení](BUILD.cs.md) · [Testování](TESTING.cs.md) · [README](../../README.cs.md)

## Výběr cíle

Dlouhodobým cílem jsou dvě nativní sestavení z jednoho zdrojového stromu:

| Výběr | Stroj / architektura | Jádro a služby | Stav |
|---|---|---|---|
| 32 | i386 / i386 | ELF32, 32bitové x86 | Stávající vývojový cíl; zachovat všechny testy CI |
| 64 | amd64 / x86_64 | ELF64, nativní 64bitové x86 | Port dosud není hotový; výběr se zastaví před sestavením |

Asus Eee PC 1000H s Atomem N270 používá 32bitovou variantu. Stávající x64
EFI zavaděč je 64bitový program firmwaru, ale načítá ELF32 jádro MINIXu.
Nejde o nativní 64bitový MINIX.

Z kořene repozitáře po přípravě závislostí a zdrojů podle [návodu k sestavení](BUILD.cs.md):

```sh
python3 releasetools/build_minix_arch.py --arch 32 --phase tools --jobs 2
python3 releasetools/build_minix_arch.py --arch 32 --phase release --jobs 2 --smp
python3 releasetools/build_minix_arch.py --arch 64 --check
python3 releasetools/build_minix_arch.py --arch 64 --plan
```

Bez parametru architektury nabídne interaktivní terminál výběr 32/64;
neinteraktivní sestavení výchozí 32. Plány mají oddělené adresáře
objektů, cílových souborů a release v nadřazeném adresáři (nebo zvoleném
`--build-root`), samostatný cíl toolchainu a názvy budoucích obrazů.
Stávající postup tvorby i386 obrazů stále platí. Plán 64 bitů vypíše
chybějící schopnosti a skončí s chybou; nikdy potichu nevytvoří i386
obraz pod názvem x86_64. Ručně spuštěné GitHub Actions stejně nabízí
32/64. Při pushi zůstává výchozí 32. Výběr 64 bitů se zatím zastaví
při ověření architektury před stahováním zdrojů a dlouhým buildem.

## Co je nutné portovat

Kontrola zdrojů v `test/full-e2e` na commitu
[`cd7c692`](https://github.com/lukascernohorsky/minix3_upgrade/tree/cd7c6920fc27a23267151e4fa43a151d99d4845e)
ukazuje, že části MINIXu pro jádro, VM, libc/libsys a strojové hlavičky
mají i386 a ARM, nikoli x86_64. Strom NetBSD obsahuje některé libc rutiny
pro x86_64 a build.sh zná dvojici amd64/x86_64, ale `sys/arch/amd64` chybí
a pojmenování MINIX toolchainu je pevně elf32. Převzaté části jsou vhodný
základ, nikoli sestavitelný 64bitový port.

IPC zpráva má výslovně definováno 64 B, hlavičku 8 B a payload 56 B.
Statické kontroly nově ověřují také šířku a offset endpointu, typu zprávy
a payloadu, beze změny stávajícího i386 ABI. Hostitelský test překládá **skutečné definice datových struktur**
jako ELF32 i ELF64 objekty, bez běhu MINIXu či multilib knihoven:

| Struktura | i386 | x86_64 LP64 |
|---|---:|---:|
| mess_1 | 56 B | 80 B |
| mess_3 | 56 B | 64 B |
| mess_4 | 56 B | 80 B |
| mess_7 | 56 B | 72 B |
| mess_u64 | 56 B | 56 B |

Nejde o zkoušku 64bitového jádra. V této revizi je 256 kontrolovaných typů
IPC payloadu; projít všechny jejich položky a uživatele protokolu, zejména
ukazatele a velikosti. Statické kontroly se nesmí odstranit ani adresy
zkracovat na 32 bitů pouze proto, aby překlad prošel.

## Postup implementace

1. **Cíl a ABI:** zachovat i386 sestavení i výstupy; doplnit chybějící
   x86_64 hlavičky a cíl toolchainu. Definovat nativní IPC payloady s
   přesnými šířkami položek, zachovat pokud možno 64B zprávu a pro větší
   data použít granty. Zachovat přesné i386 rozložení a sémantiku
   endpointů a grantů. Diskové a síťové formáty kontrolovat zvlášť;
   neměnit trvalé struktury pouhou změnou délky strojového slova.
2. **Zavedení jádra v long mode:** nativní EFI cesta pro ELF64, nový
   linker skript, GDT/TSS/IDT, rámce výjimek a přerušení, vstup/návrat
   systémového volání a zarovnání zásobníku. Jedno CPU a jasný sériový
   příznak jako první test. Úspěch ELF32 nepovažovat za důkaz ELF64.
3. **VM a IPC:** čtyřúrovňové stránkování, kanonické adresy, práva
   stránek a velikosti fyzických rámců; nahradit natvrdo 32bitové
   adresy v obecných cestách VM kontrolovanými adresními typy. Zprovoznit
   IPC, granty, VM, PM, VFS a RS při zachování izolace a obnovy služeb.
4. **Uživatelský prostor a ovladače:** C runtime, systémová volání,
   signály, přepínání kontextu, ELF64 exec/debug/linking, limity DMA a
   služby ovladačů. Ověřit 64bitový login a shell. Kompatibilita běhu
   32bitových aplikací *uvnitř 64bitového jádra* bude případná samostatná
   další etapa s překladačem IPC; samostatný i386 systém zůstává podporován.
5. **Plnohodnotné sestavení:** vytvořit oddělené ELF64 HDD/ISO/USB obrazy
   a kvalifikační CI. Nejdříve UEFI, poté samostatná BIOS cesta. Vyžadovat
   readelf kontrolu jádra a modulů, nativní přihlášení a paměť procesu
   nad 4 GiB, VM/granty, FS, bezpečnost instalátoru, RS restart, ACPI a
   SMP. Každé začlenění znovu prověřit i i386. Výběr 64 bitů povolit pro
   plný release až po splnění těchto podmínek.

Zdroje: [AMD64 systémová příručka](https://docs.amd.com/v/u/en-US/24593_3.44_APM_Vol2)
a [x86-64 System V ABI](https://gitlab.com/x86-psABIs/x86-64-ABI/-/tree/master).
