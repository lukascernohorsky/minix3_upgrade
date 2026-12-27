# MINIX: instalace komponent přes pkgsrc

[English](README.md)

Společná lokální překryvná sada balíčků. Cílem je podporovat pkgsrc pro všechny čtyři projekty; nativní kvalifikace teprve probíhá. AMD64 se nemění.

Výchozí poslední plný úspěšný běh je [i386 CI #123](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747), 19/19, commit `3375d2bb66db34dcae26431893939b9b385214eb`. `minix-baseline.json` obsahuje přesné SHA-256 obrazů. `resolve-live-baseline.sh` vybere vždy nejnovější úspěšný úplný běh a ověří všech 19 úloh, shodný commit, platné artefakty. Propadlé/částečné výsledky odmítne. Instalovaný SATA obraz vyprší 30. 12.; bez platného obrazu se test nesmí označit za úspěšný. Obnovení obrazu ověřuje oba kontrolní součty, nebootuje jej.

Upstream pkgsrc je připnut na [2026Q4](https://github.com/NetBSD/pkgsrc/tree/b2f8eccced0d3f2789c4c712c88322c0c80da70d). Historická podpora MINIX neznamená automaticky funkční bootstrap dnešní větve. Ověříme C17, `bmake`, `pkg_add`, curl, OpenSSL a Tcl/Tk v izolovaném nativním hostu.

| Komponenta | Stav |
|---|---|
| libai | Recept, přesný seznam 29 instalovaných souborů a buildlink; nativní test čeká. |
| Agent | Recept navázaný na libai, 4 soubory; nativní test čeká. |
| IDE | Recept s volitelným AI vypnutým ve výchozím stavu, 46 souborů; doplněna kandidátní podpora Minix v konfiguraci. Čeká nativní C/Tk a GUI. |
| BitKeeper | Návrh receptu CLI; skutečný dist-core archiv a distinfo ověřeny; chybí nativní PLIST a kontrola licencí závislostí. |

Připrav zdrojové archivy z přesných commitů `source-lock.tsv` příkazem `sh make-distfile.sh COMPONENT CHECKOUT DISTDIR`; ověř jejich skutečné BLAKE2s, SHA-512 a velikost. Nepoužívej neověřené zdroje, nevypínej checksum. Připrav offline snapshot pkgsrc a jeho závislosti; vlož je na čtecí médium do jednorázového MINIX guestu bez síťové karty. Nativně bootstrapuj pkgsrc, použij `/usr/pkg`, doplň překryv `sh install-overlay.sh /usr/pkgsrc` (nepřepisuje existující balíčky).

Instalace z balíčku: v adresáři např. `/usr/pkgsrc/devel/libai` spusť `bmake build`, `bmake test`, `bmake package`, poté `pkg_add` s přesným souborem `PKGFILE`. Pro CI v izolovaném guestu slouží `MINIX_QA_DISPOSABLE=1 sh guest-qualify.sh /usr/pkgsrc libai`; analogicky agent, ide, bitkeeper a all. Celý test vyžaduje všechny čtyři kompletní recepty. Nejprve libai → Agent → IDE; IDE s AI i bez něj otestovat odděleně, GUI skutečným Tk/X11 (`MINIX_QA_GUI=1`). BitKeeper CLI pouze lokální fixture bez sítě.

Dosavadní důkaz: hostitelské Linux sestavení z přesně připnutých tří archivů, shoda instalovaných souborů a lokální testy Agent/IDE. Kontroly metadata a obnovy modelového disku prošly. To není nativní pkgsrc instalace. Nové CI ověří dostupnost nativních předpokladů, potom potřebujeme připravené offline závislosti, skutečné sestavení, instalaci, testy a odinstalaci. Nespouští se nový build systému ani AMD64/macOS.

### Skutečný nativní test 27. 12. 2026

První [běh 52161127212](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52161127212) ověřil přesný obraz #123, ale ponechal výchozí obrazovou konzoli; sériové přihlášení proto vypršelo. Testovací spouštěč je opraven. V [opraveném běhu 52162122808](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52162122808) skutečný MINIX i386 bez síťové karty nabootoval, přihlásil root, ověřil kořenový SATA disk a zůstal funkční. `pkg_add`, `pkg_info` a `pkg_delete` jsou v `/usr/sbin`. Nativní Clang 3.6 odmítá `-std=c17`; `bmake`, `pkg-config`, `tclsh` v PATH chybí. Verze curl/OpenSSL/Tcl/Tk zatím nelze ověřit bez pkg-config; není to důkaz, že všechny samotné knihovny chybí. Nativní kontrola správně skončila neúspěchem kvůli předpokladům, nikoli chybou balíčků. [Záznam testu](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52162122808/artifacts/17995839885).

Další etapa: nativní bootstrap pkgsrc/bmake a pkg-config, moderní C17 toolchain pro i386 bez snížení požadovaného standardu, ověřené offline závislosti a Tcl/Tk/X11. Poté vytvořit nativní BitKeeper PLIST, zkompilovat a nainstalovat i odinstalovat všechny čtyři balíčky; GUI a IDE s/bez AI kvalifikovat zvlášť. Master a paralelní AMD64 se nemění.

BitKeeper #303: skutečný archiv `bitkeeper-f8b8fb561873-core.tar.gz` vznikl dvakrát z přesného commitu; oba výstupy jsou shodné (9 312 296 bajtů). SHA-256: `94306315f779fc2735aacb74d98cd75044b2a7fd5dad734f7c0958a2fa2fbe77`. Ověření: `sh verify-distfile.sh bitkeeper ARCHIVE`. Recept zůstává deaktivovaný, dokud nebude ověřen nativní PLIST a licence.
