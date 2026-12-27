# Fyzické ověření ASUS Eee PC 1000H

[English](EEE1000H-QA.md) | **Čeština**

Stav: **TEST NA FYZICKÉM STROJI ZATÍM NEPROBĚHL**. Referenční stable i386:
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
(19/19), commit `d09b02788905222dfb03b734664ea35222aa2b03`.
Použij [BIOS USB artefakt](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133),
nikoli x64 UEFI. Profil Atom N270/2 GiB prošel emulací; skutečný
hardware tím ověřen není. Stáhni artefakt před expirací na GitHubu nebo
použij novější ověřený stable obraz.

## A. Pouze start, bez instalace

1. Zaznamenej datum, CI/commit, verzi BIOSu, RAM (2 GiB), skutečný režim
   řadiče a velikost disku. Neměň firmware ani režim SATA. Ze stávajícího
   systému lze získat lokální inventuru `lspci -nn`, `lsusb` (Linux)
   nebo `pciconf -lv`, `usbconfig list` (FreeBSD 15.2-RELEASE nebo
   novější); před sdílením odstraň sériová čísla a MAC adresy.
2. Rozbal `minix_x86_usb_bios.img.gz` a porovnej SHA-256 raw obrazu
   s odpovídajícím řádkem v `SHA256SUMS.raw`. Použij prázdnou USB flashku,
   nezávisle ověř model a velikost, důvěryhodným nástrojem zapiš raw obraz
   na celé USB a ověř zápis. Vybraná flashka se tím smaže. Pokud možno
   odpoj ostatní disky.
3. Na Eee zvol Legacy BIOS USB. Ne x64 UEFI. Vyber skutečný režim řadiče
   v menu (IDE kompatibilní režim byl ověřen v QEMU; fyzické AHCI zatím ne).
4. Ověř obraz, vestavěnou klávesnici, přihlášení root a příkazy:

   ```sh
   id -u
   uname -a
   sysctl -n hw.ncpuonline
   mount
   ```

   Očekáváme UID 0 a MINIX i386; zaznamenej skutečný počet CPU (1/2),
   připojení RAM-root a zařízení. Nespouštěj `setup` ani neměň oddíly.
   Při selhání vyfoť poslední viditelnou zprávu a zaznamenej etapu.

## B. Výslovně schválená instalace na prázdný SATA SSD

Pokračuj až po úspěchu A a po výslovném potvrzení, že samostatné prázdné
SSD lze smazat. Žádná existující data ani další připojené disky. Zkontroluj
seznam disků v instalátoru a skutečnou kapacitu; nepředpokládej číslo
zařízení. Při nejasnostech skonči.

Vývojový ovladač `at_wini` pro režim kompatibility ATA/IDE nyní zachovává
48bitové LBA adresy a přijímá logické sektory 512 bajtů (včetně 512e);
nativní 4Kn odmítá, aby nedošlo k přístupu s chybnou velikostí sektoru.
Offline testy neprokazují podporu AHCI, fyzického SSD, oddílů, souborového
systému ani instalace nad 2 TiB. Ověř skutečný režim řadiče a kapacitu.

Nabootuj ověřené BIOS USB a použij nativní menu `setup`, nikoliv volby
určené pouze pro UEFI (`-E`, `-G`, `-U`). Postupuj podle
[návodu k instalaci](INSTALL.cs.md). Zaznamenej vybraný disk/oddíl
a varování. Před vyjmutím USB normálně vypni počítač dokumentovaným postupem.

## C. Samostatný start z SSD a zachování dat

Po vypnutí odpoj USB a nastartuj jen z SSD. Zopakuj příkazy z A; příkazem
`mount` ověř, že root, /usr a /home jsou na zamýšleném SSD, ne na USB
nebo RAM-rootu. Jen na nově instalovaném samostatném SSD vytvoř novou
QA složku (pokud už existuje, skonči):

```sh
mkdir /home/minix-qa-117 &&
printf '%s\n' 'MINIX Eee QA #117' > /home/minix-qa-117/marker &&
cat /home/minix-qa-117/marker &&
cksum /home/minix-qa-117/marker &&
sync
```

Při neúspěchu kteréhokoli příkazu skonči. Zaznamenej součet před samostatným `shutdown -r now`. Po restartu pouze z SSD zopakuj `cat` a `cksum`, porovnej s původním.
Ve výchozím testu neprováděj přeinstalaci ani formátování.

## D. Zachování zdrojového USB a evidence

Porovnej SHA-256 původního raw souboru před/po testu. Při čtení fyzické
USB flashky porovnávej jen prefix odpovídající původní délce raw obrazu,
ne celý větší disk. Neprovedený readback označ NEPROVEDENO. Historická
UEFI reinstalační ověření nepotvrzují fyzický BIOS reinstall.

| Etapa | Výsledek (PROŠLO / SELHALO / NEPROVEDENO) | Evidence |
| --- | --- | --- |
| Kontrolní součet a zápis USB | NEPROVEDENO | |
| BIOS boot, obraz, klávesnice | NEPROVEDENO | |
| Root login, i386, RAM-root | NEPROVEDENO | |
| Výslovně schválená instalace na prázdné SSD | NEPROVEDENO | |
| Start pouze z SSD a správné mounty | NEPROVEDENO | |
| Obsah a součet značky po restartu | NEPROVEDENO | |
| Zachování zdrojového USB | NEPROVEDENO | |

Další kvalifikace USB HID, sítě, zvuku a touchpadu vyžaduje samostatné
schválené fyzické testy; samotná inventura nedokazuje funkčnost.

Aktivní standardní ovladač klávesnice/myši PS/2 odděluje klasifikaci bajtů
i8042 od dekódování relativního tříbajtového paketu. Zachovává devítibitový
pohyb se znaménkem až do -256, potlačí pohyb jen přetečené osy a zachová
druhou osu i změny tlačítek. Bajt pohybu AUX 0xfa již nespolkne jako
potvrzení příkazu LED klávesnice. Chybná parita, timeout nebo selhané čtení
zahodí dotčený neúplný paket; při selhání zápisu zůstane příkaz LED ve
frontě pro další kontrolu. Orientace relativních os se nemění.

Regresní test s napodobenými přerušeními a sestavením skutečných
objektů ovladače i386 UP/SMP spustíš příkazem
`sh releasetools/test_pckbd_ps2.sh`; pro hostitelský UBSan použij
`PCKBD_UBSAN=1`. Nedokazuje funkčnost fyzického PS/2 zařízení Eee,
absolutního režimu Elantech ani vícedotykového ovládání. Při samostatném
fyzickém testu zaznamenej souvislý pohyb, levé/pravé kliknutí a změnu LED
klávesnice při pohybu touchpadu; nesmí vzniknout skoky kurzoru ani
zaseknutá tlačítka.

Aktivní čtení směrování PCI přerušení ACPI nyní ověřuje celý buffer
`_PRT` dodaný ACPICA ještě před vyhodnocením odkazovaných zdrojů,
kontroluje plnou 64bitovou adresu před výběrem PCI zařízení a zveřejní
výsledek `_CRS` až po úspěšném dokončení čtení zdrojů. Konfliktní či
nezjištěné trasy jednotlivých funkcí pro stejné zařízení/pin se v současném
IPC rozhraní bez čísla funkce označí za nedostupné; dosavadní PCI swizzle
a záložní hodnota firmwaru zůstávají beze změny. Režim PIC nebo chybějící
PCI root nevytváří domnělou IRQ 0. Podrobnosti jsou v
[poznámkách ke směrování](../../minix/drivers/power/acpi/PCI-ROUTING.md).
Příkaz `sh releasetools/test_acpi_pci_prt.sh` (volitelně s
`ACPI_PRT_SANITIZE=1`) ověří hostitelské testy a skutečné objekty i386,
nikoli fyzickou tabulku ACPI, zapojení IRQ, Ethernet ani SATA na Eee.

Izolovaná diagnostika Atheros L1E `ale_probe` nyní čtením zpět ověřuje
skutečně vypnuté TX/RX fronty, completion mailboxy, MAC a masku přerušení
před i po časově omezeném čekání na klid. Odmítá ztracené zápisy,
nedostupné registry a opětovnou aktivaci; ověřuje obnovu PCI command
registru. Příkaz `ALE_UBSAN=1 ALE_TARGET_COMPILE=1 sh releasetools/test_ale_probe.sh`
spustí test napodobených registrů a skutečných objektů i386 UP/SMP.
Diagnostika zůstává ručně spouštěná, bez síťového rozhraní: nejde o DMA,
přenos paketů ani fyzickou kvalifikaci AR81xx. Nejdříve ověř skutečné PCI ID
podle [poznámek k diagnostice](../../minix/drivers/net/ale_probe/README.md).
TX jádro navíc připravuje skutečné 16bajtové popisovače podle NetBSD,
rezervuje tři položky fronty a odděluje připravenou dávku od nezávisle
potvrzeného zveřejnění. Kontrola dokončení uvolňuje pouze metadata celých
publikovaných paketů. Hostitelský test ověřuje všech 41 760 kombinací indexu
ve frontách o 32, 256 a 1020 položkách; nejde o běh hardware TX ani ověření
vlastnictví DMA.
RX jádro dekóduje skutečný stav RRS a globální sekvenci ze stabilních CPU
kopií. Ověřuje 3 046 kombinací délky a hranice producenta, označené krátké
chybné rámce, neúplné a zastaralé vzorky i přechod dvou stránek s maximálním
přesahem. Obnova neaktivní stránky vyžaduje nezávislé potvrzení vlastnictví,
potvrzení zveřejnění a monotónní identifikátory i po ověřeném resetu.
Nejde o kvalifikaci skutečného příjmu ani vlastnictví DMA paměti.
Plán DMA navíc ověřuje šest zarovnaných mapovaných oblastí, společné
adresové okno (nativní i386 výhradně 32bitové adresy), nepřekrývání,
nezávislá potvrzení vlastnictví a generace resetu i čistá metadata TX/RX.
Přesné pořadí dvanácti registrů je pouze datový plán: žádný skutečný
RXF_VALID, DMA load, bus mastering, aktivace MAC/front či IRQ. Všech 248
povolených velikostí fronty a napodobená sekvence registrů prošly
hostitelským testem; fyzické DMA a síť čekají na další kvalifikaci.
Neaktivní přípravná vrstva omezuje abstraktní operace na devět
32bitových zápisů rozložení a ověřuje stejnou generaci, klid a readback
každého zápisu i celého rozsahu. Zachovává záznam pro zpětné obnovení
původních hodnot, odmítá aktivační zápisy a zastaví se při konfliktu.
Test 99 chybových případů používá pouze napodobenou sběrnici; MINIX
probe nemá tuto vrstvu připojenou ke skutečnému zařízení.

Volitelná offline kontrola: `sh releasetools/verify_minix_artifact.sh /cesta/minix_x86_usb_bios.img /cesta/SHA256SUMS.raw`. Přijímá běžné raw soubory, nikoli zařízení.

Offline souhrn stavů USB2 hubu rozlišuje nedostupná pozorování od pozorovaného
odpojeného portu. Nejde o živou enumeraci ani důkaz funkčního USB úložiště Eee PC.

Již pořízený zpětný výpis USB uložený jako běžný soubor ověř proti
původnímu obrazu bez započítávání nevyužité kapacity:

```sh
sh releasetools/verify_minix_usb_readback.sh minix_x86_usb_bios.img SHA256SUMS.raw readback.raw
```

Příkaz nejprve ověří původní obraz a potom porovná každý jeho bajt se
začátkem zachyceného souboru. Krátký či odlišný záznam, odkaz na tentýž
zdrojový soubor a chybu čtení odmítne. Data za délkou obrazu ignoruje.
Neotevírá skutečné USB zařízení a nemůže určit původ zachyceného souboru.
PASS pro zachování zdroje zapiš až po nezávislém ověření původu záznamu.

### Offline kontrola a ruční záznam

`sh releasetools/eee1000h-offline-qa.sh artifact minix_x86_usb_bios.img SHA256SUMS.raw`
ověřuje extrahovaný BIOS obraz bez otevírání USB či SSD zařízení.
Kontroluje kontrolní součet SHA-256 a očekávané rozložení MBR pro legacy
BIOS: neprázdný spouštěcí kód, signaturu MBR, jediný aktivní oddíl MINIX
(typ 0x81, začátek v sektoru 32) a délku oddílu odpovídající velikosti
souboru. Samotný shodný součet toto rozložení neprokazuje. Ani jedna z
kontrol neověřuje obsah MFS, schopnost bootovat či kompatibilitu hardwaru.
`sh releasetools/eee1000h-offline-qa.sh preflight --amd64-tree ../minix-amd64-port`
spouští pouze lokální CPU testy. Následující příkaz zaznamenává ruční pozorování;
PASS zadejte teprve po skutečném ověření každého kroku:

```sh
sh releasetools/eee1000h-offline-qa.sh record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
```

Pořadí polí: obraz/zápis, BIOS boot, root login, instalace, boot z SSD,
zachování markeru a zachování USB zdroje. Návrat 0 znamená všechny ručně
zadané PASS, 1 zaznamenané selhání, 2 neplatný či nekonzistentní vstup,
3 neúplný záznam. Skript neověřuje skutečný hardware.

| Očekávaná reference (potvrdit přesné zařízení) | Pozorovaný vendor/product nebo UNKNOWN | Datum/důkaz | Funkční stav |
|---|---|---|---|
| Intel Atom N270, 2 GiB RAM | UNKNOWN | — | NOT_RUN |
| Intel 945/GMA950 VGA | UNKNOWN | — | NOT_RUN |
| ICH7-M SATA | UNKNOWN | — | NOT_RUN |
| EHCI/UHCI USB2 | UNKNOWN | — | NOT_RUN |
| Atheros Ethernet | UNKNOWN | — | NOT_RUN |
| Ralink WLAN | UNKNOWN | — | NOT_RUN |
| Intel HDA / Realtek ALC | UNKNOWN | — | NOT_RUN |
| Elantech PS/2 touchpad | UNKNOWN | — | NOT_RUN |
| ACPI baterie/víko/teploty | UNKNOWN | — | NOT_RUN |

Identifikace zařízení není důkaz funkčního ovladače. Do sdílených záznamů
neuvádějte sériová čísla ani MAC adresy.

### Regrese návratového kódu offline reportů

Kontroly reportů Ralink, Elantech, ACPI baterie/platformy, HDA a USB2 audio
musejí uznat pouze úspěšný příkaz s očekávaným výstupem. Samotné
porovnání shellu či filtr výstupu může omylem přijmout správný text
vypsaný neúspěšným příkazem. Každá kontrola nyní nejprve ověřuje
návratový kód, teprve poté porovnává či filtruje text. Původní očekávané
hodnoty a případy neplatných argumentů zůstaly zachovány. HDA vydá
marker úspěchu až po posledních zkouškách zesilovače.

Stávající offline testy ovladačů spouštějí
`releasetools/test_report_success_status.sh` nad skutečnými přeloženými
reporty v normálním režimu i s UBSan. Jednorázový wrapper po úspěšném
skutečném výstupu vrátí chybu 73; kontrola musí zachovat přesně tento
kód a wrapper doložit, že chybu vložil. Samostatně se prověřují i pozdější
filtrované výstupy HDA/ACPI a profil USB2 audio. V lokální negativní
kontrole všech šest původních skriptů chybně přijalo neúspěšný návrat.
Všech šest opravených reportů a devět vložených selhání prošlo v každé
konfiguraci (30 lokálních případů). Nejde o ověření fyzického hardwaru.

Neaktivní test životnosti ALE alokací ověřuje šest celých oblastí, pořadí
nulování a synchronizace, zpětný úklid při chybě a nevratné zadržení paměti
před exportem adres do skutečného plánovače. Interní VM DMA lease umožňuje
jen jednu oblast do 64 KiB na BDF bez IPC pro ovladač, zatímco každá RX
oblast potřebuje po zaokrouhlení 200704 B. `alloc_contig`/`free_contig`
nepotvrzují zachování paměti po zániku vlastníka ani vyprázdnění DMA.
Test neprokazuje skutečný alokátor, aktivaci zařízení, síť ani fyzický test.

Starší USB mass-storage služba nyní ověřuje i konečné LBA u READ/WRITE(10),
bezpečné dekódování kapacity s horním bitem a kontrolu BOT stavu proti
skutečné délce přenosu. Neúplný pevný přenos nesmí být úspěšný; odpovědi s
alokovanou délkou zachovávají význam platného prefixu a residue. Kratší
skutečné URB stávající transport nadále odmítá. Hostitelské/UBSan testy a
sestavení objektů i386 neprokazují fyzický USB boot či podporu řadiče.

Enumerace starší USB storage služby sdílí skutečný dekodér USB2/BOT:
přesně jedno rozhraní, výchozí alternativa, celá konfigurace, platné bulk
endpointy a velikosti paketů, společné zveřejnění dvojice až po kontrole.
Dosavadní limit 128 B zůstává; neúplná konfigurace a selhání požadavku
zanechají oba endpointy neplatné. Napodobený řídicí přenos a sestavení i386
nenahrazují fyzický test USB bootu ani řadiče.

Starší USB storage zpřístupňuje pouze skutečně kódovaný rozsah LUN0,
uchovává kapacitu READ CAPACITY mimo měnitelnou geometrii oddílů, kontroluje
meze každého otevření a přenosu a opravuje konvenční CHS. Po odpojení
zneplatní oddíly a kapacitu; stará otevření se musí uzavřít před přijetím
nového média. Napodobené úspěšné URB se ověřují proti generaci připojení.
Nejde o kvalifikaci rušení čekajících DDEKit přenosů nebo fyzického hotplug;
regresní přenosy probíhají jen v paměti, skutečný disk nebyl použit.
