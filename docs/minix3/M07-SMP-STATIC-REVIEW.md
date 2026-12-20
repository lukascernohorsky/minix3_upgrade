# M07 – kontrola startu SMP po CI #80

Kontrola vychází z větve `build-e2e` na revizi `7589f4a7` a lokálního spojení relevantních změn z PR #34–43. CI #80 se zastavilo při překladu libsys. Výsledky níže nepotvrzují nativní boot ani příčinu dřívějšího timeoutu ACPI.

## Změny

| PR | Ověřovaná vlastnost |
|---|---|
| #40 M07f | Zápis vektoru BIOS na 0x467 ve formátu offset a segment, kontrola kopírování, INIT a SIPI včetně chyb doručení |
| #43 M07g | Časový limit při přechodu na vlastní zásobník, dokončení inicializace a získání zámku jádra |
| #41 M07h | Vstup na zásobník se liší od připravenosti pro plánovač. Stav READY následuje po inicializaci LAPIC, FPU, časovače a nečinného procesu |
| #42 M07i | Omezené čekání na LAPIC, odmítnutí nulové kalibrace a přetečení, předání chyby volajícímu |

Při selhání signalizace nebo timeoutu požaduje #43 reset. Další CPU nesmí převzít identifikátor opožděného procesoru. Na fyzickém stroji může trvalá závada vyvolat opakované restarty. Nejdříve ověřit na jednorázovém obrazu QEMU s vypnutým automatickým restartem.

## Zbývající nálezy ze statické kontroly

1. **Kalibrace při startu.** V `minix/kernel/arch/i386/apic.c` začíná statické `probe_ticks` na nule pouze jednou. Funkce `apic_calibrate_clocks` při dalším volání může přeskočit měření a použít staré vzorky. Při prvním měření může čekat bez omezení na IRQ 0. Před změnou ověřit směrování IRQ, serializaci a úklid obou obsluh přerušení. Samotné nulování čítače může další CPU zablokovat.
2. **Přetečení při výpočtu frekvence.** Součin `system_hz * lapic_delta` vzniká před dělením ve 32 bitech. Například 60 × 83 333 333 přesahuje 32 bitů. Použít širší mezivýsledek, ověřit rozsah a odmítnout méně než dva vzorky.
3. **Provozní IPI.** `apic_send_ipi` stále čeká na volný ICR a `smp_schedule_sync` v `minix/kernel/smp.c` na potvrzení bez lhůty. Před zavedením timeoutu je nutné ošetřit vlastnictví sdíleného požadavku a pozdní potvrzení. Prostý návrat by mohl umožnit nesprávnou migraci procesu.
4. **Závislost resetu na TSC.** `reset` volá `busy_delay_ms` v `arch_clock.c`. Při úplném zastavení TSC se i tato záložní cesta může zablokovat. Test simulovaného resetu ověřuje vyvolání požadavku, nikoli fyzické provedení.

## Rozsah ověření

Hostitelské testy kompilují vybrané části produkčního kódu s náhradami hardwarových registrů. Prošly samostatně i po spojení. GCC s `-fanalyzer` a `-fsanitize=undefined` prověřilo tyto testovací programy. Nešlo o sestavení celého jádra. Prošly i testy matice QEMU a instalačních archivů bez zápisu na bloková zařízení.

```sh
set -e
for stage in m06c m07c m07d m07e m07f m07g m07h m07i
do
    python3 "releasetools/test_${stage}.py"
done
python3 releasetools/test_qa_minix_runtime.py
sh releasetools/test_setup_sets.sh
```

Po integraci spustit rozšířené CI. Zkontrolovat kompilaci s #34, 1/2/4/8 CPU, hw.ncpuonline proti QEMU, vm-smp-4 a obě varianty vypnutí acpi-poweroff a smp-poweroff-2. Vyžadovat QMP guest-shutdown a zkontrolovat sériový záznam od kalibrace po vypnutí. Chyby startu CPU vyhodnotit odděleně od ACPI S5.
