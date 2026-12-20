# Rozšířené testy MINIX 3 v QEMU

[Běh 78](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50597393095)
na revizi 083fde9 prošel včetně reinstalace MBR, režimů GPT R a F,
přesunu disku a ovládání jednoho USB obrazu přes sériovou i obrazovou
konzoli. Automaticky dimenzovaný kořenový systém instalačního média
dostal dalších 96 MiB pro zálohu EFI oddílu. Výsledek se týká QEMU.
Rozšířené testy níže v tomto běhu ještě nebyly.

## Spuštění a vyhodnocení

Pro jeden společný běh vložte do zprávy posledního commitu při pushi do
build-e2e značku `[minix-extended]`. Při sloučení přes GitHub ji vložte do
zprávy výsledného merge commitu. Samotný popis PR nestačí. Pokud je na
výchozí větvi dostupný workflow MINIX clean end-to-end build, lze také
zvolit vstup `extended_runtime=true` pro revizi s touto úpravou.
Obě volby zahrnou kompletní sadu. Běžný push bez značky zachovává
dosavadní rozsah. Značka nerozšiřuje seznam sledovaných větví.

Po instalaci z USB na SATA přibude osm testů nad samostatnými snapshoty.
Každý dostane vlastní kopii proměnných OVMF. Výsledky jsou v artefaktu
minix-build-diagnostics pod extended-runtime/summary.json. U každého
scénáře je host.log a adresář guest s dostupnou diagnostikou. Nenulový
návratový kód znamená chybu. Při chybě instalace nelze testy provést
a závěrečná kontrola odmítne přeskočený krok. Neúplný souhrn po časovém
limitu nelze považovat za úspěch.

| Test | Co se ověřuje |
|---|---|
| static-compile, cxx-compile | Statické sestavení a C++ v hostovaném systému |
| parallel-vm | Souběžná práce s virtuální pamětí |
| service-refresh | Čtení z urandom před a po řízeném obnovení služby random přes RS |
| acpi-poweroff | Vypnutí vyžádané hostovaným systémem potvrzené přes QMP |
| smp-2, smp-4, smp-8 | Počet aktivních CPU podle hw.ncpuonline |

Řízené obnovení služby nepokrývá neočekávaný pád. Test SMP nekontroluje
výkon ani stabilitu při dlouhodobé zátěži. Testy neověřují fyzický hardware.

## English operator notes

Run the host tests from the repository root with
`python3 releasetools/test_qa_minix_runtime.py`. They mock guest execution.
For a full CI run with eight extra guests, include `[minix-extended]` in the
final push commit message on build-e2e, or select extended_runtime when
manual dispatch is available. The branch must contain this workflow.
No extra push trigger is added. Full mode builds fresh images and can reuse
the toolchain unless clean is selected.

For local execution use an installed serial-capable SATA disk, the prebuilt
UEFI HDD, matching OVMF firmware and a new output directory. Set the four
input paths before running this example.

```sh
MINIX_TEST_HEADLESS=1 python3 releasetools/qa_minix_runtime.py \
  --additional-only --smp "$SATA" "$HDD" "$CODE" "$VARS" ./extended-results
```

Omit --additional-only to also check VM prefix, invalid ranges, unmap
ownership, ldd, compiler version, compilation and isolation. The additional
set checks static and C++ compilation, parallel VM, controlled RS driver
refresh, guest shutdown and online CPU counts at 2/4/8 vCPUs. It leaves
ACPICA service and VirtIO checks opt-in. The runner records each exit code
in summary.json and continues after guest failures. Inspect per-case
host.log and guest diagnostics in minix-build-diagnostics/extended-runtime.
A skipped required step or failed probe fails acceptance. The 180-minute
job limit still applies. CI 78 predates these eight additional probes.
