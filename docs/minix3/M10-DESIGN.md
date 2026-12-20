# M10 – Kompilátor, dynamické knihovny a nástroje NetBSD

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

`releasetools/test_minix_uefi.py` obsahuje sondy pro ldd, kompilátor a spouštění programů. Dříve byly po instalaci pozorovány reset při `ldd /usr/bin/cc` a pád `cc --version`. Na aktuálním obrazu je třeba jejich stav vyhodnotit samostatně.

## Postup po samostatně kontrolovatelných změnách

1. Uložit identitu obrazu, verzi cc, cílovou architekturu, ELF interpreter, závislosti a dostupnost hlaviček i startovacích objektů. Ověřit skutečnou cestu k nástroji bez předpokladu přítomnosti gcc.
2. Rozdělit reprodukci na načtení ELF, preprocesor, překlad, linkování a běh. Dynamický C program má volat funkci ve vlastní sdílené knihovně. Samostatně sestavit statické C a C++ s ověřeným výstupem.
3. Při pádu uložit konzoli, signál, jméno procesu a symboly ze stejného sestavení. Podle první selhávající fáze izolovat opravu v sestavovacích seznamech, loaderu, libc nebo VM. Zachovat MINIX IPC a i386 ABI.
4. Doplnit krátkou skupinu testů uživatelských nástrojů pro shell, roury, návratové kódy, vytváření účtu v dočasné kopii systému a přístup k /usr po restartu.

## Akceptační testy

- [ ] Na čerstvě instalovaném SATA obrazu opakovat `ldd-cc` při 512, 1024 a 2048 MiB. Každá sonda dostane nový snapshot, kontroluje výstup i návratový kód.
- [ ] Spustit `cc-version`, `compile-run`, `static-compile`, `cxx-compile` a `parallel-vm`. Chybějící nástroj nebo knihovnu zobrazit jako konkrétní poruchu profilu.
- [ ] Překlad vadného zdroje musí skončit řízenou chybou a následující správný překlad ve stejném hostu musí uspět. Reset nesmí být započten jako úspěch.

## Závislosti a postup při regresi

Využije M07b při podezření na souběh. Opravy oddělit podle reprodukce, zachovat dosavadní obrazy a zaznamenat přesnou verzi nástrojů.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Identify the first failing compiler or loader phase on a fresh installation. Exercise dynamic and static C, C++, negative diagnostics and memory profiles. This proposal changes documentation only. The acceptance checklist above is pending.
