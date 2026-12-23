# Experimentální test EFI a vstupu do ELF64 payloadu amd64

[English](AMD64-BOOT-SMOKE.md)

Izolovaný vývojový test je záměrně malý krok k nativnímu bootu MINIXu na
amd64. Nejde o jádro, release ani instalátor. Nemění kvalifikační podmínku
amd64 v `build.sh`, sestavení ani zavaděč i386.

## Spuštění

S GCC pro x86-64 a GNU binutils (emulace ELF x86-64 a i386pep):

```sh
sh releasetools/test_amd64_efi_smoke.sh --build-only
```

Vytvoří samostatný nativní freestanding ELF64 payload nezávislý na umístění,
s jedním segmentem pro čtení a spouštění, bez interpreteru, dynamických
relokací a nevyřešených importů. Tento *známý testovací obraz* vloží do
objektu EFI zavaděče, který zlinkuje jako ELF64 i PE32+ (formát x64 UEFI).
Ověří formáty, vstupní bod EFI a relokaci DIR64. To samo neprokazuje běh.

Pro test běhu je potřeba `qemu-system-x86_64` a OVMF bez Secure Boot,
včetně odpovídajícího obrazu proměnných. V Debianu/Ubuntu poskytují tyto
závislosti balíčky `qemu-system-x86` a `ovmf`. Spuštění:

```sh
sh releasetools/test_amd64_efi_smoke.sh --qemu
```

Pokud dvojice obrazů firmwaru není ve standardním umístění, použijeme
`OVMF_CODE` a `OVMF_VARS` (obě proměnné musí být zadány). Proměnnou `QEMU`
lze vybrat jinou binárku. Test používá TCG a jedno vCPU; nepřistupuje ke
skutečnému disku ani síti a uklidí vlastní dočasný EFI svazek, kopii proměnných
firmwaru i QEMU proces. Do 90 sekund musí zachytit tyto řádky v tomto pořadí:

```text
MINIX AMD64 EFI SMOKE: ENTRY
MINIX AMD64 ELF64 PAYLOAD: ENTRY
MINIX AMD64 ELF64 PAYLOAD: RETURN
```

Chybějící nástroje, firmware, neúspěšný build či chybějící řádky znamenají
selhání, nikoli tiché přeskočení. Vstup EFI používá volací konvenci x64 UEFI.
Ověří hlavičku vloženého ELF a jeho jednostránkový segment, vyžádá jednu
stránku kódu od firmwaru, zkopíruje segment, zavolá SysV vstup payloadu a po
návratu stránku uvolní. Payload vypisuje vlastní řádek a vrací kontrolovanou
testovací hodnotu nezávisle na vstupu EFI. Test nepřijímá libovolné ELF soubory,
jiné uspořádání segmentů ani externí média. Nemění paměťovou ochranu firmwaru.

## Další kroky

Boot services a paměť stále spravuje firmware. Další fáze musí zavést a spustit
skutečné nativní ELF64 jádro MINIXu produkčním zavaděčem, ukončit boot services
a inicializovat vlastní správu paměti. Poté zbývá VM, přerušení, kontexty,
nativní služby a IPC. Dosavadní zavaděč i386 EFI stále načítá původní ELF32
jádro. Ani úspěšný smoke test neznamená úspěšný boot nativního jádra MINIXu.
Experiment je určen pouze pro QEMU, nikoli fyzické PC.
