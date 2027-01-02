"""Guest command plan and bounded host receipt for a private VirtIO console."""
import re
import socket
import time

RECEIPT = "four guest console and PTY round trips, two per start, restart and cleanup"
MAX_REPLY_BYTES = 4096


def guest_plan(nonce):
    """Return normal serial checks plus ready/reply markers for the second socket."""
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid console fixture nonce")
    checks = []
    ready, replies = {}, {}

    def add(label, command):
        marker = nonce + "-vc-" + label
        command += " && echo " + marker
        if len(command.encode("ascii")) > 240:
            raise ValueError("VirtIO console command exceeds serial canonical limit")
        checks.append((command, marker, None))
        return marker

    add("node", "test -x /usr/bin/vconsole-tty && test ! -e /dev/vconsole && "
        "mknod /dev/vconsole c 135 0 && chmod 600 /dev/vconsole")
    for attempt in (1, 2):
        prefix = str(attempt) + "-"
        add(prefix + "start", "minix-service up /service/virtio_console -dev /dev/vconsole")
        # NetBSD sh represents a background parenthesized subshell as an
        # additional job process. Start a simple asynchronous command so $!
        # is the adapter itself, not a wrapper which dies on SIGTERM.
        add(prefix + "adapter",
            f'vcpath=/tmp/{nonce}-vc-{attempt}; '
            'vc_mask=$(umask) && umask 077 && { '
            '/usr/bin/vconsole-tty /dev/vconsole >"$vcpath" '
            '2>"$vcpath.err" & vc_pid=$!; '
            'umask "$vc_mask" && kill -0 "$vc_pid"; }')
        add(prefix + "wait",
            'for n in 1 2 3 4 5 6 7 8 9 10; do test -s "$vcpath" && break; '
            'kill -0 "$vc_pid" || break; sleep 1; done; '
            'kill -0 "$vc_pid" && test -s "$vcpath"')
        marker = add(prefix + "ready",
            'vc_tty=$(cat "$vcpath") && '
            'test -c "$vc_tty" && stty icanon echo < "$vc_tty"')
        for exchange in (1, 2):
            # Keep the second exchange on the same live adapter. Distinct
            # ordinary lines (including a space) distinguish it from restart.
            number = (attempt - 1) * 2 + exchange
            challenge = f"{nonce}-input-{number}"
            reply = f"{nonce}-output-{number}"
            if exchange == 2:
                challenge += " again"
                reply += " again"
                marker = add(prefix + "ready-again",
                    'kill -0 "$vc_pid" && test -c "$vc_tty"')
            ready[marker] = challenge.encode("ascii") + b"\n"
            marker = add(prefix + f"exchange-{exchange}",
                f'IFS= read -r line < "$vc_tty" && test "$line" = \'{challenge}\' && '
                f"printf '%s\\n' '{reply}' > \"$vc_tty\"")
            replies[marker] = (number, challenge.encode("ascii"), reply.encode("ascii"))
        add(prefix + "stop",
            'kill "$vc_pid" && wait "$vc_pid" && '
            'minix-service down virtio_console && rm "$vcpath" "$vcpath.err"')
    add("cleanup", "rm /dev/vconsole && test ! -e /dev/vconsole")
    return checks, ready, replies


def read_reply(channel, challenge, expected, timeout=10):
    """Accept an exact LF/CRLF response, optionally preceded by one input echo."""
    if not challenge or not expected or challenge == expected:
        raise ValueError("console challenge/reply must be distinct")
    deadline = time.monotonic() + timeout
    pending = b""
    received = 0
    echoed = False
    while received < MAX_REPLY_BYTES:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise RuntimeError("VirtIO console reply timed out")
        channel.settimeout(remaining)
        try:
            part = channel.recv(min(1024, MAX_REPLY_BYTES - received))
        except socket.timeout as exc:
            raise RuntimeError("VirtIO console reply timed out") from exc
        if not part:
            raise RuntimeError("VirtIO console disconnected before reply")
        received += len(part)
        pending += part
        while b"\n" in pending:
            line, pending = pending.split(b"\n", 1)
            if line.endswith(b"\r"):
                line = line[:-1]
            if line == expected:
                if pending:
                    raise RuntimeError("unexpected data after VirtIO console reply")
                return
            if line == challenge and not echoed:
                echoed = True
                continue
            raise RuntimeError("unexpected VirtIO console reply line")
    raise RuntimeError("VirtIO console reply exceeds receive limit")
