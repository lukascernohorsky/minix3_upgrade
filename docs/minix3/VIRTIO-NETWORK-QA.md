# i386 isolated VirtIO networking qualification

The existing i386 VirtIO smoke lane configures an IPv4 address and pings the
private QEMU gateway. It remains unchanged by default. The opt-in functional
probe extends it on a fresh, disposable HDD snapshot for both transitional
and modern-only VirtIO PCI. The snapshot is never a physical or shared disk.

## Host preflight

```sh
sh releasetools/test_virtio_network_probe.sh
```

This checks ordinary control flow with mock commands, including failures,
serial framing and the real CLI option parser. It performs no network I/O
and is not evidence that the guest network works.

## Native guest qualification

Reuse the latest verified i386 HDD image and the existing OVMF code and
private variables image for each separate run. Use the existing
`releasetools/test_minix_uefi.py` entrypoint with
`--virtio --virtio-net --virtio-net-functional`. For the modern-only
transport add `--virtio-modern`. Pass the same four arguments required
by the existing harness (HDD image, OVMF code, disposable variables,
output directory), using separate output and variable files.

The opt-in backend uses QEMU user networking with `restrict=on`, a fixed
private IPv4 and ULA IPv6 subnet and an explicit DHCP start address; no
forwarding or public destinations. The default path is unchanged.

The actual guest must:

1. Pass the original static IPv4 gateway ping.
2. Remove that address, obtain the distinct address 10.0.2.42 through
   the built-in DHCPv4 server, confirm the lease and route, and ping
   the private gateway. Release the DHCPv4 client.
3. Configure and ping a static ULA IPv6 gateway, then delete the static
   address. Reject a preexisting address from the test prefix.
4. Use dhcpcd router solicitation with DHCPv6 disabled to obtain a
   usable SLAAC address in the advertised private /64; ping the
   private IPv6 gateway and release the client.

The test uses no external resolver and overrides the normal dhcpcd hook
script with the guest's `/usr/bin/true`. All stages must complete and the
serial transcript must contain `MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK`.
Failure of any stage fails the probe. Existing modern-driver checks
remain required. The opt-in probe has a separate bounded timeout;
other boot/install/runtime deadlines are unchanged.

This is a prepared native test, not yet qualified in QEMU locally.
DHCPv6 stateful address assignment, a guest DHCP server, DNS, TCP and UDP
over the virtual network still require separately controlled private
fixtures and must not be inferred from SLAAC or an IPv4 ping. Physical
Ethernet/Wi-Fi are outside this test.

Reference: [QEMU invocation, user-mode network options](https://www.qemu.org/docs/master/system/invocation.html).

## Selecting the additional CI qualification

The existing full CI continues using both VirtIO legacy and modern
transports. Until this experimental native probe has passed, select the
additional functional check explicitly: set `virtio_network: true` in
a manual workflow dispatch, or include `[minix-network]` in the
integration push commit message. This automatically selects both
VirtIO runtime lanes even without `virtio_runtime`. The two lanes use
the same normal boot checks and add `--virtio-net-functional`.
The actual guest status must confirm DHCPv4, static IPv6 and SLAAC;
the final acceptance gate independently validates the selected plan.
The host fixture controls run before building in all cases. With no
explicit request, existing full/targeted CI behavior is unchanged.

## CI #132 follow-up

Both legacy and modern jobs in [CI #132](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52750317793)
received the actual DHCPv4 offer and lease for 10.0.2.42 from 10.0.2.2
and installed the connected route. Reading the lease with dhcpcd -U then
failed; the reason for the missing lease file has not yet been established.
IPv6 qualification was not reached. The historical dump path now returns
failure on either family's failed read. The guest preflight requires an
existing writable lease directory, rejects a preexisting lease, and verifies
the missing-lease dump fails. The positive probe requires a nonempty actual
lease file, the decoded address and server identifier, the connected route
on the selected interface and private gateway ping. If the decoded lease
advertises a router, its default route must match; otherwise an unexpected
default route is rejected. This respects restricted QEMU networking
without weakening actual connectivity checks. Debug acquisition and
lease-path errors identify the next cause without creating fake leases.
The 23 host-only control-flow fixtures do not establish guest success.

The separate UEFI guard lane also saw an intermittent boot timeout before
login in the partitioned-target refusal scenario (mounted-target refusal
passed). The disposable raw target remained byte-identical. The serial
transcript stopped after boot ramdisk release with a stale scheduler
endpoint warning. That warning is not evidence that the scheduler
check caused the timeout. The boot script now identifies accounting,
each service configuration step and root service configuration before
they begin; its service order and authorization behavior are unchanged.
The 300-second timeout and both refusal checks remain required.

CI #133 confirmed that both VirtIO transports wrote the actual lease and
reached the required nonempty file assertion. Reading by interface still
failed: the dump path discovers the named interface before the daemon opens
its query descriptors. The mandatory active link address query therefore
uses an uninitialized descriptor, so the existing pathname fallback tries
`vio0` instead of the real lease pathname. The matched-interface dump path
now opens only the existing query descriptors, not the routing listener;
explicit filename dumps without a matching interface do not open them.
The normal daemon still opens the listener first and retains all interface
validation. The host test uses inert descriptor stubs and checks both
orders and failure cleanup. Actual DHCP readback and IPv6 remain to be
confirmed in the next guest run.

The two BIOS failures in CI #133 reported the new login-accounting progress
message as a fatal startup error. The boot progress messages now use a
separate prefix, preserving the original fatal classifier, error messages,
service ordering and timeout. The actual classifier is tested against all
14 ordinary progress messages and a real fatal marker following each.

CI #134 proved real DHCPv4 acquisition, decoded lease and gateway ping in
both VirtIO transport modes (`MINIX_VIRTIO_DHCP4_OK`). The following static
IPv6 `ifconfig` command printed usage. The actual libc build selected
`USE_INET6=yes` and IPv6 files but omitted `-DINET6`; consequently the
numeric IPv6 family in getaddrinfo and getnameinfo was compiled out. Restore
the feature flag under the same existing feature condition (explicitly
disabled builds remain disabled). MINIX lwIP has no NetBSD address-selection
policy sysctl, so its libc uses the existing no-policy return rather than
inventing an identifier or querying a nonexistent kernel facility. The
five affected resolver/network source files compile in the native ELF32
model with the restored flag; the default/enabled/disabled Makefile
selection is checked independently. The guest probe reports the exact
static configuration errors and requires a usable address and /64 prefix
before pinging. Real static IPv6 and SLAAC remain unverified until the next
full guest CI; no external connectivity or DHCPv6 has been qualified.

CI #135 again passed the real DHCPv4 checks in both transports. The static
IPv6 configuration command now returned successfully, but the next
usable-address assertion failed. Its captured status was not printed,
so this transcript alone cannot determine the address state. The original
two-second delay is shorter than MINIX lwIP's configured DAD sequence:
three probes at one-second timer intervals and a subsequent tick to mark
the address preferred. The probe now polls the exact /64 address for up
to eight seconds, fails immediately on duplicate/deprecated/detached
status, and prints the final status on failure. It still requires a usable
address and a successful private gateway ping, followed by address removal
and independent SLAAC qualification. DAD and overall guest timeouts are
unchanged. The host fixtures cover deferred completion, persistent
tentative/missing/wrong-prefix addresses, failed status and gateway.
Actual static IPv6 and SLAAC still require guest confirmation.

CI #136 printed the configured usable fd00:6d69:6e69:78::15/64 address
in both guest modes, but the imported awk aborted during the ordinary
POSIX character-class check. Its lexer iterated over 259 internal DFA
slots instead of the non-NUL unsigned-byte domain when calling ctype.
The bound now uses UCHAR_MAX without changing the DFA capacity or the
libc range checks. The host regression links the real lexer and buffer
helpers and checks all 12 character classes, normal and negated, with a
strict byte-domain classifier. The guest probe also requires real awk
character classes before running any network checks. The IPv6 gateway
and SLAAC still need guest confirmation.

CI #137 confirmed real DHCPv4 and static IPv6 (including the private
gateway ping) in both transports. The router advertisements for SLAAC
were received, but the imported dhcpcd deliberately ignored them because
the restricted QEMU network advertises only a Unique Local Address
prefix, without a managed address or a global prefix. The documented
`ipv6ra_accept_nopublic` option is now selected solely in the disposable
probe's temporary IPv6 configuration; neither the daemon source nor the
installed defaults change. The restricted backend, exact ULA /64,
usable address, removal of the earlier static address and successful
private gateway ping are still mandatory. The host fixtures also refuse
a different prefix, wrong prefix length, the old static address and a
duplicate SLAAC address. Actual SLAAC and the complete guest result
remain to be confirmed in QEMU; DHCPv6 and external access are not tested.

CI #138 confirmed DHCPv4, static IPv6 and SLAAC on both VirtIO transports.
The subsequent SCSI scratch I/O failed, so CI #139 added diagnostic
logging in the SCSI service. That run completed the build and ordinary
BIOS/UEFI checks, but both VirtIO jobs timed out before reaching SCSI
(legacy IPv4 gateway ping, modern static IPv6 gateway ping). This does
not establish a SCSI regression or the cause of the network timeouts.

When device qualification is requested, the CI matrix now uses two
independent fresh snapshots per transport: one for Block and restricted
network and one for Block, RNG, SCSI and isolated read-only 9P. The latter
has no virtual NIC. The existing network probe and all guest checks,
timeouts, scratch persistence checks and artifact checksums are retained.
The aggregate acceptance gate requires the exact selected matrix and
successful results for all selected scopes; one failure does not prevent
another scope from collecting its diagnostic evidence. The normal
network-only selection retains two jobs. Host-only planner and gate
fixtures verify the selections; live qualification still requires QEMU.

CI #141 reached the independent SCSI tests on both PCI transports. The
ordinary 4096-byte write returned a completion count of 4204: the
108-byte response plus the outgoing payload. QEMU counts the scatter/
gather data length for both transfer directions. Normalize only that
exact data-out total to the response size; continue checking the cookie,
response, sense, residual, and read coverage. No write retries or changes
to the descriptors are introduced. The host fixture exercises both
completion conventions and real readback of its private memory disk.
Actual guest persistence, 9P and the unrelated network timeouts still
require QEMU qualification.

### CI #143: ordinary gateway ping timeout diagnostics

Both isolated device lanes now passed the actual RNG start/stop cycles,
SCSI write/read/close and independent host scratch persistence, and two
read-only 9P mount/read/metadata/unmount cycles. Both separate network
lanes booted and passed the preceding 41 checks but stopped after the IPv4
ping header. Their QMP snapshots show a running guest, a CPU in idle HLT,
and interrupt activity; the snapshots do not identify the blocked call.
MINIX's existing `ping -v` mode now reports a bounded 24 records per process
for send, poll (including requested milliseconds), and receive entry/result.
The ordinary call order, deadlines, errors and echo reply acceptance do not
change; errno is preserved. The private network fixture uses verbose mode
for IPv4 only, retaining the exact same isolated gateway and strict result
markers. No external traffic or privileged access is added. A quiet run
emits no new diagnostics. This is diagnostic evidence for the next run,
not a demonstrated correction of the timeout.

### CI #144: targeted qualification completed

[CI #144](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52919844901)
finished with all 14 selected jobs successful; 10 optional lanes were
skipped. Both legacy and modern-only VirtIO network jobs completed 113
guest commands and all 115 timing checks, including DHCPv4, static IPv6,
SLAAC and the isolated gateway. Both device jobs completed 60 commands
and all 62 timing checks, including two RNG cycles, SCSI guest write/read/
close and independently verified host scratch persistence, and two
read-only 9P mount/read/metadata/unmount cycles with write/link denial.
BIOS/UEFI boot, the selected installation lanes, aggregate acceptance
and boot-image packaging succeeded. The previous intermittent network
timeouts are not established as permanently resolved.

The release candidate must now pass full qualification: extended
runtime and SMP, clean USB-to-SATA installation, both MBR/GPT
reinstall modes, BIOS USB and display/keyboard checks, both VirtIO
transports and both scopes, and final packaging. On this integration
branch the existing push selectors are `[minix-extended]`,
`[minix-bios-usb]`, `[minix-network]` and
`[minix-virtio-devices]`. No stable/master promotion is justified
by targeted qualification alone.
