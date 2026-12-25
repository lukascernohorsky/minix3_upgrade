# Experimental portable battery metadata

First CPU-only step for future rechargeable control-method battery
support, such as a possible battery in an ASUS Eee PC 1000H. Physical
battery and firmware behavior are not confirmed.

The helper accepts already obtained scalar observations: power unit,
basic state flags, last-full and remaining capacity, present rate and
voltage. It does not evaluate AML methods, probe an ACPI namespace,
access hardware, register a service, control charging, or request any
power-state transition. Caller must independently establish battery
presence, value freshness, and absolute-capacity rechargeable battery
semantics. Percentage-only primary battery reporting is not handled.

Energy and charge capacity units stay distinct (mWh and mAh); no capacity
conversion between the two is inferred. Voltage is independently measured in mV.
Known zero differs from unknown. Out-of-range and unknown observations
remain unreported. The basic battery flow can be idle, charging,
discharging or unknown; critical is an independent observation, not an
action. Idle does not establish AC adapter presence. The optional
percentage is the truncated integer ratio of same-unit remaining to
nonzero last-full capacity, and is omitted when the values disagree.
It is independent of the optional nominal discharge duration described below.

For same-snapshot capacity and strictly positive drain rate in the same
unit system, and only while discharging, a separate helper projects
remaining capacity divided by current drain rate into truncated seconds.
The independent unknown flag distinguishes unavailable time from a known
zero result. Last-full capacity is not needed for this estimate. Charging,
idle, unknown unit/state, missing measurements and zero drain rate do
not yield a duration. This is a constant-rate projection of reported
values rather than measured battery life; it is not an alarm,
a suspend/shutdown criterion, or a guarantee of how long the battery
will last. It follows the factual ratio in ACPI 6.5 section
3.9.3, figure 3.5, without importing upstream implementation code.

An independent nominal charging projection uses the same snapshot only
when charging, with known positive rate and known nonzero historical
last-full capacity that is not less than remaining capacity. It divides
the difference by the current charge rate and truncates to seconds.
The result is a hypothetical constant-rate duration to the historical
last-full value, not a firmware charging target or measured time to
completion. The estimate is omitted for unknown inputs, idle or
discharging, and conflicting capacity values. Known zero at the
historical last-full value is not a declaration that charging is complete.
Actual rate, charge limits and taper may vary. This is local diagnostic
arithmetic using the ACPI 6.5 chapter 10 scalar units, not an ACPI
charging-time operation, request, alarm, or power policy.

The historical last-full/design capacity ratio uses a separately supplied
design-capacity observation in the same known unit system. It is
independent of remaining capacity and flow: unknown or zero design
capacity does not yield a ratio, known zero last-full capacity yields
zero, and observations above 100 percent are retained without clamping.
This truncated historical comparison is not a battery health guarantee,
remaining-life estimate or power policy.

The present-power magnitude helper reports microwatts from a known
present rate in mW, or from same-snapshot mA and known mV observations.
It preserves known zero and does not infer a signed flow, battery
presence or energy capacity. A missing voltage is relevant only for
the current-based observation. This is diagnostic arithmetic, not
an additional hardware measurement or a power-control decision.

The energy-pair helper combines exactly two independently identified
rechargeable pack snapshots reporting mWh. It sums known remaining and
historical last-full energy and computes a weighted percentage; incomplete
measurements, zero historical full capacity, inconsistent measurements or
mAh units do not produce a partial total. The caller establishes separate
pack identity and relevant freshness; distinct pointers cannot prove
identity. The helper does not infer presence, wiring, flow, runtime or
power policy. It accepts no hardware handle.

The [offline battery report](../../../../releasetools/acpi-battery-report/README.md)
shows the same helper results for fixed illustrative snapshots, including
an energy-weighted pair and a mixed-unit pair with unknown combined
values. It accesses no devices and is not installed with MINIX.

Independent implementation follows the factual scalar fields in
[ACPI specification 6.5 chapter 10](https://uefi.org/specs/ACPI/6.5/10_Power_Source_and_Power_Meter_Devices.html)
and was cross-checked against pinned
[NetBSD 11 acpi_bat.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/acpi/acpi_bat.c)
(revision 1.123.4.1). No upstream implementation code is transplanted;
[reference notices](BATTERY-NOTICES.md) preserve the original copyright
and license statements for provenance.

Host-only fixture and actual MINIX-header i386 objects, UP/SMP:

```sh
sh releasetools/test_acpi_battery_metadata.sh
```

With a separate native amd64 header checkout, qualify the same common
source for ELF64 target objects alongside ELF32:

```sh
ACPI_BATTERY_UBSAN=1 sh releasetools/test_acpi_battery_metadata.sh --amd64-tree ../minix-amd64-port
```

The exact amd64 header revision is printed; missing native headers on
i386 are explicitly reported. Neither host fixtures nor target objects
qualify battery hardware, ACPI integration, service operation, charging
or suspend/resume.

For independently identified simultaneous energy-unit pack observations,
`acpi_battery_discharge_pair_rate` provides the summed present discharge
rate in mW if both packs report discharging with positive known rates.
Capacity observations are not required for this sampled rate. The caller
must establish distinct pack identities and simultaneous sampling. It does
not estimate system runtime, account for energy conversion losses or
regulate charging; other power states and mixed units yield unknown.

`acpi_battery_nominal_pair_discharge` additionally divides summed known
remaining energy (mWh) by the positive aggregate discharge rate (mW),
converting to seconds with integer truncation. Unknown remaining energy,
incomparable units or inactive packs produce an unknown result. This
constant aggregate-rate arithmetic is not actual remaining runtime or
a prediction of simultaneous depletion.
