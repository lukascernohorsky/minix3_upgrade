/* Host fixture for the actual TTY driver input queue. A local ordinary
 * reader models the copy/reply boundary; no kernel grant execution. */
#include <minix/service.h>
#include <sys/termios.h>
#include <sys/ttycom.h>
#include "tty.h"
#include <stdio.h>
#include <string.h>

static char output[TTY_IN_BYTES];
static size_t delivered;
static int calls, unavailable, replies, reply_code;
static const endpoint_t reader = 42;
static const cp_grant_id_t grant = 7;

int sys_safecopyto(endpoint_t dest, cp_grant_id_t g, vir_bytes off,
    vir_bytes src, size_t count)
{
    if (dest != reader || g != grant || off != delivered ||
        count > sizeof(output) - delivered) __builtin_trap();
    if (++calls == unavailable) return EIO;
    memcpy(output + off, (void *)src, count);
    delivered += count;
    return OK;
}

void chardriver_reply_task(endpoint_t dest, cdev_id_t id, int r)
{
    if (dest != reader || id != 3 || replies) __builtin_trap();
    replies++;
    reply_code = r;
}
#define CHECK(x) do { if (!(x)) { printf("TTY input:%d: %s\n", __LINE__, #x); return 1; } } while (0)

static void request(tty_t *tp, size_t size)
{
    calls = unavailable = replies = reply_code = 0;
    delivered = 0;
    tp->tty_incaller = reader;
    tp->tty_ingrant = grant;
    tp->tty_inid = 3;
    tp->tty_inleft = size;
    tp->tty_incum = 0;
}
static void setup(tty_t *tp, int canonical, int offset)
{
    memset(tp, 0, sizeof(*tp));
    tp->tty_termios.c_lflag = canonical ? ICANON : 0;
    tp->tty_termios.c_ospeed = B9600;
    tp->tty_min = 1;
    tp->tty_intail = tp->tty_inhead = tp->tty_inbuf + offset;
    request(tp, sizeof(output));
}
static void push(tty_t *tp, int ch)
{
    *tp->tty_inhead++ = ch;
    if (tp->tty_inhead == tp->tty_inbuf + TTY_IN_BYTES)
        tp->tty_inhead = tp->tty_inbuf;
    tp->tty_incount++;
    if (ch & IN_EOT) tp->tty_eotct++;
}
int main(void)
{
    tty_t tp;
    /* Canonical ordinary lines across ring wrap. */
    setup(&tp, 1, TTY_IN_BYTES-2);
    push(&tp, 'a'); push(&tp, 'b'); push(&tp, '\n' | IN_EOT);
    push(&tp, 'z'); push(&tp, '\n' | IN_EOT);
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 3 && delivered == 3);
    CHECK(!memcmp(output, "ab\n", 3) && tp.tty_incount == 2 && tp.tty_eotct == 1);
    request(&tp, sizeof(output));
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 2 && !memcmp(output, "z\n", 2));
    CHECK(!tp.tty_incount && !tp.tty_eotct);

    /* A normal read whose delivery is unavailable preserves its line. */
    setup(&tp, 1, 0);
    push(&tp, 'x'); push(&tp, '\n' | IN_EOT);
    unavailable = 1;
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == EIO && delivered == 0);
    CHECK(tp.tty_incount == 2 && tp.tty_eotct == 1 && tp.tty_incaller == NONE);
    request(&tp, sizeof(output));
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 2 && !memcmp(output, "x\n", 2));

    /* A long normal line, partial delivery, and later retry. */
    setup(&tp, 1, TTY_IN_BYTES-30);
    for (int i = 0; i < 80; i++) push(&tp, 'a');
    push(&tp, '\n' | IN_EOT);
    unavailable = 2;
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 64 && delivered == 64);
    CHECK(tp.tty_incount == 17 && tp.tty_eotct == 1);
    request(&tp, sizeof(output));
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 17 && output[16] == '\n' && !tp.tty_incount);

    /* Canonical EOF marker delivers no bytes and needs no copy. */
    setup(&tp, 1, 0);
    push(&tp, IN_EOF | IN_EOT);
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 0 && calls == 0 && !tp.tty_incount);

    /* Noncanonical request fills the caller's short buffer. */
    setup(&tp, 0, 0);
    push(&tp, 'a' | IN_EOT); push(&tp, 'b' | IN_EOT);
    request(&tp, 1);
    tty_transfer_input(&tp);
    CHECK(replies == 1 && reply_code == 1 && output[0] == 'a' && tp.tty_incount == 1);
    puts("PASS: actual TTY input queue commits only confirmed ordinary delivery");
    return 0;
}
