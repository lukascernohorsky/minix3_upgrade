#!/bin/sh
# Run only inside the disposable, restricted QEMU network snapshot.
set -eu
umask 077
case "${1-}" in
  uefi[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
  *) echo "network probe: invalid snapshot marker" >&2; exit 1 ;;
esac
case "$1" in *[!a-z0-9]*) exit 1 ;; esac
for tool in ifconfig dhcpcd ping ping6 route awk grep sleep; do
    command -v "$tool" >/dev/null || exit 1
done
test -x /usr/bin/true
# Actual installed awk must expand POSIX byte classes without aborting.
printf 'a 1\n' | awk '$1 == "a" && $2 ~ /^[[:digit:]]+$/ && /[[:space:]]/ {ok=1} END {exit !ok}' || {
    echo "network probe: native awk character-class check failed" >&2
    exit 1
}
interfaces=$(ifconfig -l)
set -- $(printf "%s\n" "$interfaces" | tr ' ' '\n' | grep -v '^lo[0-9]')
test "$#" -eq 1
nic=$1
case "$nic" in *[!a-zA-Z0-9]*|'') exit 1 ;; esac
work=$(mktemp -d /tmp/minix-net.XXXXXX)
family=
cleanup()
{
    if [ -n "$family" ]; then
        dhcpcd "$family" -k "$nic" >/dev/null 2>&1 || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
fail()
{
    echo "MINIX network functional probe failed: $*" >&2
    exit 1
}

# The disposable image must start without a cached DHCPv4 lease.
dbdir=/var/db
test -d "$dbdir" && test -w "$dbdir" || fail "DHCPv4 lease directory unavailable"
lease_file="$dbdir/dhcpcd-$nic.lease"
test ! -e "$lease_file" || fail "unexpected existing IPv4 lease"
if dhcpcd -4 -U "$nic" > "$work/missing-dump" 2>&1; then
    fail "missing lease dump reported success"
fi

# The existing legacy check already installed 10.0.2.15 statically.
# Remove it and use a deliberately different address from QEMU DHCP.
ifconfig "$nic" inet 10.0.2.15 delete
current=$(ifconfig "$nic" inet)
if printf "%s\n" "$current" | grep -Eq 'inet[[:space:]]+10\.0\.2\.(15|42)([[:space:]]|$)'; then
    fail "unexpected IPv4 address before DHCP"
fi
cat > "$work/v4.conf" <<'CFG'
noipv4ll
noipv6
script /usr/bin/true
CFG
family=-4
dhcpcd -4 -d -w -t 25 -f "$work/v4.conf" "$nic" || fail "DHCPv4 acquisition"
current=$(ifconfig "$nic" inet)
printf "%s\n" "$current" | grep -Eq 'inet[[:space:]]+10\.0\.2\.42([[:space:]]|$)' || fail "DHCPv4 interface address"
if ! test -s "$lease_file"; then
    ls -ld "$dbdir"
    ls -l "$lease_file" 2>&1 || :
    fail "DHCPv4 lease file absent or empty"
fi
dhcpcd -4 -U "$nic" > "$work/lease" || fail "DHCPv4 lease read"
grep -Eq "^ip_address=['\"]?10\.0\.2\.42['\"]?$" "$work/lease" || fail "DHCPv4 lease address"
grep -Eq "^dhcp_server_identifier=['\"]?10\.0\.2\.2['\"]?$" "$work/lease" || fail "DHCPv4 lease server"
current=$(route -n get -inet 10.0.2.2) || fail "DHCPv4 connected route"
printf "%s\n" "$current" | awk -v nic="$nic" '$1=="interface:" && $2==nic {found=1} END{exit !found}' || fail "DHCPv4 route interface"
# A restricted user network can omit the router DHCP option. Verify the
# actual decoded lease rather than inventing a default route.
if grep -q '^routers=' "$work/lease"; then
    grep -Eq "^routers=['\"]?10\.0\.2\.2['\"]?$" "$work/lease" || fail "DHCPv4 advertised router"
    current=$(route -n get -inet default) || fail "DHCPv4 advertised default"
    printf "%s\n" "$current" | grep -Eq 'gateway:[[:space:]]+10\.0\.2\.2([[:space:]]|$)' || fail "DHCPv4 route"
else
    if route -n get -inet default > "$work/default" 2>&1; then
        fail "DHCPv4 unexpected default route"
    fi
fi
ping -v -n -c 1 10.0.2.2 || fail "DHCPv4 private gateway"
echo MINIX_VIRTIO_DHCP4_OK
dhcpcd -4 -k "$nic" || fail "DHCPv4 release"
family=

# Check static IPv6 on the dedicated ULA subnet, then remove that address.
# Never connect to a public address or host-forwarded port.
ifconfig "$nic" inet6 || fail "IPv6 interface status"
ifconfig "$nic" inet6 fd00:6d69:6e69:78::15 prefixlen 64 alias || fail "static IPv6 configuration"
# MINIX uses three DAD probes at one-second intervals; the address becomes
# preferred only on a subsequent timer tick. Wait for that state, not for
# an arbitrary two-second sleep. No DAD or connectivity check is bypassed.
attempt=0
while :; do
    current=$(ifconfig "$nic" inet6) || fail "static IPv6 interface status"
    if printf "%s\n" "$current" | awk '
      $1 == "inet6" && $2 == "fd00:6d69:6e69:78::15" && /prefixlen 64([[:space:]]|$)/ &&
      !/tentative|duplicated|deprecated|detached/ {found=1}
      END {exit !found}'; then
        break
    fi
    if printf "%s\n" "$current" | awk '
      $1 == "inet6" && $2 == "fd00:6d69:6e69:78::15" &&
      /duplicated|deprecated|detached/ {found=1} END {exit !found}'; then
        printf "%s\n" "$current" >&2
        fail "static IPv6 unusable address"
    fi
    if [ "$attempt" -ge 8 ]; then
        printf "%s\n" "$current" >&2
        fail "static IPv6 usable address/prefix"
    fi
    attempt=$((attempt + 1))
    sleep 1
done
ping6 -n -c 1 fd00:6d69:6e69:78::2 || fail "static IPv6 private gateway"
echo MINIX_VIRTIO_STATIC6_OK
ifconfig "$nic" inet6 fd00:6d69:6e69:78::15 delete || fail "static IPv6 removal"
current=$(ifconfig "$nic" inet6) || fail "static IPv6 removal status"
if printf "%s\n" "$current" | grep -Eq 'inet6[[:space:]]+fd00:6d69:6e69:78:'; then
    fail "unexpected prefix before SLAAC"
fi
# This test-only network deliberately advertises a ULA, not a public prefix.
# Use the existing dhcpcd per-invocation option; retain all RA/DAD checks
# and leave the installed system-wide configuration unchanged.
cat > "$work/v6.conf" <<'CFG'
noipv4
nodhcp6
ipv6rs
ipv6ra_accept_nopublic
slaac hwaddr
script /usr/bin/true
CFG
family=-6
dhcpcd -6 -w -t 25 -f "$work/v6.conf" "$nic" || fail "IPv6 router solicitation"
# A link-local address is not SLAAC evidence; require the dedicated
# advertised prefix, prefixlen 64 and a usable (not tentative) address.
attempt=0
while :; do
    current=$(ifconfig "$nic" inet6) || fail "SLAAC interface status"
    if printf "%s\n" "$current" | awk '
      $1 == "inet6" && $2 ~ /^fd00:6d69:6e69:78:/ &&
      $2 != "fd00:6d69:6e69:78::15" && /prefixlen 64([[:space:]]|$)/ &&
      !/tentative|duplicated|deprecated|detached/ { found=1 }
      END { exit !found }'; then
        break
    fi
    attempt=$((attempt + 1))
    if [ "$attempt" -gt 15 ]; then
        printf "%s\n" "$current" >&2
        fail "SLAAC prefix not usable"
    fi
    sleep 1
done
ping6 -n -c 1 fd00:6d69:6e69:78::2 || fail "SLAAC private gateway"
echo MINIX_VIRTIO_SLAAC6_OK
dhcpcd -6 -k "$nic" || fail "IPv6 release"
family=
echo MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK
