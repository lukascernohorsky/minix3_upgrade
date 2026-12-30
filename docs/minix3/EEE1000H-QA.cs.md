# Fyzické ověření ASUS Eee PC 1000H

[English](EEE1000H-QA.md) | **Čeština**

Stav: **TEST NA FYZICKÉM STROJI ZATÍM NEPROBĚHL**. Referenční stable i386:
[CI #123](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747)
(19/19), commit `3375d2bb66db34dcae26431893939b9b385214eb`.
Použij [BIOS USB artefakt](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747/artifacts/17978279830),
nikoli x64 UEFI. Profil Atom N270/2 GiB prošel emulací; skutečný
hardware tím ověřen není. Stáhni artefakt před expirací na GitHubu nebo
použij novější ověřený stable obraz. BIOS USB ZIP má SHA-256
`b3a513cbcdc7a2d7ff4d128e6a8f5f93dc0a178ad32a212118dd02f4c3c9c41a`
(digest archivu GitHub, nikoli raw obrazu) a expiruje 27. 3. 2027.
Pro jiný běh nahraď v celém protokolu číslo CI, commit, identifikátor
artefaktu, kontrolní součet i označení markeru. Nemíchej soubory různých běhů.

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
mkdir /home/minix-qa-123 &&
printf '%s\n' 'MINIX Eee QA #123' > /home/minix-qa-123/marker &&
cat /home/minix-qa-123/marker &&
cksum /home/minix-qa-123/marker &&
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
Časovač LED se nyní spustí při čekající práci, opakuje pouze dosud
neodeslané bajty při volném řadiči a sleduje poslední ACK i s prázdnou
frontou. Rychlé změny LED nahrazují pouze dosud neodeslanou masku;
odeslaný bajt zůstává stejný až do ACK nebo výslovného RESEND. Při chybě čtení či zápisu řadiče, timeoutu nebo chybějící či
neplatné odpovědi se inicializace ukončí místo pokračování s neznámou
hodnotou. Čekající odeslaný bajt zůstává chráněn; automatický reset
zařízení zatím není implementován. Klávesa Pause v přeložené sadě
set-1 nyní generuje stisk a uvolnění až po kompletní šestibajtové
sekvenci, nikoli po neúplném prefixu. Při neodpovídajícím či neplatném
bajtu se neúplný prefix zahodí; následující běžná klávesa či nový
rozšířený prefix se zpracují standardně. Opakované E0 zachová
rozšířenou klávesu, potlačení pomocných Shift bajtů Print Screen i
mapování Ctrl-Break. Pakety myši a potvrzení LED mají nadále oddělené
obslužné cesty.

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

Kandidát ALE L1E obsahuje neaktivní evidenci TX/RX deskriptorů a dokončení,
rozvržení DMA a správu vlastnictví paměti s testovacími callbacky. Příkaz
`ALE_UBSAN=1 ALE_TARGET_COMPILE=1 sh releasetools/test_ale_probe.sh` ověří
funkční testy a skutečné objekty ELF32 UP/SMP a částečné linkování ovladače.
Neaktivuje DMA ani neprokazuje přenos paketů, vlastnictví fyzického zařízení
nebo funkčnost na Eee PC.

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

### Samostatná pozorování USB/HID za běhu (volitelná)

Načítání USB přes BIOS nebo funkční vestavěná PS/2 klávesnice neprokazují
nativní USB/HID službu. Po přihlášení do běžného MINIXu a jen při samostatně
schválené zkoušce zařízení použij obyčejnou kabelovou USB klávesnici a myš;
vestavěnou klávesnici ponech dostupnou. Zaznamenej nezávislé výsledky:

| Pozorování | Výsledek | Evidence |
| --- | --- | --- |
| Externí klávesnice: písmena, číslice a Backspace (bez spouštění příkazů) | NEPROVEDENO | |
| Externí klávesnice: Shift a Caps Lock | NEPROVEDENO | |
| Pohyb a tlačítka myši, pokud je dostupné nativní rozhraní myši | NEPROVEDENO | |
| Stejná USB klávesnice po běžném odpojení a připojení funguje | NEPROVEDENO | |
| Vestavěná klávesnice stále reaguje | NEPROVEDENO | |

Klávesnice reagující pouze v BIOSu neprošla testem za běhu. Chybějící či
nekvalifikované rozhraní označ podle situace NEPROVEDENO nebo SELHALO;
nezapínej experimentální služby jen kvůli zelenému výsledku. Pozorování
nemění sedmietapový instalační záznam. Hotplug USB úložiště sem nepatří.

Samostatný záznam má pořadí přihlášení root, psaní USB klávesnicí,
modifikátory, myš, odpojení/připojení, vestavěná klávesnice:

```sh
sh releasetools/eee1000h-offline-qa.sh record-hid NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
```

Pouze skutečně pozorované výsledky nahraď PASS nebo FAIL. Návratový
kód: 0 = všechny zaznamenané etapy prošly, 1 = selhání, 2 = chybný
nebo rozporný záznam, 3 = neúplný. Úspěch modifikátorů či opětovného
připojení vyžaduje funkční psaní USB klávesnicí. Jde pouze o evidenci,
nikoli test hardwaru ani přijetí instalace.

### Předpoklady přenosu USB2 boot HID (offline)

Společné jádro USB2 boot HID nyní popisuje omezené přerušovací endpointy
pro zjištěnou rychlost low/full/high, samostatný interval a kapacitu pro
IN a volitelný OUT. Připravuje pouze popis bajtů požadavků pro volbu boot
protokolu, klidový režim klávesnice a standardní LED report; změny tlačítek
myši lze odvodit jen mezi úplnými reporty se známým výchozím stavem.
Po výpadku stanoví následující úplný report pouze nový výchozí stav.
Pro hostitelské a ELF32 kontroly spusť
`USB2_UBSAN=1 sh releasetools/test_usb2hcd.sh` a
`sh releasetools/test_usb2_i386_compile.sh`. Profil neodesílá požadavky,
nespouští polling a neposílá nativní vstupní události. Fyzické USB psaní,
modifikátory, myš a opakované připojení zůstávají NOT RUN. Viz
[poznámky ovladače USB2](../../minix/drivers/usb/usb2hcd/README.md).

### Předpoklad virtuálního úložiště VirtIO block (offline)

Pro samostatnou cestu virtuálního úložiště spusť
`sh releasetools/test_virtio_blk_transfer.sh` (volitelně s
`VIRTIO_BLK_UBSAN=1`). Skutečné vstupní funkce ovladače virtio-blk
pro přenos a flush pracují s izolovaným diskem v paměti: zápis a čtení
dvou sektorů, zkrácení čtení na hranici oddílu, přesný přístup k poslednímu
sektoru, EOF/prázdný požadavek a samostatný flush cache. Test nahrazuje
mapování a dokončení fronty; produkční ovladač i samostatný test se
sestaví jako ELF32 v režimu UP a SMP. Na Linuxu schopném spustit ELF32
lze nastavit `VIRTIO_BLK_RUN_ELF32=1` (případně
`VIRTIO_BLK_RUNNER=qemu-i386`) a spustit skutečný 32bitový test s cílovými
hlavičkami.

Nejde o zařízení QEMU, boot MINIXu, fyzický test SATA SSD ani důkaz
trvalého zápisu cache. Pozdější test virtuálního disku musí spustit
MINIX, provést běžný zápis a čtení souboru, sync a ověřit stejný soubor
po restartu z nainstalovaného virtuálního disku.

### Přesný důkaz instalace EFI oddílu z USB na SATA

Sjednocený instalátor USB v režimu `auto`/display sestavuje vlastní
instalační ESP pro běžný kořen na disku a odpovídající konzoli.
Sériový režim USB naopak kopíruje instalační ESP z ISO. Setup zapisuje
přesný vložený obraz a ověřuje každý bajt; souborový systém EFI záměrně
nemění. Samostatně sestavený obraz z ISO proto není referencí pro
instalaci z USB v režimu auto/display.

CI převáží přesný soubor z kořene USB v RAM
`minix_x86_usb_installed_esp.img` společně s USB obrazem v archivu
s kontrolními součty. Kontrola čisté instalace i obnoveného disku
porovnává tento obraz a nadále vyžaduje shodu všech 64 MiB bajtů,
metadata FAT, rozložení MBR/pododdílů a metadata MFS root/home/usr.
Pro odpovídající USB build použij
`sh releasetools/verify_minix_installed_sata.sh SATA.img USB-ESP.img`;
volba `--iso` slouží pouze pro odpovídající obraz z ISO.

Inicializace i8042 nyní kontroluje skutečný příznak hodin druhého portu
místo příznaku vypnutí prvního portu. Po vlastním testu řadiče obnoví
konfiguraci s vypnutými přerušeními a ověří přepnutí hodin AUX, test
rozhraní a odpovědi ze správného zdroje, než nastaví jeho IRQ.
Nedostupný AUX nebo myš nebrání běžné inicializaci klávesnice ani
počátečnímu nastavení LED. Zpracování ACK klávesnice a relativních
paketů myši za běhu se nemění. Modelový test zahrnuje jednokanálový
a funkční dvoukanálový řadič včetně směrování tlačítka a pohybu,
nepřepnuté hodiny, neúspěšný test rozhraní, chybějící odpověď,
nepotvrzení příkazu a ACK z nesprávného zdroje, plus původní regrese.
Produkční objekty UP/SMP mají skutečný částečný ELF32 link.
Nejde o výsledek na fyzickém Eee PC; po bootu ověř klávesnici i touchpad.

### Opakování příkazu LED klávesnice PS/2

Ovladač drží přesný vyslaný bajt příkazu nebo masky LED až do potvrzení.
Opakování dovolí jen platná odpověď RESEND z klávesnicového portu;
bajt pohybu myši, poškozená odpověď ani samotný timeout je nezpůsobí.
Každý bajt lze vyslat znovu nejvýše třikrát. Při vyčerpání limitu
se do nové inicializace ovladače vypne pouze odesílání LED, aby se další
příkazy neposílaly do neznámého stavu klávesnice. Běžné události
klávesnice a myši se nadále zpracovávají.

Model skutečného ovladače ověřuje opakování příkazu a poslední masky,
novější požadavek přepisující předchozí vyrovnávací paměť, selhání
zápisu, oddělení zdrojů, chybné odpovědi a vyčerpání limitu včetně
následujících stisků kláves. Původní úplné kontroly klasifikace,
paketů a inicializace zůstaly. Použij
`PCKBD_UBSAN=1 sh releasetools/test_pckbd_ps2.sh`; kontrolují se
skutečné objekty a částečné ELF32 linky pro UP i SMP. Na fyzickém
Eee PC ještě ověř Caps Lock/Num Lock a běžné psaní; fyzický test
tímto nenahrazujeme.

### Seskupený vstup PS/2 a odložené vyprázdnění řadiče

Sdílená obsluha IRQ přečte nejvýše 32 bajtů z obou zdrojů vstupu.
Potvrzení ACK, RESEND ani spotřebovaný poškozený bajt již neukončí
celou obsluhu. Chyba I/O řadiče zastaví aktuální čtení a naplánuje
jeden pokus po jednom ticku. Opakovaná chyba bez spotřebovaného bajtu
zpracování ukončí místo nekonečného dotazování. Po dosažení limitu
naváže stejný časovač po jednom ticku; na prázdném řadiči se
zastaví a při dalším IRQ nevytváří duplicitní pokračování.
Čekající zápis LED se zkusí až po zjištění prázdného řadiče,
s původními pravidly potvrzování a opakování.

Model skutečného ovladače ověřuje klávesnici, myš, ACK a poškozený
bajt v jednom oznámení, více než dva celé limity bez dalšího IRQ,
přesnou hranici, souběh IRQ s časovačem i chybu čtení s odloženou
obnovou, trvalou chybu a další chybu po skutečném pokroku. Procházejí produkční ELF32 linky UP/SMP a běžné modelové
testy i UBSan. Skutečné doručení IRQ a časování na fyzickém Eee PC
zbývá ověřit.

### Plán periodického čtení USB2 boot HID (offline)

Ověřený vstupní profil boot HID vytváří rozestup a fázi rámců pro
přímé UHCI nebo rozestup, fázi a masku mikrorámců pro vysokorychlostní
EHCI. Delší intervaly než jeden seznam 1024 rámců jsou výslovně
nepodporované, přenos přes překladač transakcí v EHCI hubu zatím
není zahrnut. Skutečné přenositelné jádro prochází 60 036 kombinací
intervalů/fází, odmítnutím chybných vstupů a linky ELF32 UP/SMP
i kontrolou obou datových modelů. Nejde o aktivaci USB čtení ani
doručování vstupu; čeká životní cyklus DMA, nastavení hardwarového
plánovače, test v MINIXu a na fyzickém Eee.

Regrese plánování HID také vytvoří celou CPU mapu 1024 rámců a porovná
ji s absolutním časováním mikrorámců. Nejde o DMA seznam řadiče,
rezervaci přenosové kapacity ani fyzické dotazování HID. Výsledky
hardwarové kvalifikace zůstávají NEPROVEDENO.

Regresní test nyní reprodukuje dlouhou sérii běžných změn Caps Lock
a Num Lock při čekání příkazu či jeho masky na ACK. Čeká pouze poslední
dosud neodeslaný požadovaný stav; při RESEND se již vyslaná maska
nezmění. Také při obsazeném řadiči zůstane jediná nejnovější transakce.
Původní plná fronta zahodila poslední stav a LED zůstaly zastaralé.
Testy skutečné obsluhy IRQ a striktní sestavení objektů i386 UP/SMP
prošly; fyzické LED je ještě potřeba zkoušet.
