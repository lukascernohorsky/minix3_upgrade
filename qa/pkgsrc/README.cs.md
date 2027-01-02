# MINIX: instalace komponent přes pkgsrc

[English](README.md)

Společná lokální překryvná sada balíčků. Cílem je podporovat pkgsrc pro všechny čtyři projekty; nativní kvalifikace teprve probíhá. AMD64 se nemění.

Výchozí historická testovací reference je [i386 CI #123](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747), 19/19, commit `3375d2bb66db34dcae26431893939b9b385214eb`. `minix-baseline.json` obsahuje přesné SHA-256 obrazů. `resolve-live-baseline.sh` prochází úspěšné i386 běhy od nejnovějšího a vybere první s přesnou schválenou sadou 19 původních, 23 rozdělených UEFI nebo 25 úloh s rozdělenými UEFI a VirtIO zařízeními, všech úspěšných. Známou zkrácenou matici přeskočí; neznámou nebo nekonzistentní odmítne. Po výběru ověří shodný commit a běh, platné artefakty a SHA-256; při chybě artefaktu nepřechází na starší běh. Dne 29. 12. byl nejnovější ověřený plný [běh #127](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52485088138), 19/19, commit `6677cd4997a20e1d7e8da90b09ed70b63314c8cc`, SATA artefakt 18134016127. #123 zůstává historickou testovací referencí. Obnovení obrazu ověřuje oba kontrolní součty, nebootuje jej.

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

CI #146 (31. 12. 2026) úspěšně ověřilo přesnou matici 25 úloh včetně samostatných testů VirtIO RNG/SCSI/9P. Historický soubor `fixtures/ci146.json` obsahuje skutečnou identitu úloh; datum expirace se prodlužuje jen v offline testu. Výběr vyžaduje úspěch každé z přesně stanovených úloh. Instalovaný SATA obraz je artefakt 18337434657 z commitu `c69c67fec88030175d35212b39153e1acd0c0bc1`. Nativní sestavení balíčků zatím není ověřeno.

### Offline nativní bootstrap bmake (2. 1. 2027)

Kompletní i386 [CI #169](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53228367020)
prošlo 25/25 včetně bootu z nainstalovaného SATA/AHCI, commit
`27a9454a4bc0cb8eaa997a782528b5be90433d5d`, artefakt `18439043314`.
Nová cílená CI vytvoří pouze čtecí ISO z přesně připnutého stromu pkgsrc
2026Q4 (bmake 20240909 a bootstrap mk soubory). Archivy mají pevný čas
souborů a kontrolované SHA-256. Na hostiteli prošlo sestavení přesného
zdroje i běžná úloha bmake bez předem nainstalovaného make. Skutečný MINIX
musí médium připojit, rozbalit zdroje, konfigurovat, přeložit a spustit
bmake; úspěch tohoto nezávislého testu ještě neznamená instalaci pkgsrc.
Všechny dřívější kontroly závislostí včetně C17 zůstávají povinné.
Hostitelské ISO se znovu ověří po testu, hostitelské složky ani síť se
nesdílejí a SATA obraz je jednorázový snapshot.

Cílená nativní kontrola [CI #4](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53246011885),
úloha `164892097399`, commit `6ffbc878a9f7096ca4c879412a44cbad475fc188`,
skutečně nabootovala uvedený i386 SATA obraz. ISO bylo připojeno pouze pro
čtení, přesný bmake 20240909 se nativně nakonfiguroval, přeložil Clangem a
ověřil verzi i běžnou úlohu (`MINIX_BMAKE_NATIVE_BOOTSTRAP_SMOKE_OK`).
Kontrolní součet ISO se nezměnil. Celý test správně neprošel: chybí C17,
instalovaný bmake, pkg-config a tclsh. Verze curl, OpenSSL a Tk proto zatím
nebylo možné ověřit. Dočasný přeložený binární soubor není instalace pkgsrc.

Další kandidát přesune bootstrap mk soubory a bmake do nového izolovaného
prefixu, ověří výchozí `.SYSPATH` a úlohu v odděleném adresáři bez `-r`.
Stejný připnutý strom pkgsrc určuje recept `devel/pkgconf` ve stromu
`1201c72202d5a3c3bd42df65422939c7a8b33962` (verze 3.0.11). Hostitel stáhne
přesný archiv přes HTTPS a ověří velikost 628730 bajtů, SHA-512 i BLAKE2s;
rozbalený tar má navíc přesně ověřené SHA-256. V MINIXu se pkgconf sestaví
pomocí tohoto bmake, nainstaluje do izolovaného prefixu se statickou
libpkgconf, vytvoří se alias `pkg-config` a ověří verze, výchozí hledání
`.pc` souboru, nesplněná podmínka verze i překlad a spuštění malého C programu
s vrácenými příznaky překladače. Tyto kontroly nejsou instalace ani plný
bootstrap pkgsrc a nenahrazují dřívější povinné předpoklady. Hostitelská
varianta byla ověřena, nativní běh nových kontrol zatím čeká. ISO se po
zkoušce odpojí a zkontroluje; síť ani hostitelské adresáře se nesdílejí.

Cílená [CI #5](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53252351331),
úloha `164912324291`, commit `bee02e8f3ddd24d7ef500dfbd9db16e7f7b5768d`,
potvrdila skutečný nativní dočasný prefix bmake: přesná verze, výchozí
`.SYSPATH` i běžná úloha z odděleného pracovního adresáře prošly. Identita
zdrojů pkgconf a jejich rozbalení také prošly. Výstup configure dosáhl
`config.status` a souhrnu konfigurace sestavení, ale zaslaný terminálový
řádek skončil uvnitř `echo MINIX...`. Úplné očekávané potvrzení nepřišlo a
kontrola vypršela. Sestavení ani instalace pkgconf v MINIXu zatím potvrzeny
nejsou.

Další kandidát dělí parametry configure na krátké kontrolované příkazy a
zachovává přesné argumenty pomocí pozičních parametrů shellu. Rozděleny jsou
také příkazy pro `.pc` soubor a zkušební zdroj C. Skutečný formátovač odmítá
víceřádkový nebo přes 240 bajtů dlouhý příkaz včetně obou značek výsledku a
CR. Hostitelská regrese prověřuje shodný plán (18 základních / 50 úplných
kontrol, maximum 210 bajtů s desetimístným PID), hranici a odmítnutí i
skutečné argumenty a potvrzení úspěchu/neúspěchu shellu s cestou obsahující
mezery. Po neúspěšné konfiguraci se nespouští sestavení ani instalace, ale
odpojení média a kontrola funkčnosti hosta zůstávají. Jde o opravu testu;
nativní pkgconf a povinné předpoklady instalovaného systému zůstávají
neověřené.

Cílená [CI #6](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53258151424),
úloha `164930722097`, commit `d8d0c0afe6f02ddab6e32b098b0098d19354eb3f`,
potvrdila opravená sériová potvrzení a nativní dočasný prefix bmake.
Příprava zdrojů a configure pkgconf prošly, vznikly všechny objektové
soubory a statická knihovna. Závěrečné linkování selhalo v
`libpkgconf/pkg.c:102` na chybějícím symbolu `readlinkat`. Odpojení média,
závěrečná kontrola systému i kontrolní součet ISO prošly. Nativní sestavení
ani instalace pkgconf zatím neprošly.

Připnutý pkgconf 3.0.11 v configure ověřuje pouze deklaraci
`AC_CHECK_DECLS(readlinkat)`. MINIX deklaraci nabízí v `include/unistd.h`,
ale sestavuje vlastní libc obálky (včetně `minix/lib/libc/sys/readlink.c`),
nikoli NetBSD syscall assembler. CI #6 dokládá, že deklarace neznamená
existující symbol. Upstream `libpkgconf/pkg.c` už obsahuje náhradní větev
s běžným `readlink` celé cesty bez změny pracovního adresáře procesu.
Upstream archiv zůstává beze změny. Malá kontrola API z tohoto repozitáře
se kopíruje na stejné čtecí ISO a její SHA-256 se eviduje vedle zdroje.
Nejprve se přeloží a spustí zkouška běžného `readlink`. Její neúspěch je
konečná chyba, nikoli výsledek volitelné funkce. Teprve její úspěch a
neúspěšný překlad, linkování či běh `readlinkat` dovolí použít existující
náhradní větev přes `ac_cv_have_decl_readlinkat=no`; funkční API zvolí
`yes`. Výsledná nativní konfigurační hlavička se musí shodovat se změřenou
volbou. Doplnění skutečného libc API zůstává samostatný systémový úkol,
nikoli falešná obálka či vypnutí povinné kontroly.

Na hostiteli se obě větve z přesného bmake 20240909 a pkgconf 3.0.11
sestavily a nainstalovaly do izolovaných prefixů. Prošly verze, běžné `.pc`
dotazy, meze verzí, překlad a běh C programu s příznaky překladače i
vyhodnocení nadřazeného adresáře relativních a absolutních symbolických
odkazů na `.pc`. Binární soubory skutečně importují příslušné `readlinkat`
nebo `readlink`. Hostitelská regrese API ověřuje skutečnou funkční větev,
řízené selhání volitelného linkování i odmítnutí nefunkčního základního
překladu. Plán obsahuje 57 úplných kontrol, každá nejvýše 210 bajtů včetně
potvrzení. Nativní ověření nových kontrol i původní povinné předpoklady
instalovaného systému zůstávají otevřené.

Cílená [CI #7](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53264428255),
úloha `164950551914`, commit `7a5a55da1c9574f2f7cb5457d88a18d147702142`,
potvrdila skutečný nativní dočasný prefix bmake i pkgconf. Běžný `readlink`
fungoval, `readlinkat` nebyl dostupný a existující náhradní větev upstream
se zvolila i ověřila v konfigurační hlavičce. Nativní pkgconf 3.0.11 se
sestavil a nainstaloval do dočasného prefixu. Prošly verze, výchozí hledání
`.pc`, splněná i nesplněná mez verze, překlad a běh C programu s příznaky
překladače i určení rodičovského adresáře relativních a absolutních
symbolických odkazů. Odpojení média, kontrola funkčnosti systému a součet
ISO prošly. Celá kontrola správně stále neprošla: skutečné instalované
pkgsrc, C17 a další povinné předpoklady zatím nefungují či nejsou ověřeny.

Připnutý upstream návod pro MINIX popisuje historický předinstalovaný
`pkg_install` v základním systému a použití pkgsrc přes bmake; aktuální
i386 guest skutečně obsahuje `pkg_add`, `pkg_info` a `pkg_delete`. To ještě
neprokazuje moderní bootstrap pkgsrc ani funkční databázi balíčků. Dalším
nezávislým předpokladem je Tcl 8.6.18 z přesně připnutého stromu receptu
`lang/tcl` (`03d552f96d577db05fd891bb0affd385a7506a74`). Hostitel stáhne
oficiální archiv o 11 816 279 bajtech; ověří zamčený SHA-512 a BLAKE2s
včetně přesného SHA-256 rozbaleného taru. Archiv se nemění, kontrolní součty
malých testovacích zdrojů jsou evidovány u čtecího média. Guest ověří volné
místo (32 MiB pro stávající prefix, 128 MiB pro nový izolovaný pracovní
adresář) a pomocí nativního dočasného bmake sestaví pouze **jádro Tcl** s
podporovanými volbami `--disable-shared --disable-threads --without-tzdata`.
Nainstaluje binární soubory, knihovny, zprávy a veřejné hlavičky. Tato
záměrně statická bezvláknová zkouška ještě nekvalifikuje sadu patchů
receptu, přibalená rozšíření, Tk ani registrovaný balíček pkgsrc.

Nová nezávislá kontrola ověří instalovaný profil, verzi Tcl přes dočasný
pkgconf a skutečný interpret z jiného pracovního adresáře bez proměnných
`TCL_LIBRARY` a `TCLLIBPATH`: přesnou cestu knihovny skriptů, TclOO,
převod UTF-8, zlib, vytvoření/čtení/smazání souboru a časovač. Oddělený C
program se přeloží a spustí se skutečnou dočasnou veřejnou hlavičkou,
statickou knihovnou a vygenerovanými linkovacími příznaky. Musí fungovat
`Tcl_Init`, přesná verze, cesta knihovny skriptů a vyhodnocení výrazu.
Na hostiteli prošly přesné upstream zdroje, bmake, pkgconf i celý tento
Tcl test. Nativní ověření, vláknový a sdílený profil, Tk, registrace balíčků
i C17 zatím čekají. Hostitelská regrese sériového plánu zahrnuje 72 úplných
kontrol, nejvýše 210 bajtů včetně potvrzení.

Cílená [CI #8](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53269128231),
úloha `164965406241`, commit `305834f458648f9b5b4dee47c25b0e01cc1bc19a`,
potvrdila skutečný nativní dočasný prefix jádra Tcl 8.6.18. Konfigurace,
sestavení, instalace jádra, statický bezvláknový profil, metadata dočasného
pkgconf, nezávislý interpret i zdroj/příznaky/překlad/spuštění C SDK prošly
(`MINIX_TCL_CORE_STAGED_PREFIX_OK`). Opakovaně prošly i bmake a pkgconf,
odpojení média a závěrečná kontrola systému. Configure Tcl našlo `zlib.h`
a `deflateSetHeader` v `-lz`. Celá kontrola instalovaných předpokladů
správně stále neprošla: nešlo o Tk, plné pkgsrc ani C17.

Dalším nezávislým jádrem je curl 8.24.0 z připnutého stromu receptu
`www/curl` (`40065ba7a1db15c9327b5f7d2fe9fadee7da8eca`). Hostitel stáhne
přesný upstream `.tar.xz` o 3 043 492 bajtech; ověří zamčený SHA-512,
BLAKE2s a SHA-256 rozbaleného taru. Kontrolní součet má i běžná zkouška C
SDK. Archiv zůstává beze změny. Upstream curl stále cílí na C89, takže
podporovaný základní profil je dosažitelný se stávajícím překladačem.
Připnutý recept OpenSSL 3.6.5 naopak vyžaduje GNU make a Perl a historický
strom MINIX stále obsahuje hlavičky OpenSSL 1.0.1p. Pouze čtecí inventura
zaznamená skutečnou verzi OpenSSL v guestu a dostupnost Perlu/GNU make,
aniž by ji vydávala za splnění původních povinných předpokladů.

Kandidát explicitně sestaví statický curl **bez TLS**, se skutečnou
systémovou zlib, bez vláknového resolveru a volitelných externích knihoven
protokolů. Použije nativní dočasný bmake a pkgconf, zachová kontroly volného
místa a izolovaný prefix; nainstaluje upstream SDK a CLI. Metadata a verze
neprokazují TLS ani pkgsrc. Skutečné CLI přenese binární zkušební soubor
přes `file://` (povolen pouze souborový protokol, bez uživatelského curlrc)
a porovná přesné bajty. Oddělený C program se slinkuje s přesnou
instalovanou statickou knihovnou a příznaky `curl-config`; ověří verzi,
zlib a nepřítomnost SSL. URL API a jeden easy handle přenesou celý soubor,
část a opět celý soubor s kontrolou přesných bajtů a pouze souborovým URL.
Žádný síťový požadavek z guestu se neprovádí. Není to HTTPS/OpenSSL 3 ani
kompletní předpoklad libai.

Na hostiteli prošlo přesné sestavení bmake/pkgconf/curl i instalovaný
lokální CLI/C SDK test, také pro soubor s mezerami v cestě. Dotaz na verzi
pomocí dočasného pkgconf funguje; izolovaný hostitelský test bez `zlib.pc`
ale nemohl vyřešit úplnou statickou závislost. Nativní kontrola ji
zaznamená odděleně po potvrzení jádra, bez vymyšleného souboru metadat.
Nativní curl zatím čeká; původní povinné předpoklady C17, SSL, Tk a balíčků
zůstávají. Hostitelská regrese sériového plánu zahrnuje 99 úplných příkazů,
nejvýše 210 bajtů včetně potvrzení.

Cílená [CI #9](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53271955171),
úloha `164974435253`, commit `8889b944b3db9016a5d7de20112e55bd533e17d8`,
potvrdila skutečné nativní statické jádro curl 8.24.0 bez TLS. Prošly
sestavení, instalace, `curl-config`, verze v `.pc`, přesné porovnání
lokálního binárního přenosu CLI i příznaky/překlad/spuštění C SDK a dotaz
na verzi přes dočasný pkgconf (`MINIX_CURL_CORE_STAGED_PREFIX_OK`).
Oddělené vyřešení závislostí selhalo konkrétně na chybějícím `zlib.pc`,
nikoli na překladu curl. Původní povinné předpoklady instalovaného systému
zůstaly neověřené. V guestu skutečně chybí Perl a GNU make a základní
OpenSSL má verzi 1.0.1p. Opakované `__PLUSEQ_TEST+= b: not found` při
sestavení pochází z volitelné zkoušky rychlejšího operátoru `+=` shellu
v upstream `ltmain.sh`, nikoli z chyby C překladače. Tento kód dokumentuje
`_G_HAVE_PLUSEQ_OP=yes` pro podporující shell a jinou neprázdnou hodnotu
pro přenosnou náhradní větev. Nová kontrola jednou ověří skutečný shell
a předá výsledek yes/no témuž upstream sestavení a instalaci; diagnostika
překladače ani testy se nevypínají.

Připnutý recept `devel/zlib` (strom `26353ab1a5d3ea6c843feb1b7202bbf695ea9598`)
obsahuje svoje přesné soubory zlib 1.3.1
(`9942e33600f3dd79bb47144e5731e1d7d18ef72f`) a prázdné `DISTFILES`.
Hostitel archivuje pouze tyto Git objekty s pevným časem a ověří SHA-256.
Nativní izolovaný prefix použije cíl `libz.a` z původního Makefile, jeho
skutečné veřejné hlavičky a statickou knihovnu a shodné substituce
prefixu/verze/cest jako recept na skutečné šabloně `zlib.pc.in`. Nevytváří
falešná metadata ani registraci balíčku. Odmítá přepsání existujících
souborů a ověřuje cestu, verzi a adresáře metadat pkgconf. Dva skutečné C
programy, jeden linkovaný přesnou dočasnou knihovnou a druhý přes příznaky
pkgconf, musí provést kompresi/dekompresi binárního obsahu i zápis/čtení
a odstranění dočasného gzip souboru.

Curl se potom konfiguruje explicitně proti stejnému dočasnému prefixu
zlib místo základního `/usr`. Předchozí lokální CLI/C SDK testy zůstávají,
nově vyžadují zlib 1.3.1 a přímý SDK použije izolovanou knihovní cestu.
Oddělená kontrola úplnosti pkgconf musí vyřešit `libcurl >= 7.62`, vrátit
statické linkovací příznaky a najít dočasné `.pc`. Druhý C program se
přeloží s reálnými příznaky pkgconf a zopakuje přesný lokální přenos celého
souboru/části/celého souboru. Hostitel skutečně sestavil a dočasně
nainstaloval přesné zdroje bmake, pkgconf, zlib a curl; prošel přímý i
pkgconf SDK obou knihoven a curl CLI, bez dynamického importu zlib/libcurl
v CLI a druhém SDK. Přenosná volba shellu již neměla opakovanou diagnostiku
`__PLUSEQ_TEST`. Sériový plán obsahuje 123 úplných příkazů, nejvýše 210
bajtů včetně potvrzení. Nativní zlib a společná úplnost závislostí teprve
čekají; OpenSSL 3, TLS, Tk, C17 a plné instalované pkgsrc nejsou ověřeny.

Cílená [CI #10](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53276980860),
úloha `164990626871`, commit `fbc721c2d8911f1bde55fd3cb1dfadf9794ca51d`,
potvrdila nativní sestavení a dočasnou instalaci přesné zlib 1.3.1 a oba
SDK testy komprese/gzip (`MINIX_ZLIB_CORE_STAGED_PREFIX_OK`). Znovu
sestavený nativní statický curl 8.24.0 bez TLS prošel lokálním porovnáním
CLI a oběma SDK přenosy celého souboru/části/celého souboru se zlib 1.3.1.
Skutečná úplnost dočasných závislostí pkgconf i druhý SDK prošly
(`MINIX_CURL_PKGCONF_STAGED_SDK_OK`). Dřívější nativní zkoušky jader
zůstaly úspěšné. Celá kontrola instalovaných předpokladů správně stále
neprošla; nejde o OpenSSL 3, TLS, Tk, C17 ani instalované pkgsrc.
Změřená přenosná větev libtool měla v CI #10 `libtool append=no` a nula
opakovaných diagnostik `__PLUSEQ_TEST`. Tři `brew: not found` pocházejí
z volitelného upstream hledání testovacích aplikací caddy, h2o a vsftpd
přes Homebrew. V přesném curl 8.24.0 `configure.ac` (řádky 332, 348, 364)
probíhá toto hledání před zpracováním příslušných `AC_ARG_WITH(test-...)`,
takže popsané volby `--without-test-*` počáteční hledání nezabrání. Nejde
o chybu sestavení ani chybějící běhovou knihovnu. Nevytváříme falešný
příkaz `brew` ani neskrýváme diagnostiku.

Dalším skutečným stavebním předpokladem OpenSSL je GNU make 4.4.1 z
připnutého stromu receptu `devel/gmake`
(`e5f3d0589d536f650cd0ccf2f0c0c5a7bf1f1241`). Hostitel stáhne přesný
upstream archiv o 2 348 200 bajtech; ověří zamčený SHA-512, BLAKE2s a
SHA-256 rozbaleného taru. Kontrolní součet má i lokální zkušební zdroj.
Archiv se nemění. Guest použije nový pracovní adresář s kontrolou místa
a dokumentovaný bootstrap `configure` + `sh build.sh` bez předpokladu
předem instalovaného GNU make. Podporovaný prefix g a nepoužití NLS
odpovídají připnutému receptu, pro toto samostatné jádro se vypne Guile a
hodnota receptu `ac_cv_func_getloadavg_setgid=no` zachová neprivilegovanou
instalaci. Skutečně přeložený binární soubor sám spustí `install-exec`;
dočasný `gmake` musí být přesně verze 4.4.1 bez režimu setuid/setgid.
Jde o skutečný nástroj potřebný pro další sestavení, nikoli o registraci
balíčku, kvalifikaci sady patchů pkgsrc či celou upstream testovací sadu
vyžadující Perl.

V novém izolovaném adresáři zkouška požaduje GNU jobserver, shellové
funkce, include konfigurace, wildcard/pattern pravidla, order-only
závislosti, běžné paralelní `-j2` i rekurzivní `$(MAKE)`. Přeloží a
slinkuje dva C zdroje, spustí výsledek, ověří, že nezměněný build není
nutné opakovat ani po změně času order-only adresáře, a změna hlavičky
vyžádá nový překlad a jiný výsledek programu. Záměrně neúspěšný běžný
příkaz v receptu musí selhat a další řádek se nesmí provést. Obě skutečné
hostitelské zkoušky prošly včetně úklidu pracovního adresáře; program má
režim 0755. Nativní ověření čeká; sériový plán má 136 úplných příkazů,
nejvýše 210 bajtů včetně potvrzení. Připnutý recept Perl 5.44.0 má patch
Configure pro MINIX a další závislosti a patche; zůstává samostatným
následujícím předpokladem OpenSSL 3.6.5.

Cílená [CI #11](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53280874468),
úloha `165003068973`, commit `2fceb82b183d63f15f94dec264d90324897ab2a0`,
zopakovala úspěšnou nativní úplnost dočasných závislostí zlib a curl.
Nativní GNU make 4.4.1 se úspěšně nakonfiguroval a jeho upstream bootstrap
přeložil všechny zdroje nativním Clangem 3.6. Configure oznámilo
`posix_spawn`, synchronní selhání spawn a funkční `vfork`; závěrečné
linkování přesto selhalo na chybějícím `confstr` v `src/job.c:2433/2437`.
Instalace ani nativní spotřebitelský test GNU make zatím potvrzeny nejsou.
Původní povinné předpoklady instalovaného systému zůstávají beze změny.

Připnutý GNU make volá `confstr(_CS_PATH,...)` pouze ve větvi
`USE_POSIX_SPAWN`; configure ověřuje `posix_spawn`, nikoli samotné `confstr`,
takže vymyšlená cache hodnota `ac_cv_func_confstr` by chybu neopravila.
Upstream dokumentuje volbu `--disable-posix-spawn`, která zvolí jeho
existující implementaci fork/exec a ponechá běžnou detekci `AC_FUNC_FORK`.
Malá nová zkouška z čtecího média nejdřív přeloží a spustí skutečný běžný
fork/exec/wait; jeho neúspěch je konečná chyba předpokladu. Teprve poté
ověří deklaraci, překlad, linkování a skutečný výsledek
`confstr(_CS_PATH)`. Změřené `no` přidá dokumentovanou volbu; změřené
`yes` ponechá obvyklé automatické rozhodnutí configure. Výsledná hlavička
`USE_POSIX_SPAWN` se zaznamená a po `no` musí být symbol nedefinovaný.
Nenahrazuje se libc ani upstream kód a diagnostika překladače i běhu
zůstává viditelná.

Hostitelská regrese ověřila skutečné dostupné API, řízené selhání linkování
pouze volitelného objektu `confstr` a odmítnutí pokračovat při nefunkčním
základním testu. Skutečný GNU make se sestavil a nainstaloval s běžnou
automaticky zvolenou implementací spawn i s řízeným nedostupným odkazem
na volitelné API, který zvolil dokumentovanou náhradní větev. Oba skutečné
instalované programy prošly shodnou paralelní a rekurzivní zkouškou,
pattern/order-only pravidly, inkrementálním překladem C a kontrolou
přenosu chyby. Běžný hostitelský binární soubor importuje `confstr`,
náhradní neimportuje `confstr` ani `posix_spawn`. Přesný sériový plán
argumentů configure se ověřil pro obě rozhodnutí i cestu s mezerami.
Součet čtecího média zahrnuje novou zkoušku a upstream archiv se nemění.
Plán 140 úplných příkazů zůstává omezený na nejvýše 210 bajtů včetně
potvrzení. Nativní ověření náhradní větve, Perl a OpenSSL 3 zatím čekají.

Cílená [CI #12](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53284849147),
úloha `165015763727`, commit `abde876990386f1bd552f6725ca58f8e05772539`,
potvrdila skutečné nativní jádro GNU make 4.4.1. Základní fork/exec prošel,
nativní `confstr` při linkování chyběl, zvolila se tedy dokumentovaná
náhradní větev upstream a ověřila se ve výsledné hlavičce. Prošel nativní
bootstrap i dočasná instalace; skutečný GNU make ověřil paralelní a
rekurzivní sestavení, pattern/order-only pravidla, inkrementální překlad C
a přenos chyby (`MINIX_GMAKE_CORE_STAGED_PREFIX_OK`). Dřívější nativní
bmake/pkgconf/Tcl/zlib/curl zkoušky se úspěšně zopakovaly. Celá kontrola
instalovaných předpokladů správně stále neprošla; nejde o instalované
pkgsrc ani TLS.

Dalším skutečným stavebním předpokladem OpenSSL je Perl 5.44.0 z připnutého
stromu receptu `lang/perl5` (`6400dd17b0a0e818eb3e0e6c11792b7dac19ef3d`).
Hostitel stáhne přesný upstream CPAN archiv o 21 265 451 bajtech a ověří
zamčený SHA-512, BLAKE2s a SHA-256 rozbaleného taru. Archiv se nemění,
kontrolní součty mají i ochrana soukromého prefixu a dva testovací zdroje.
Upstream INSTALL vyžaduje C89 s minimální podmnožinou C99, nikoli C17;
obsahuje skutečný `hints/minix.sh` a odpovídá aktuálnímu jménu systému
`Minix`. Předem nepoužíváme širokou sadu patchů receptu ani nesouvisející
přepisy nastavení překladače. Nativní Configure zvolí podporovaný
bezvláknový profil se statickou libperl; seznam knihoven pro MINIX
`m crypt c` a cesta `/usr/lib` odpovídají připnutému receptu. Samostatný
prefix Perlu vznikne uvnitř nového většího pracovního adresáře s minimálně
768 MiB volna, nikoli na malém kořenovém oddílu ve stávajícím prefixu.
Hostitelské zdroje/sestavení zabraly přibližně 238 MiB, instalace 66 MiB.
Skutečně ověřený dočasný GNU make je v PATH při Configure, nativním
bootstrapu, sestavení i instalaci.

První skutečné hostitelské Configure odhalilo závažný výchozí stav:
`installscript` zůstalo `/usr/local/scripts` přes soukromý `-Dprefix`.
Sestavení bylo zastaveno před instalací, prefix zůstal prázdný. Opravený
kandidát explicitně nastaví adresáře script/site/vendor do soukromého
prefixu a musí před sestavením i bezprostředně před instalací projít
kontrolou všech vygenerovaných instalačních cest, prázdného prefixu,
neexistence systémového odkazu `/usr/bin/perl` a zvoleného profilu. Trvalá
hostitelská regrese odmítá cesty mimo prefix, průchod přes `..`, systémový
odkaz i opakované použití prefixu. Brání falešnému potvrzení soukromé
instalace a přepsání základních nástrojů guestu.

S opraveným plánem se přesný hostitelský Perl 5.44.0 skutečně sestavil:
nejprve miniperl, potom celý upstream interpret a podporovaná výchozí
rozšíření, a nainstaloval se v soukromém prefixu pomocí přesného GNU make
4.4.1. Oddělená zkouška miniperl ověřila skutečnou verzi, výpočty a seznamy,
hash, binární data a regulární výraz bez instalovaných modulů. Zkouška
instalovaného interpretu ověřuje soukromé nastavení a cesty modulů,
základní moduly potřebné pro OpenSSL (Config, Cwd, FindBin, File::Spec,
File::Path, File::Glob, Getopt::Std, IPC::Cmd, POSIX, Fcntl, IO,
List::Util), skutečná binární souborová I/O a lokální podproces. Vše na
hostiteli prošlo. Přesný připnutý zdroj OpenSSL 3.6.5 se navíc na hostiteli
úspěšně nakonfiguroval tímto instalovaným Perlem; vznikly `Makefile` a
`configdata.pm`. OpenSSL se nepřekládal ani neinstaloval, TLS nebylo
zkoušeno. Nativní zkoušky miniperl a instalovaného nástroje jsou samostatné
a čekají; nejde o celou testovací sadu Perlu, registraci pkgsrc, OpenSSL,
TLS, Tk ani C17. Hostitelská regrese zahrnuje 161 úplných sériových příkazů,
nejvýše 210 bajtů včetně potvrzení, a nativní etapy i celá 120minutová CI
mají omezené časy běhu.

Nativní [CI #13](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53289340261), úloha `165029960913`, přesný commit `f7bccd3ec87ab55fe8e543e112c4da4f96336e75`, zopakovala předchozí etapy, ale selhala u Perlu. První fatální chyba tvorby artefaktu Configure v 11:42:26 UTC byla odmítnutí `s!define\t!define !` MINIX sed v upstream `config_h.SH` (`RE error: trailing backslash`). Configure přesto pokračoval a oznámil `Not re-extracting config.h`; miniperl následně selhal bez definic I8TYPE/U32TYPE/IVTYPE/NVTYPE/Size_t/PerlIO. Dřívější neúspěšná zkouška getenv mezi vlákny měla ošetřený konzervativní výsledek; nainstalovaný nativní základ rovněž hlásil `getentropy() NOT found`, což není důvod k výrobě falešné entropie. Přesný upstream archiv zůstává beze změny. Samostatně kontrolovaná oprava mění právě jeden přesný argument sed generovaného skriptu na doslovný tabulátor POSIX a při chybě sed výslovně končí. SHA-256 původního skriptu `364b1a671bad50bb5a18ac4462260b877b06c9eb6c2cbd4261c774d74ed50689`, po opravě `aa38de30cd9e95b45d77054c8ab88dec33d63dd0911387e2e428c3561e8c7d88`.

Hostitelská regrese extrahuje skutečný skript z ověřeného archivu, modeluje konkrétní odmítnutí pomocí řízeného sed wrapperu, ověří bajtovou shodu úspěšné transformace proti GNU sed a odmítne opakovanou opravu nebo neúspěšnou extrakci. Skutečné hostitelské Configure Perl 5.44.0 s opravou prošlo; reálně vygenerovaná hlavička prošla překladem a během nového C testu typů, velikostí a PerlIO. Nativní harness nově vyžaduje skutečný překlad/běh s vygenerovanou hlavičkou před miniperl. Žádné makro, symbol libc ani odpověď zkoušky není vymyšlená. Sériový model s nezávislými etapami kandidáta OpenSSL pokrývá 193 příkazů, nejvýše 219 bajtů včetně potvrzení. Nativní Perl a OpenSSL nadále nejsou kvalifikované; kontrola instalovaných předpokladů zůstává beze změny.

Nativní [CI #14](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53294383269), úloha `165045771504`, commit `a31a214bd3f80c864cf658fd920cd245221f09c1`: přenosná extrakce hlavičky i skutečný nativní překlad/běh s vygenerovanou hlavičkou prošly. Miniperl dospěl k nativnímu finálnímu linkování a selhal na `util.o: Perl_my_setenv: undefined reference to S_env_alloc`. Upstream Configure při prohledávání syrových symbolů zjistil setenv, ale nezjistil unsetenv; upstream pomocná funkce se překládá pouze bez setenv, ale používá se při absenci unsetenv. Ověřené hlavičky MINIX ve skutečnosti deklarují unsetenv jako `__unsetenv13` a time jako `__time50`. Tentýž log ukazuje nebezpečnou neshodu šířky: vygenerovaný `Time_t=int` předávaný jako `time_t*` (nativní long long), rovněž důsledek vyhledávání syrových symbolů.

Nativní kandidát nově překládá, linkuje a skutečně spouští zkoušku libc přes pravé hlavičky (nastavení a přepsání setenv, skutečné odstranění unsetenv, time zapisující do nativního `time_t` a localtime). Pouze úspěšná zkouška dodá příslušné podporované cache hodnoty Configure a jméno typu `time_t`; nevymýšlí se symbol, implementace ani náhradní řešení. Při nefunkčním rozhraní se zastaví před Configure, nikoliv přechodem k zápisu prostředí s chybnou sémantikou odstranění. Výsledná hlavička musí obsahovat HAS_SETENV/HAS_UNSETENV/HAS_TIME a projít překladem se skutečnou velikostí a kompatibilním ukazatelem `time_t`. Původní archiv i zámek pkgsrc jsou beze změny. Skutečná hostitelská zkouška Linux (time_t=8), Configure, překlad/běh výsledné hlavičky, GNU make miniperl a rozšířená zkouška interpretu (nastavení/odstranění prostředí, time/localtime a záporné násobení/mocnina) prošly. Sériový model 196 příkazů, nejvýše 219 bajtů. Další varování starého Clang u ASSUME a deklarace syscall nejsou touto opravou považována za vyřešená; rozšířený aritmetický test je regrese, nikoli plná kvalifikace interpretu. Je potřeba opakovat nativní CI; neprohlašujeme nainstalovaný Perl ani OpenSSL.

Nativní [CI #15](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53301878543), úloha `165069338189`, přesný commit `ddd7a96582edfd94f202d4aca91718d15231d377`: skutečná nativní zkouška libc přes hlavičky (`time_t=8`), výsledná hlavička, nativní linkování miniperl i upstream Exporter/buildcustomize prošly. Samostatná zkouška interpretu následně selhala na záporné aritmetice, až po úspěchu list/hash/binární/regex/prostředí/čas. Nativní Clang 3.6 varoval u volání `NEGATE_2IV` (mocnina, násobení a další), že zahodí vedlejší účinky ASSUME a `TARGi_iv` není inicializovaná. Předchozí smoke spojoval násobení a mocninu, takže přesný samostatný chybný operátor nebyl znám.

Uzamčený Perl 5.44.0 v `handy.h` definuje ABS_IV_MIN přes NEGATE_2UV obsahující ASSUME, jehož výsledek se předává do ASSUME v NEGATE_2IV. Přesná oddělená makra reprodukovala chybu na skutečném oficiálním Clangu 3.6.2 Linux x86_64 (naměřená SHA-256 archivu `70ff742456459ecad363462c72cba00aaa5473f699da29a2a6125ee7edfb967a`; nejde o nativní MINIX binárku kompilátoru). Oprava mění pouze tuto konstantu na `((UV) -((IV_MIN) + 1) + 1U)`, zachovává stejný výpočet bez přetečení, původní předpoklady NEGATE_2IV/NEGATE_2UV, debug chování i vzorce. SHA-256 původního `handy.h` `d15ace5bc70da8b8beb53cf5aef8796312338a7df8eaea0b5131ec5cb975a666`, po opravě `db3a44ec06e333fa82b128229d59a50d11c4dddb820f19a0466db83212c9f0c6`; archiv beze změny, samostatná kontrolovaná oprava/test.

Skutečné objekty starého Clangu 3.6.2 s původním upstream headerem selhaly na přísné diagnostice uninitialized/assume; s opravou skutečný generovaný hostitelský Perl header prošel překladem `-Werror=uninitialized -Werror=assume`, linkováním hostitelským překladačem a během. Samostatné testy šířek IV 32/64 bit uložily správná znaménková čísla 0,-7,-8,-42,-343, přesné IV_MIN, zpětnou konverzi a rozšíření. Přímé rozšíření neuložené 32bitové minimální hodnoty na long long v umělém x86_64 modelu starého překladače ukázalo samostatnou chybu optimalizátoru navzdory správným bitům IV; skutečně uložené znaménkové výsledky byly správné. Reálný objekt/statické ELF i386 se sestavily, ale hostitel jej neuměl spustit. Nejde proto o obecnou kvalifikaci starého Clangu nebo nativního i386. Moderní hostitelský GCC Configure, celý překlad miniperl i rozšířená zkouška interpretu prošly. Nativní harness nově vyžaduje překlad/běh skutečného headeru pro negaci před miniperl; běhový smoke počítá samostatně násobení a mocninu s konkrétním skutečným/očekávaným výsledkem při chybě, sudou mocninu i obrácené násobení. Sériový model 199 příkazů, nejvýše 219 bajtů. Je nutné nové nativní CI; kontrola nainstalovaných předpokladů a nezávislé etapy OpenSSL zůstávají beze změny.

Nativní [CI #16](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53306937001), úloha `165085217775`, commit `2fd68afaa2ef122fd2acbf41886792fc52f657b3`: opravená nativní zkouška negace, skutečný překlad miniperl a rozšířená zkouška záporné aritmetiky prošly (`MINIX_PERL_MINIPERL_BOOTSTRAP_OK`). Následný plný překlad selhal v ExtUtils/MM_Unix.pm na řádku 2553 s `Unsupported directory function "opendir"`; Configure hlásil `readdir() NOT found` a skutečný pp_open_dir v Perlu se bez HAS_READDIR nebo Direntry_t nepřekládá. Ověřená hlavička MINIX dirent.h deklaruje `opendir` jako `__opendir30`, `readdir` jako `__readdir30` a `readdir_r` jako `__readdir_r30`; vyhledávání syrových neverzovaných symbolů proto nemůže prokázat rozhraní přes skutečnou hlavičku. Ostatní adresářové funkce raw scan nalezl, ale úplný životní cyklus ještě nebyl kvalifikován.

Nová nativní C zkouška vytváří jedinečný dočasný adresář se dvěma známými soubory a podadresářem, otevře a přesně vypíše obsah bez předpokladu pořadí a bez duplicit, ověří EOF, pomocí neprůhledné hodnoty telldir/seekdir zopakuje následující položku, vrátí se na začátek, zavře a znovu otevře přes fdopendir, ověří identitu dirfd/fstat a uzavření převzatého deskriptoru (EBADF). Úklid je omezen na tento soukromý test. Jen skutečný úspěšný překlad/linkování/běh zvolí naměřené upstream cache hodnoty Configure pro dirent, readdir, seekdir, telldir, rewinddir, closedir, dirfd a fdopendir. Neměřená reentrantní API ani náhradní funkce se nezapínají. Výsledná hlavička musí obsahovat skutečný Direntry_t a naměřená makra, ne-void closedir a projít překladem/během s reálnými opendir/readdir/closedir. Samostatný smoke interpretu ověří známé položky, návrat přes cookie, rewind, EOF, zavření/znovuotevření a úklid před plným překladem. Dřívější aritmetické, časové a ostatní kontroly zůstávají.

Skutečné hostitelské ověření proti zamčenému Perl 5.44.0: C zkouška prošla přísným překladem a dvěma běhy bez zbytků; hostitelské Configure i výsledná hlavička prošly; skutečný GNU make miniperl i kompletní plný překlad Perlu včetně rozšíření prošly. Oba skutečné interprety prošly rozšířeným adresářovým i předchozím aritmetickým smoke; plný Perl načetl ExtUtils::MM_Unix a Digest::SHA, ověřil obsah ext a SHA-256 `abc`. Hostitelský překlad nevyužil všechny soukromé instalační argumenty, takže stávající ochrana instalace správně odmítla `/usr/local/scripts`; hostitelská instalace nebyla spuštěna ani se neprohlašuje. Výslovné nativní cíle skriptů a ochrana soukromé instalace zůstávají beze změny. Sériový model 203 příkazů, nejvýše 219 bajtů. Nativní plný Perl, instalovaný prefix, OpenSSL a původní kontrola instalovaného pkgsrc nadále čekají bez změny již kvalifikovaných nesouvisejících jader.

Nativní [CI #17](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53314147381), úloha `165107812365`, přesný commit `bd67b3b34169f798673117c7fd11a569da33e173`: skutečná nativní zkouška adresářů, miniperl i rozšířený spotřebitel prošly; plný překlad postoupil přes dynamické moduly, ale selhal Time::HiRes Makefile.PL (`gettimeofday() NOT found` ve vyhledávání syrových symbolů Configure; `code=6400`, cíl `HiRes.so` chyba 2). Modul důvěřuje existující odpovědi `d_gettimeod` Configure a při nepravdivé hodnotě nezopakoval zkoušku. Přesné hlavičky MINIX používají aliasy gettimeofday/getitimer/setitimer na `__gettimeofday50`, `__getitimer50`, `__setitimer50`, podobně clock_gettime/clock_getres/nanosleep; zkontrolované zdroje nativní libc obsahují skutečné implementace. Nová přímá C zkouška přes veřejné hlavičky ověřuje reálný rozsah a běh nástěnného času, realtime hodiny/rozlišení, 50ms nanosleep a místní intervalový časovač procesu (nastavení/dotaz/zrušení bez doručeného signálu či změny systémového času). Pouze úspěšný skutečný překlad/link/běh povoluje podporované cache hodnoty d_gettimeod/d_nanosleep/d_getitimer/d_setitimer; výsledná hlavička musí obsahovat naměřené funkce a reálné gettimeofday. Žádná náhrada času ani nepodporovaná funkce se nevymýšlí.

CI17 také zaznamenalo neterminální přímou preprocesorovou chybu interního `sys/cdefs_elf.h` při generátoru Errno v 15:45:59 UTC (chybějící __GNUC_PREREQ__), poté cíl Errno skončil. Samostatná přesná oprava upstream generátoru pro MINIX a GCC-kompatibilní preprocesor používá skutečnou překladovou jednotku `<errno.h>` přes existující `-E -dM`, nikoli vrcholové vkládání interních závislých hlaviček, a kontroluje výstupní status preprocesoru. SHA-256 původního `Errno_pm.PL` `97450182335f470cbcaefe6b45d78f6aefe5ece6afd86ce9ee55e79fc071134a`, po opravě `03641281f7fffe332c2fdf24ae22b1758728a9b08e9c882149a1eddad5ef4b02`; archiv beze změny, samostatně kontrolovaná oprava/test. Pod::Man varoval během paralelní přípravy závislostí, že Pod::Simple chybí; jeho cíl se spustil hned poté. Nešlo o terminální chybu; v soukromém profilu je již vypnuta instalace manuálových stránek, oba skutečné moduly musí projít novou zkouškou načtení.

Skutečné hostitelské ověření proti zamčenému Perl 5.44.0: přísná C zkouška času a přesné C errno hodnoty prošly; hostitelský model spouští skutečnou opravenou větev Errno pro MINIX s pravým hostitelským Config/CPP/hlavičkami, vygenerované konstanty odpovídají C a test nehlásí chybu CPP. Hostitelské Configure, miniperl a předchozí rozšířený smoke, plné GNU make sestavení, ochrana soukromých destinací i skutečná soukromá `gmake install` se všemi výslovnými cestami skriptů prošly. Oba plné a instalované interprety prošly Time::HiRes gettimeofday/usleep/nanosleep/clock_gettime/getres/getitimer/setitimer, šesti přesnými errno konstantami a Pod::Simple/Pod::Man; instalovaný smoke prokazuje cesty těchto modulů v soukromém prefixu a prošla i původní zkouška instalovaných základních modulů, lokálního podprocesu/souborů. Nativní harness nově vyžaduje stejnou zkoušku modulů před instalací i opakování z instalovaného prefixu před OpenSSL. Sériový model 211 příkazů, nejvýše 224 bajtů včetně potvrzení. Nativní plný Perl/instalace/OpenSSL a původní kontrola instalovaného pkgsrc nadále nejsou kvalifikované; žádné nesouvisející jádro nebylo změněno.

Nativní [CI #18](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53323413763), úloha `165137171816`, přesný commit `1ea48da6837629cbd9a1fd42e1b425e44fa3059b`: **nativní Perl 5.44.0 dokončil plné sestavení, soukromou instalaci i kvalifikaci instalovaného jádra**. Skutečné zkoušky Time::HiRes/Errno/Pod::Simple/Pod::Man prošly v plném i instalovaném interpretu (gettimeofday/usleep/nanosleep/clock_gettime/getres/getitimer/setitimer a přesné errno konstanty C), ochrana soukromého prefixu, cesty instalovaných modulů, lokální soubory/podproces/jádro prošly (`MINIX_PERL_CORE_STAGED_PREFIX_OK`). Nejde o registrovanou instalaci pkgsrc. Stejný běh pokračoval k nezávisle připnutému OpenSSL 4.1.1: oficiální příprava zdrojů, skutečný nativní Perl Digest::SHA a read-only extrakce prošly; nativní přísný `openssl-posix-build` selhal na deklaraci `strdup` skryté v pouze POSIX jmenném prostoru. Viz [nezávislé poznámky kandidátů](OPENSSL-CANDIDATES.cs.md). Původní kontrola nainstalovaných předpokladů nadále správně neprochází; nativní SDK OpenSSL/TLS zatím nejsou kvalifikovány.
