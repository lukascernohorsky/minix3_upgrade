# Experimentální test vstupu amd64 přes EFI

[English](AMD64-BOOT-SMOKE.md)

Tento izolovaný vývojový test je první záměrně malý krok k nativnímu bootu
MINIXu na amd64. Nejde o jádro, release ani instalátor. Nemění kvalifikační
podmínku amd64 v `build.sh`, sestavení i386 ani původní zavaděč i386.

## Spuštění

S GCC pro x86-64 a GNU binutils (emulace ELF x86-64 a i386pep):

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-only
```

Skript přeloží skutečný nativní freestanding objekt ELF64 s přísnými
varováními, zlinkuje nativní ELF64 executable (bez interpreteru a nevyřešených
importů) a z téhož objektu vytvoří aplikaci PE32+, kterou x64 UEFI vyžaduje.
Kontroluje oba formáty, vstupní RVA EFI a relokační tabulku. To samo o sobě
neprokazuje běh.

Pro test běhu je potřeba `qemu-system-x86_64` a OVMF bez Secure Boot,
včetně odpovídajícího obrazu proměnných. V Debianu/Ubuntu poskytují tyto
závislosti balíčky `qemu-system-x86` a `ovmf`. Spuštění:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu
```

Pokud dvojice obrazů firmwaru není ve standardním umístění, použijeme
`OVMF_CODE` a `OVMF_VARS` (obě proměnné musí být zadány). Proměnnou `QEMU`
lze vybrat jinou binárku QEMU. Test používá TCG a jedno vCPU; nepřistupuje
ke skutečnému disku ani síti a uklidí vlastní dočasný EFI svazek, kopii
proměnných firmwaru i QEMU proces. Do 90 sekund musí zachytit přesný řádek
`MINIX AMD64 EFI SMOKE: ENTRY` ze sériové konzole. Chybějící nástroje,
firmware, neúspěšný build či chybějící řádek znamenají selhání, nikoli tiché
přeskočení testu.

Nativní vstupní funkce používá volací konvenci x64 UEFI a před výpisem
kontroluje relokovaný nativní ukazatel. Běží ještě pod správou firmwaru;
neukončuje boot services. Z objektu je sice vytvořen a kontrolován ELF64
executable, firmware ale spouští odpovídající PE32+ aplikaci, nikoli ELF
executable. Experiment je určen pouze pro QEMU, nikoli fyzické PC.

## Další kroky

Další fáze musí zavést a spustit samostatné nativní ELF64 jádro MINIXu,
zkontrolovat rozsahy ELF64, ukončit boot services a inicializovat vlastní
správu paměti. Poté zbývá port VM, přerušení a kontexty, nativní služby a IPC.
Dosavadní zavaděč i386 EFI stále načítá původní ELF32 jádro. Ani úspěšný
sériový řádek proto neznamená úspěšný boot nativního jádra MINIXu.
