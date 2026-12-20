# M06b – Zprovoznění ACPICA a ověření vypnutí

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Stav první implementace je popsán níže.

## První implementace

Služba zapíše první neúspěšný krok a kód ACPICA. Chybu AcpiGetDevices předává volajícímu. Při nedokončené inicializaci vrací pro IRQ hodnotu -1 a pro mapování mostu ENODEV. Volitelná metoda _PIC si zachovává dosavadní chování.

Lokální test spustíte z kořene repozitáře příkazem `python3 releasetools/test_acpica_init.py`.

Hostitelský test kompiluje části skutečného kódu s náhradou firmware. Prošlo šest vynucených chyb, APIC, PIC a chybějící RSDP. Zbývá nativní sestavení, ověření IPC, mapování a vypnutí.

## Výchozí stav

`minix/kernel/arch/i386/acpi.c` již předává fyzickou adresu RSDP. V `minix/drivers/power/acpi/acpi.c` má inicializace ACPICA několik samostatných kroků. Úspěšné načtení XSDT samo o sobě nedokládá, že služba odpovídá.

## Postup po samostatně kontrolovatelných změnách

1. V `acpi.c` zaznamenat první selhání, název kroku a ACPI_STATUS od AcpiInitializeSubsystem po AcpiInitializeObjects. Příznak připravenosti zveřejnit až po dokončení inicializace a přípravě směrování IRQ.
2. V `osminixxf.c` ověřit párování mapování a odmapování tabulek, zarovnání a konec fyzického rozsahu na i386. Zachovat stávající ABI `machine.acpi_rsdp` a BIOS vyhledávání.
3. Přidat do testu služby neinvazivní požadavek s ověřením odpovědi. Oddělit výsledek od testu vypnutí. Obecné AML ponechat službě, podporu uspání řešit později.

## Akceptační testy

- [ ] `sh releasetools/test_efi_acpi.sh` doplnit o chybné délky, kontrolní součet a nepřístupnou XSDT s platnou RSDT. Očekávat odmítnutí vadné tabulky bez pádu.
- [ ] Na obrazu s `MINIX_EFI_ACPI_SERVICE=1` ověřit `--require-acpi-service`. V samostatném snapshotu spustit `--poweroff` a vyžadovat QMP guest-shutdown. Reset ani časový limit nesmí projít.
- [ ] Vynutit chybu inicializace v testovací sestavě. Ověřit nepřipravený stav služby, diagnostiku a start s původním směrováním PCI, pokud je dostupné.

## Závislosti a postup při regresi

Nezávislé na SMP. M07b využije ověřené tabulky MADT. Při regresi vypnout volitelnou službu a zopakovat BIOS i UEFI boot.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Keep AML in the ACPI service. Check table discovery, service readiness and QMP-confirmed shutdown independently. Host C test covered six failed stages, APIC, PIC and missing RSDP. Native service build, IPC and shutdown still need a guest.

## Kontrola mapování ACPICA

VM vrací u nezarovnaných fyzických adres ukazatel s posunem, zatímco odmapování vyžaduje začátek stránky. OS vrstva proto předává libsys zarovnanou oblast, uchová posun pro ACPICA a při uvolnění obnoví základní adresu. Převádí MAP_FAILED na NULL a ověřuje rozsah před převodem na i386. Hostitelská zkouška `python3 releasetools/test_acpica_map.py` prošla pro 4096 posunů, překročení hranice stránky, přetečení a odmítnutí mapování. Nativní ověření zbývá. Časový limit při vypínání v CI #79 předcházel této změně a jeho souvislost s mapováním nebyla prokázána.

## Vypnutí po instalaci v [CI #79](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50621027575)

Host načetl z konzole UEFI, XSDT a čtyři tabulky. Po posledním příkazu vypršel limit 90 s. Záznam neobsahoval průběh vypínání, takže příčina zůstává otevřená.

Na dočasném obrazu voláme přímo `/sbin/halt -p` s běžnou synchronizací. Tento test ověřuje cestu RB_POWERDOWN, plánování přes `shutdown -p now` tím nepokrýváme. Sériový záznam pokračuje při čekání na QMP. Úspěch vyžaduje SHUTDOWN s důvodem guest-shutdown. Reset, vypršení limitu i vypnutí hostitelem znamenají chybu. Zpráva `ACPI: S5 ready` potvrzuje jen nalezení parametrů. Jádro nově přijme jednoduchý balíček s jednou hodnotou pouze bez PM1b. Skutečný tvar AML v běhu #79 neznáme.

Prošly `sh releasetools/test_efi_acpi.sh` a `python3 releasetools/test_qemu_poweroff.py` na hostiteli. V rozšířeném CI ověřit acpi-poweroff a při chybě porovnat uefi-serial.log s host.log. Fyzický stroj a nativní vypnutí zbývají.
