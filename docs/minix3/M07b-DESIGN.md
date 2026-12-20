# M07b – Zátěžové testy virtuální paměti na více CPU

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Stav první implementace je popsán níže.

## První implementace

Nový režim `/usr/tests/minix-posix/test74 --smp-stress` provede osm kol po čtyřech potomcích nad 128 stránkami. Roura uvolní potomky po vytvoření všech procesů. Každý potomek přepíše vlastní kopii a rodič ověří původní vzor.

Lokální test spustíte z kořene repozitáře příkazem `sh releasetools/test_vm_smp.sh`.

Na hostiteli prošel výřez kódu včetně vynuceného neúspěchu potomka. V QEMU přidat k instalovanému SATA obrazu parametry `--installed --ahci --runtime-check vm-smp --cpus 2 --runtime-memory 512` v test_minix_uefi.py. Opakovat s 1 CPU a dále 2/4/8 CPU při 2048 MiB. Vyžaduje se počet online CPU a MINIX_VM_SMP_OK. Sdílené mapování a další varianty unmap zůstávají otevřené.

## Výchozí stav

`minix/tests/test74.c` pokrývá prefix, neplatné rozsahy a vlastnictví stránek. V `releasetools/test_minix_uefi.py` se počet online CPU a souběžná práce s pamětí kontrolují odděleně.

## Postup po samostatně kontrolovatelných změnách

1. Přidat do test74 režim `--smp-stress` s pevným seedem, počtem procesů a limitem iterací. Každý proces zapisuje vlastní vzor a hlásí první chybný offset. Omezit celkovou alokaci na 64 MiB pro úvodní profil.
2. Přes roury synchronizovat rodiče a potomky po fork. V soukromých mapováních ověřit copy-on-write, u sdílených viditelnost po synchronizaci. Střídat prefix, střed a konec rozsahu s opětovnou alokací.
3. Pro každou kombinaci propojit `--cpus` s novou runtime sondou a ověřit hw.ncpuonline ve stejném hostu. Při nesouladu uložit seed, PID, CPU profil a fázi. Úpravy `minix/servers/vm/region.c` a `pagetable.c` vázat na konkrétní reprodukci.

## Akceptační testy

- [ ] Krátká sada 1 a 2 CPU při 512 MiB, rozšířená 2, 4 a 8 CPU při 2048 MiB. V každém profilu vyžadovat dokončení všech potomků a kontrolu vzorů.
- [ ] Zopakovat `vm-prefix`, `vm-range` a `vm-unmap-ownership`. Po odmítnutém požadavku kontrolovat původní data. U více regionů nepředpokládat transakčnost.
- [ ] V testovacím běhu úmyslně změnit jeden kontrolní vzor a ověřit, že agregace zachytí chybu. Timeout a chybějící potvrzení jsou neúspěch.

## Závislosti a postup při regresi

Jednoprocesorová sada může běžet ihned. Víceprocesorové výsledky podmínit skutečným počtem online CPU. Při chybě zachovat reprodukční test a izolovat změny VM.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Combine the online CPU check and a bounded fork/mapping workload in one guest. Retain the seed and first mismatch for replay. Host test passed with a deliberate worker failure as a negative control. Use --runtime-check vm-smp with --installed --ahci and --cpus. Native SMP and shared-memory tests remain pending.

## Více procesorů po [CI #79](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50621027575)

Všechny tři virtuální stroje dosáhly shellu. Překlad jádra postrádal CONFIG_SMP a výchozí nastavení jádra vypínalo APIC. Rozšířený profil nyní předává sestavení celé distribuce `-V CONFIG_SMP=yes -V CONFIG_MAX_CPUS=8` a používá oddělený klíč obrazů. U sestavení s CONFIG_SMP je APIC implicitně zapnutý. Explicitní `no_apic=1` vypíná i SMP. Běžné jednoprocesorové sestavení zachovává původní nastavení.

Původní smp-2, smp-4 a smp-8 ponechávají PC a AHCI. Vypisují očekávaný i skutečný výsledek hw.ncpuonline a vyžadují přesnou shodu. Samostatný vm-smp-4 ověří také test74 na Q35. Prošla hostitelská matice `python3 releasetools/test_qa_minix_runtime.py`, kontrola syntaxe workflow a čtyři kombinace profilu a opětovného použití nástrojů. Nativní překlad, spuštění dalších CPU a regresní boot jednoho CPU vyžadují nové CI s extended_runtime=true.
