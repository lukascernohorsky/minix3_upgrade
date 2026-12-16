#!/usr/bin/env python3
"""M06 account lifecycle checks for disposable MINIX HDD guests."""
import re

USER = "m06test"
UID = 23451
GID = 23452
EXTRA = 23453
HOME = "/tmp/m06test"


def account_checks(nonce):
    """Keep commands short enough for the BIOS VGA keyboard console."""
    commands = [
        ("preflight", "! userinfo -e m06test && ! userinfo -e 23451"),
        ("group-preflight", "! groupinfo -e 23452 && ! groupinfo -e 23453"),
        ("group-add-primary", "groupadd -g 23452 m06primary"),
        ("group-add-extra", "groupadd -g 23453 m06extra"),
        ("group-mod", "groupmod -n m06more m06extra && ! groupinfo -e m06extra"),
        ("group-lookup", "groupinfo -e m06primary && groupinfo -e 23453"),
        ("user-add", "useradd -m -d /tmp/m06test -s /bin/sh -u 23451 -g m06primary m06test"),
        ("lookup", 'test "$(id -u m06test)" = 23451 && test "$(id -un 23451)" = m06test'),
        ("user-mod", "usermod -c M06 -G m06more m06test"),
        ("group-membership", "id -G m06test | grep -qw 23453"),
        ("gecos", "grep -q '^m06test:.*:M06:' /etc/passwd"),
        ("su", """test "$(su m06test -c 'id -u')" = 23451"""),
        ("passwd", "passwd m06test"),
        # Log out of the initial root session and authenticate through getty.
        ("login", "exit"),
        ("user-del", "userdel -r -p false m06test"),
        ("user-removed", "! userinfo -e m06test && ! userinfo -e 23451 && test ! -e /tmp/m06test"),
        ("group-del-extra", "groupdel m06more"),
        ("group-del-primary", "groupdel m06primary"),
        ("groups-removed", "! groupinfo -e 23452 && ! groupinfo -e 23453"),
        ("root-intact", 'test "$(id -u root)" = 0 && test "$(id -u)" = 0'),
    ]
    return [
        (cmd if name == "login" else f"{cmd} && echo {nonce}-m06-{name}",
         f"{nonce}-m06-{name}", None)
        for name, cmd in commands
    ]


def user_prompt(line):
    return bool(re.fullmatch(r"(?:[\w.@~:/-]+)?\$[ \t]*", line))


def login_prompt(line):
    return bool(re.fullmatch(r"(?:[\w.-]+[ \t]+)?login:[ \t]*",
                             line, re.I))


def root_prompt(line):
    return bool(re.fullmatch(r"(?:minix)?#[ \t]*", line))


class AccountConversation:
    """Respond only to current console prompts, never historical output.

    A root marker is emitted only after the actual non-root login,
    all non-root assertions, logout, and a fresh root login.
    """
    def __init__(self, check):
        self.command, self.marker, _ = check
        self.stage = 0
        self.password = self.marker.split("-m06-", 1)[0] + "A7"
        self.user_commands = [
            'test "$(id -u)" = 23451 && test "$(id -un)" = m06test',
            'test "$(id -g)" = 23452 && id -G | grep -qw 23453',
            'test "$(pwd)" = /tmp/m06test && test -w . && touch m06-owned',
            'test -r /etc/pwd.db && test ! -r /etc/spwd.db && test ! -r /etc/master.passwd',
            'test ! -w /etc/pwd.db && test ! -w /etc/group',
        ]

    def reply(self, screen, current):
        current = current.strip()
        if self.marker.endswith("-m06-passwd"):
            expected = ("New password:", "Retype new password:")
            if self.stage < len(expected) and current == expected[self.stage]:
                self.stage += 1
                return self.password
            return None

        if not self.marker.endswith("-m06-login"):
            return None

        if self.stage == 0 and login_prompt(current):
            self.stage = 1
            return USER
        if self.stage == 1 and current == "Password:":
            self.stage = 2
            # Same per-guest test password set through passwd above.
            return self.password
        if 2 <= self.stage < 2 + len(self.user_commands) and user_prompt(current):
            index = self.stage - 2
            if index and f"{self.marker}-u{index - 1}" not in screen.splitlines():
                return None
            self.stage += 1
            return f"{self.user_commands[index]} && echo {self.marker}-u{index}"
        if self.stage == 2 + len(self.user_commands) and user_prompt(current):
            if f"{self.marker}-u{len(self.user_commands) - 1}" not in screen.splitlines():
                return None
            self.stage += 1
            return "exit"
        if self.stage == 3 + len(self.user_commands) and login_prompt(current):
            self.stage += 1
            return "root"
        if self.stage == 4 + len(self.user_commands) and root_prompt(current):
            self.stage += 1
            return f'echo {self.marker}-$(id -u) && test "$(id -u)" = 0 && echo {self.marker}'
        return None


def self_test():
    checks = account_checks("m12345678")
    passwd = AccountConversation(next(c for c in checks if c[1].endswith("-m06-passwd")))
    login = AccountConversation(next(c for c in checks if c[1].endswith("-m06-login")))
    assert passwd.reply("New password:\n#", "#") is None
    pw = passwd.reply("", "New password:")
    assert pw and pw == passwd.reply("", "Retype new password:")
    assert passwd.reply("", "Retype new password:") is None
    assert login.reply("", "minix login:") == USER
    assert login.reply("", "Password:") == pw
    assert login.reply("", "minix#") is None
    for i, command in enumerate(login.user_commands):
        previous = "" if i == 0 else f"{login.marker}-u{i - 1}"
        if i:
            assert login.reply("", "minix$") is None
        assert login.reply(previous, "minix$") == f"{command} && echo {login.marker}-u{i}"
    assert login.reply("", "$") is None
    assert login.reply(f"{login.marker}-u{len(login.user_commands) - 1}", "$") == "exit"
    assert login.reply("", "login:") == "root"
    assert login.reply("", "minix#").endswith("echo " + login.marker)
    assert login.reply("", "minix#") is None
    assert len({c[1] for c in checks}) == len(checks)
    print("M06 account conversation self-test passed")


if __name__ == "__main__":
    self_test()
