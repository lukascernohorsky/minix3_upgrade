# ATAPI PIO read progress and retry budget

The primary UEFI ISO job in i386 CI #154 reached the kernel, VFS and ACPI,
then stopped at `Looking for boot CD` / `Trying /dev/c0d2`. The captured
interrupt counters showed ongoing timer and secondary IDE interrupts;
this does not establish which synchronous CD probe operation blocked.

Source inspection identified an independent liveness defect in the
ATAPI transfer loop: successful packet completion with a pending read and
zero requested bytes transferred did not consume the existing error
budget. The loop could issue another packet indefinitely. Count that
case as the existing ordinary error, preserving partial progress, EOF,
the configured maximum error count and the original IRQ/DMA logic. Emit
one fixed diagnostic only when this specific failure exhausts the budget.
No device permissions, timeout increase or bypass is introduced.

The actual extracted production transfer function passes the ordinary
host and UBSan fixture for zero progress, partial/full reads, optional
vector, EOF and cumulative original retry budget. The old function fails
the bounded mock packet inventory (exit 134), the new function passes.
The ordinary taskfile arithmetic and service tests also pass, with real
ELF32 UP/SMP driver objects linked. The standalone ELF32 arithmetic
fixture links but this local executor cannot execute that format; CI
must still execute the actual ELF32 fixture and prove the QEMU ISO boot.
The observed CI #154 cause is not yet asserted to be this liveness defect.

## Česky

Primární UEFI ISO v CI #154 doběhlo do jádra, VFS a ACPI, ale zastavilo se
při hledání CD (`Trying /dev/c0d2`). Přerušení časovače i sekundárního IDE
probíhala; přesné místo blokování synchronního požadavku zatím neznáme.

Při revizi jsme našli samostatnou chybu průběhu: dokončený ATAPI paket bez
jediného požadovaného bajtu nečerpal původní rozpočet chyb, přestože čtení
zůstalo nedokončené. Takový stav nyní využije existující chybovou větev a
limit opakování. Částečné čtení, EOF, IRQ a DMA zůstávají beze změny. Limit
ani oprávnění nezvyšujeme; při vyčerpání rozpočtu vznikne pevná diagnostika.

Skutečný produkční úsek v lokálním testu běžně i pod UBSan prošel. Původní
kód selže na omezeném počtu očekávaných paketů (134), oprava projde.
Objekty ELF32 UP/SMP se sestavily a slinkovaly. Samostatný ELF32 početní
test se slinkoval, ale místní systém jej nespustí; CI nadále musí prokázat
jeho skutečný běh a boot ISO v QEMU. Příčina původního timeoutu v CI #154
není dosud definitivně prokázána.
