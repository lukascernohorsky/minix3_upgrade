# Nativní AMD64 userland: ověření přípravy instalace

[English](AMD64-RELEASE-STAGING.md)

Nativní AMD64 port zůstává za kvalifikační kontrolou vydání v `build.sh`.
Následující postup představuje lokální předpoklad pro instalační médium,
nikoli obecné vydání, úspěšný boot ani fyzickou instalaci. Nespouští
připravované cílové programy a nezapisuje na diskové zařízení.

Nástroj pro přípravu kořenového souborového systému ověřuje jeden přesný
záznam IPC profilu (payload 56/120 bajtů) a odmítne explicitně vyžádaný
odlišný profil. Každý vstup i odsymbolizovaný výstup musí být běžný soubor
ELF64 little-endian AMD64, statický spustitelný program s identifikační
poznámkou MINIX a úplnými načítanými segmenty. Odstranění symbolů zachovává
tabulku programových hlaviček, vstupní adresu a mapované bajty, kromě polí
adresáře sekcí ELF. Tyto kontroly samy o sobě neprokazují IPC ABI každého
samostatně dodaného souboru: používejte userland z jednoho odpovídajícího
buildu, nikoli smíšenou sadu.

Příprava probíhá v soukromém sousedním adresáři se zámkem a na `install`
se přejmenuje až po dokončení všech kontrol. Selhání nástroje či ověření
nezanechá neúplný instalační adresář a odstraní vlastní zámek. Existující
adresář `install` se nepřepisuje. Volající musí během přípravy zajistit
neměnnost vstupního adresáře. Zámek po násilném ukončení procesu vyžaduje
kontrolu operátora; neodstraňujte zámek při aktivní přípravě.

Pro dříve sestavený odpovídající userland IPC56 a IPC120 z kvalifikace
nativního startu, obsahující všech 17 běžných ELF souborů:

```sh
sh releasetools/test_stage_amd64_shell_root.sh /build/amd64-56 /build/amd64-120
```

Test skutečně odstraní symboly na hostiteli, zkontroluje výstupy obou
profilů a odmítne opačný profil, poškozené či cizí ELF soubory, symbolické
odkazy, nejednoznačný profil, souběžnou přípravu a běžné selhání nástroje.
Původní verze při stejném selhání zanechala neúplný výstup. Hostitelská
kontrola skutečného libexec dále mapuje všech 17 odsymbolizovaných obrazů
v obou profilech, včetně osmi startovacích nástrojů. Matice x86 přiděluje
volitelné startovací nástroje pouze AMD64, i386 a minimální obraz zachovávají
původní vstupy. Testy přípravy a loaderu nepotřebují údaje přihlašovacích účtů.

Úplná nativní distribuce `build.sh`, UEFI boot v QEMU k interaktivnímu
přihlášení, instalace z připraveného ISO/IMG na čistý virtuální SATA disk
a restart z nainstalovaného disku dosud vyžadují samostatnou kvalifikaci.
