#!/bin/sh
# Host-only tests: no interface, socket, resolver or DHCP daemon is used.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$tmp/bin"
cat > "$tmp/bin/mock" <<'MOCK'
#!/bin/sh
set -eu
cmd=${0##*/}
state=$FIXTURE_STATE
mode=$FIXTURE_MODE
case "$cmd:$*" in
  'ifconfig:-l')
    if [ "$mode" = extra-nic ]; then echo 'lo0 vio0 vio1'; else echo 'lo0 vio0'; fi ;;
  'ifconfig:vio0 inet 10.0.2.15 delete') echo none > "$state/v4" ;;
  'ifconfig:vio0 inet')
    case "$(cat "$state/v4")" in
      static) echo 'inet 10.0.2.15 netmask 0xffffff00' ;;
      lease) if [ "$mode" = wrong-address ]; then echo 'inet 10.0.2.43 netmask 0xffffff00'; else echo 'inet 10.0.2.42 netmask 0xffffff00'; fi ;;
    esac ;;
  'dhcpcd:-4 -d -w -t 25 -f '*'/v4.conf vio0')
    grep -qx noipv4ll "$7"; grep -qx noipv6 "$7"
    ! grep -q "^ipv6ra_accept_nopublic$" "$7" || exit 98
    grep -qx 'script /usr/bin/true' "$7"
    [ "$mode" != dhcp-failure ]; echo lease > "$state/v4"
    case "$mode" in
      missing-lease) : ;;
      empty-lease) : > "$state/db/dhcpcd-vio0.lease" ;;
      *) echo fixture > "$state/db/dhcpcd-vio0.lease" ;;
    esac ;;
  'dhcpcd:-4 -U vio0')
    if [ "$(cat "$state/v4")" != lease ]; then
        [ "$mode" = false-success ]; exit
    fi
    if [ "$mode" = wrong-lease ]; then echo "ip_address='10.0.2.43'"; else echo "ip_address='10.0.2.42'"; fi
    if [ "$mode" = wrong-server ]; then echo "dhcp_server_identifier='10.0.2.3'"; else echo "dhcp_server_identifier='10.0.2.2'"; fi
    case "$mode" in
      advertised|wrong-route) echo "routers='10.0.2.2'" ;;
      wrong-router) echo "routers='10.0.2.3'" ;;
    esac ;;
  'route:-n get -inet 10.0.2.2')
    if [ "$mode" = wrong-interface ]; then echo 'interface: vio1'; else echo 'interface: vio0'; fi ;;
  'route:-n get -inet default')
    case "$mode" in
      advertised|unexpected-default) echo 'gateway: 10.0.2.2';;
      wrong-route) echo 'gateway: 10.0.2.3';;
      *) exit 1;;
    esac ;;
  'ping:-v -n -c 1 10.0.2.2') [ "$mode" != gateway-failure ] ;;
  'dhcpcd:-4 -k vio0') echo none > "$state/v4"; [ "$mode" != release-failure ] ;;
  'ifconfig:vio0 inet6 fd00:6d69:6e69:78::15 prefixlen 64 alias') [ "$mode" != reject-ipv6-config ]; echo static > "$state/v6"; echo 0 > "$state/static-reads" ;;
  'ifconfig:vio0 inet6 fd00:6d69:6e69:78::15 delete') echo none > "$state/v6" ;;
  'ifconfig:vio0 inet6')
    echo 'inet6 fe80::42%vio0 prefixlen 64'
    case "$(cat "$state/v6")" in
      static)
        reads=$(cat "$state/static-reads")
        reads=$((reads + 1))
        echo "$reads" > "$state/static-reads"
        case "$mode" in
        delayed-static)
          if [ "$reads" -le 4 ]; then
            echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64 tentative'
          else
            echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64'
          fi ;;
        failed-static-status) exit 1 ;;
        duplicate-static) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64 duplicated' ;;
        detached-static) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64 detached' ;;
        deprecated-static) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64 deprecated' ;;
        static6-failure) : ;;
        wrong-static-prefix) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 48' ;;
        tentative-static) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64 tentative' ;;
        *) echo 'inet6 fd00:6d69:6e69:78::15 prefixlen 64' ;;
        esac ;;
      slaac)
        case "$mode" in
          no-slaac) : ;;
          wrong-slaac-prefix) echo "inet6 fd00:6d69:6e69:79::42 prefixlen 64" ;;
          wrong-slaac-length) echo "inet6 fd00:6d69:6e69:78::42 prefixlen 48" ;;
          old-static) echo "inet6 fd00:6d69:6e69:78::15 prefixlen 64" ;;
          duplicate-slaac) echo "inet6 fd00:6d69:6e69:78::42 prefixlen 64 duplicated" ;;
          tentative) echo 'inet6 fd00:6d69:6e69:78::42 prefixlen 64 tentative' ;;
          *) echo 'inet6 fd00:6d69:6e69:78::42 prefixlen 64' ;;
        esac ;;
    esac ;;
  'ping6:-n -c 1 fd00:6d69:6e69:78::2')
    [ "$mode" != static-ping-failure ] || [ "$(cat "$state/v6")" != static ]
    [ "$mode" != slaac-ping-failure ] || [ "$(cat "$state/v6")" != slaac ] ;;
  'dhcpcd:-6 -w -t 25 -f '*'/v6.conf vio0')
    grep -qx noipv4 "$6"; grep -qx nodhcp6 "$6"; grep -qx ipv6rs "$6"
    grep -qx ipv6ra_accept_nopublic "$6" || exit 98
    grep -qx 'slaac hwaddr' "$6"; grep -qx 'script /usr/bin/true' "$6"
    [ "$mode" != slaac-daemon-failure ]; echo slaac > "$state/v6" ;;
  'dhcpcd:-6 -k vio0') echo none > "$state/v6" ;;
  sleep:*) : ;;
  *) echo "unexpected fixture call: $cmd $*" >&2; exit 97 ;;
esac
MOCK
chmod +x "$tmp/bin/mock"
for name in ifconfig dhcpcd route ping ping6 sleep; do
    ln -s mock "$tmp/bin/$name"
done
# Only the host mock substitutes a private fixture directory for /var/db.
test "$(grep -c '^dbdir=/var/db$' releasetools/qa_virtio_network.sh)" -eq 1
sed 's|^dbdir=/var/db$|dbdir="$FIXTURE_STATE/db"|' releasetools/qa_virtio_network.sh > "$tmp/probe"
for mode in normal advertised delayed-static extra-nic wrong-address dhcp-failure wrong-lease wrong-route gateway-failure release-failure reject-ipv6-config wrong-static-prefix tentative-static duplicate-static detached-static deprecated-static failed-static-status static-ping-failure static6-failure no-slaac tentative wrong-slaac-prefix wrong-slaac-length old-static duplicate-slaac slaac-ping-failure slaac-daemon-failure missing-dir cached-lease missing-lease empty-lease false-success wrong-server wrong-interface wrong-router unexpected-default; do
    mkdir "$tmp/$mode"
    [ "$mode" = missing-dir ] || mkdir "$tmp/$mode/db"
    [ "$mode" != cached-lease ] || echo fixture > "$tmp/$mode/db/dhcpcd-vio0.lease"
    echo static > "$tmp/$mode/v4"
    echo none > "$tmp/$mode/v6"
    if PATH="$tmp/bin:$PATH" FIXTURE_STATE="$tmp/$mode" FIXTURE_MODE="$mode"         sh "$tmp/probe" uefi12345678 > "$tmp/$mode/log" 2>&1; then
        rc=0
    else
        rc=$?
    fi
    if [ "$mode" = normal ] || [ "$mode" = advertised ] || [ "$mode" = delayed-static ]; then
        test "$rc" = 0 || { cat "$tmp/$mode/log"; exit 1; }
        for marker in DHCP4 STATIC6 SLAAC6 NETWORK_FUNCTIONAL; do
            grep -qx "MINIX_VIRTIO_${marker}_OK" "$tmp/$mode/log"
        done
        test "$(cat "$tmp/$mode/v4")" = none
        test "$(cat "$tmp/$mode/v6")" = none
        if [ "$mode" = delayed-static ]; then test "$(cat "$tmp/$mode/static-reads")" -eq 5; fi
    else
        test "$rc" != 0
        case "$mode" in
          tentative-static|wrong-static-prefix|static6-failure)
            test "$(cat "$tmp/$mode/static-reads")" -eq 9 ;;
          duplicate-static|detached-static|deprecated-static|failed-static-status|static-ping-failure)
            test "$(cat "$tmp/$mode/static-reads")" -eq 1 ;;
        esac
        if grep -qx MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK "$tmp/$mode/log"; then
            echo "unexpected success marker in $mode" >&2; exit 1
        fi
    fi
    echo "PASS: host-only network probe fixture $mode"
done
echo "PASS: isolated guest probe control flow, 36 ordinary fixtures (not real networking)"
# Exercise the real CLI option parser before any image is opened.
python3 releasetools/test_minix_uefi.py --help | grep -q -- '--virtio-net-functional'
for mode in 'missing-nic' cdrom installed storage runtime ahci usb poweroff; do
    set -- --virtio-net --virtio-net-functional
    case "$mode" in
      missing-nic) set -- --virtio-net-functional ;;
      cdrom) set -- "$@" --cdrom ;;
      installed) set -- "$@" --installed ;;
      storage) set -- "$@" --storage-only ;;
      runtime) set -- "$@" --runtime-check elf ;;
      ahci) set -- "$@" --ahci ;;
      usb) set -- "$@" --usb-install ;;
      poweroff) set -- "$@" --poweroff ;;
    esac
    if python3 releasetools/test_minix_uefi.py "$@" "$tmp/missing-image" "$tmp/missing-code" "$tmp/missing-vars" "$tmp/missing-logdir" > "$tmp/cli" 2>&1; then
        exit 1
    fi
    grep -Eq 'standalone VirtIO network snapshot|standalone HDD snapshot' "$tmp/cli"
    test ! -e "$tmp/missing-logdir"
done
# Parse only the two actual serial-framing functions; this intentionally
# never imports or starts QEMU and never executes guest commands.
python3 - <<'PY'
import ast
from pathlib import Path
import shlex
source = Path("releasetools/test_minix_uefi.py").read_text()
tree = ast.parse(source)
wanted = {"runtime_probe_checks", "shell_probe_command"}
nodes = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name in wanted]
assert len(nodes) == 2
ns = {"shlex": shlex, "CONSOLE_COMMAND_MAX": 240}
exec(compile(ast.Module(body=nodes, type_ignores=[]), "<framing>", "exec"), ns)
raw = Path("releasetools/qa_virtio_network.sh").read_text()
command = ns["shell_probe_command"](raw, ("uefi12345678",))
checks = ns["runtime_probe_checks"](command, "uefi12345678", r"(?m)^MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK[ \t]*$")
assert len(checks) > 2
assert all(len(line.encode("ascii")) <= 240 and "\n" not in line for line, _, _ in checks)
assert len({mark for _, mark, _ in checks}) == len(checks)
chunks = []
for line, _, _ in checks[1:-1]:
    args = shlex.split(line)
    assert args[:2] == ["printf", "%s"]
    chunks.append(args[2])
assert "".join(chunks) == command
assert checks[-1][1] == "uefi12345678-runtime"
assert "MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK" in checks[-1][2]
assert "restrict=on" in source and "dhcpstart=10.0.2.42" in source
assert "ipv6-net=fd00:6d69:6e69:78::/64" in source
assert "hostfwd=" not in source and "guestfwd=" not in source
print("PASS: actual serial framing and isolated opt-in backend contract")
PY
echo "PASS: real CLI rejected all 8 incompatible modes"
