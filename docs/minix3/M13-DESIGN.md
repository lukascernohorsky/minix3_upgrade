# M13 – Velké disky a nativní 4KiB sektory

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

## Výchozí stav

`minix/include/minix/gpt_layout.h` má MINIX_GPT_SECTOR nastavený na 512. `minix/commands/gptsetup/gptsetup.c`, `cdprobe`, libblockdriver a instalátor musí interpretovat stejné jednotky. Rozšíření počtu LBA samo o sobě neřeší 4Kn.

## Postup po samostatně kontrolovatelných změnách

1. Sepsat pro každý ovladač jednotky kapacity, I/O offsetu a počtu bloků. Zavést společný popis logické a fyzické velikosti sektoru a celkové kapacity. Při neznámé geometrii odmítnout zápis. Zachovat původní IPC volání pro starší klienty.
2. Přidat kontrolované převody LBA na bajty a zaokrouhlení velikostí bez přetečení. Rozlišovat 512n, 512e a 4Kn. VirtIO kapacitu vyjádřenou v jednotkách 512 B převádět samostatně.
3. Nejdříve parametrizovat čtení GPT. Ochranný MBR číst v prvních 512 bajtech logického bloku, primární GPT v LBA 1 a záložní na konci zařízení. CRC pole záznamů počítat bez zarovnávací výplně. Ověřit obě kopie a všechna rozmezí.
4. Až po ověření čtení upravit gptsetup, nezávislý parser obrazů a setup. Prověřit adresovatelnost MFS, mkfs, fsck, FAT/ESP a EFI loaderu. Do té doby ponechat limity instalátoru a odmítat neověřené zápisy.
5. Ověřit velké GPT disky nejprve s malými oddíly ve vysokých LBA. Samostatně vyhodnotit maximální velikost jednoho souborového systému. Původní editor MBR ponechat omezený.

## Akceptační testy

- [ ] Na řídkých obrazech pod a nad 2 TiB ověřit 512 B i 4096 B logické bloky s nezávislým výpočtem offsetů. Zahrnout poškozenou záložní tabulku, překrytí, neúplný blok a přetečení součinu.
- [ ] Při odmítnutí změny porovnat obsah obou GPT oblastí a kontrolní značky mimo cílový oddíl. Rozlišit chybu zařízení od chybné geometrie.
- [ ] Na podporovaném emulovaném řadiči ověřit skutečně hlášenou velikost bloku, přístup za hranici 2 TiB a opětovné připojení po restartu. Zopakovat instalační scénáře GPT R/F pro každou povolenou geometrii.

## Závislosti a postup při regresi

Čtecí část může začít samostatně. Pro NVMe navázat na M12, pro USB vyžadovat odpovídající podporu příkazů pro velkou kapacitu. Při regresi zachovat čtení ověřených 512B disků a zablokovat nové zápisové profily.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Separate logical sector size, disk capacity and filesystem limits. Validate read-only GPT first and enable writes only for independently verified geometries. This proposal changes documentation only. The acceptance checklist above is pending.
