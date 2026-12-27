/* Single-CPU bootstrap rendezvous for two embedded, immutable programs.
 * Interrupts remain masked until a native IRQ and exception backend exists.
 * No general-purpose process, device or VFS interface is exposed here. */
#include "native_cpu_tables.h"
#include "native_cr3.h"
#include "private_paging.h"
#include "pair.h"
#include "serial.h"
#include <machine/stackframe.h>
#include <string.h>

#define PAGE SMOKE_PAGE_SIZE
enum { CLIENT, SERVER };
struct slot {
    struct stackframe_s frame;
    uintptr_t code, end, root;
};
struct pair {
    struct slot slots[2];
    struct amd64_native_cr3_request cr3;
    struct delivery *inbox;
    size_t pending, sent, replies;
    unsigned current;
};
_Static_assert(sizeof(struct pair) <= PAGE, "supervisor state page");
extern const unsigned char echo_begin[], echo_end[], console_begin[], console_end[];
extern _Noreturn void minix_amd64_iret_frame(struct stackframe_s *);

static _Noreturn void
stop(const char *text)
{
    serial_write(text);
    for (;;) __asm__ volatile ("cli; hlt");
}
#define REQUIRE(x) do { if (!(x)) stop("AMD64 PAIR: INVALID STATE\r\n"); } while (0)

static void
copy(void *to, const void *from, size_t count)
{
    unsigned char *dst = to;
    const unsigned char *src = from;
    while (count--) *dst++ = *src++;
}

static void
check(const struct slot *s, const struct stackframe_s *f)
{
    uint64_t active;
    __asm__ volatile("mov %%cr3,%0" : "=r"(active));
    REQUIRE(active == s->root && f->pc >= s->code && f->pc < s->end &&
        f->sp >= s->code + PAGE && f->sp <= s->code + 2 * PAGE &&
        f->cs == AMD64_NATIVE_UCODE && f->ss == AMD64_NATIVE_UDATA &&
#ifdef MINIX_BOOT_CORE
        (f->psw & 0x202) == 0x202 && !(f->psw & ~UINT64_C(0xad7)));
#else
        (f->psw & 2) && !(f->psw & ~UINT64_C(0x8d7)));
#endif
}

static void
select_slot(struct pair *p, unsigned next)
{
    p->cr3.previous = p->slots[p->current].root;
    p->cr3.next = p->slots[next].root;
    REQUIRE(minix_amd64_cr3_switch(&p->cr3) == AMD64_NATIVE_CR3_OK);
    p->current = next;
}

/* Called before CR3 activation while firmware data pages are writable. */
void
boot_pair_prepare(uintptr_t top, uintptr_t root, uintptr_t other, unsigned bits)
{
    struct pair *p = (void *)(top - 2*PAGE);
    memset((void *)(top - 6*PAGE), 0, 6*PAGE);
    p->cr3 = (struct amd64_native_cr3_request) {
        root, other, root, root + SMOKE_TABLE_PAGES * PAGE, bits
    };
    for (unsigned i = 0; i < 2; i++) {
        struct slot *s = &p->slots[i];
        const unsigned char *start = i ? console_begin : echo_begin;
        uintptr_t size = (uintptr_t)(i ? console_end : echo_end) - (uintptr_t)start;
        REQUIRE(size && size <= PAGE);
        s->root = i ? other : root;
        s->code = top - (6-2*i)*PAGE;
        s->end = s->code + size;
        copy((void *)s->code, start, size);
        s->frame.pc = s->code;
        s->frame.cs = AMD64_NATIVE_UCODE;
        s->frame.ss = AMD64_NATIVE_UDATA;
        s->frame.psw = 2;
        s->frame.sp = s->code + 2*PAGE - 256;
    }
    /* The C server entry follows the SysV function-entry stack convention. */
    p->slots[SERVER].frame.sp -= 8;
    uintptr_t *sp = (void *)p->slots[CLIENT].frame.sp;
    static const char args[] = "echo\0MINIX\0amd64\0userland";
    char *arg = (char *)(sp + 10);
    copy(arg, args, sizeof(args));
    sp[0] = 4;
    for (unsigned i = 1; i <= 4; i++) {
        sp[i] = (uintptr_t)arg;
        while (*arg++) {}
    }
}

#ifdef MINIX_BOOT_CORE
#include "core_dispatch.inc"
#else
_Noreturn void
boot_pair_start(uintptr_t top)
{
    struct pair *p = (void *)(top - 2*PAGE);
    /* Both GS bases are zero. The common entry and exit use SWAPGS. */
    for (unsigned i = 0; i < 3; i++)
        __asm__ volatile ("wrmsr" :: "c"(0xc0000100u+i), "a"(0), "d"(0) : "memory");
    select_slot(p, SERVER);
    check(&p->slots[SERVER], &p->slots[SERVER].frame);
    minix_amd64_iret_frame(&p->slots[SERVER].frame);
}

/* TSS.RSP0 is page aligned. The preceding page holds kernel-owned slots.
 * The assembly entry captures all GPRs before calling this routine. */
__attribute__((externally_visible)) struct stackframe_s *
minix_amd64_dispatch_user_frame(struct stackframe_s *f)
{
    uintptr_t top = (uintptr_t)(f+1);
    REQUIRE(!(top & (PAGE-1)));
    struct pair *p = (void *)(top - 2*PAGE);
    struct slot *s = &p->slots[p->current];
    check(s, f);
    s->frame = *f;
    s->frame.retreg = 0;
    uintptr_t arg = f->di;
    switch (f->retreg) {
    case BOOT_RECEIVE:
        REQUIRE(p->current == SERVER && !p->pending && !p->inbox &&
            !(arg & 15) && arg >= s->code+PAGE &&
            arg <= s->code+2*PAGE-sizeof(struct delivery));
        p->inbox = (void *)arg;
        select_slot(p, CLIENT);
        break;
    case BOOT_WRITE: {
        REQUIRE(p->current == CLIENT && !p->pending && p->inbox &&
            !(arg & 15) && arg >= s->code+PAGE && arg <= s->code+2*PAGE-sizeof(message));
        const message *m = (void *)arg;
        uintptr_t buf = m->m_lc_vfs_readwrite.buf;
        size_t n = m->m_lc_vfs_readwrite.len;
        REQUIRE(m->m_type == VFS_WRITE && m->m_lc_vfs_readwrite.fd == 1 &&
            !m->m_lc_vfs_readwrite.cum_io && n && n <= sizeof(p->inbox->bytes) &&
            buf >= s->code+PAGE && buf <= s->code+2*PAGE-n);
        struct delivery d;
        memset(&d, 0, sizeof(d));
        d.msg.m_source = 2;
        d.msg.m_type = VFS_WRITE;
        d.msg.m_lc_vfs_readwrite.fd = 1;
        d.msg.m_lc_vfs_readwrite.len = n;
        copy(d.bytes, (const void *)buf, n);
        p->pending = n;
        p->sent = 0;
        select_slot(p, SERVER);
        *p->inbox = d;
        p->inbox = NULL;
        break;
    }
    case BOOT_PUTC: {
        REQUIRE(p->current == SERVER && p->sent < p->pending &&
            ((arg >= 32 && arg <= 126) || arg == 10));
        char text[] = {(char)arg, 0};
        REQUIRE(serial_write(text) == 0);
        p->sent++;
        break;
    }
    case BOOT_REPLY:
        REQUIRE(p->current == SERVER && p->pending && p->sent == p->pending &&
            arg == p->pending);
        p->slots[CLIENT].frame.retreg = arg;
        p->pending = 0;
        p->replies++;
        /* Server runs again to post its next receive before client resumes. */
        break;
    case BOOT_EXIT:
        REQUIRE(p->current == CLIENT && !arg && !p->pending && p->inbox &&
            p->replies == 6);
        stop("AMD64 PAIR: SIX REPLIES AND CLIENT EXIT 0\r\n");
    default:
        stop("AMD64 PAIR: BAD TRAP\r\n");
    }
    struct slot *next = &p->slots[p->current];
    check(next, &next->frame);
    return &next->frame;
}
#endif
