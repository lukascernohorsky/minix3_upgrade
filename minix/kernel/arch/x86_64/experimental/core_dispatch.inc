/* Included by the two-root bootstrap only when linked with the kernel.
 * The fixed tasks use synchronous IPC and a periodic PIT without a VM server. */
#include "kernel/ipc.h"
#include <assert.h>
#include "kernel/clock.h"
#include "direct_utils.h"

__attribute__((externally_visible)) _Noreturn void amd64_core_fatal(void)
{
    stop("AMD64 CORE: CPU EXCEPTION\r\n");
}

static volatile unsigned ticks;
static int tick(irq_hook_t *hook)
{
    (void)hook;
    ++ticks;
    ++kclockinfo.uptime;
    return 1;
}

struct proc *amd64_boot_pick(void);
static reg_t saved_server_bx;
static struct pair *active;
static uintptr_t reply_address;
static unsigned transactions;
static int monitoring;

void __assert13(const char *file, int line, const char *fn, const char *expr)
{
    serial_write(file);
    stop(expr);
}
void panic(const char *fmt, ...) { stop(fmt); }
void read_tsc_64(uint64_t *value)
{
    uint32_t lo, hi;
    __asm__ volatile ("rdtsc" : "=a"(lo), "=d"(hi));
    *value = ((uint64_t)hi << 32) | lo;
}
char *strncpy(char *out, const char *s, size_t n)
{
    size_t i = 0;
    while (i < n && s[i]) { out[i] = s[i]; ++i; }
    while (i < n) out[i++] = 0;
    return out;
}
void *memcpy(void *out, const void *src, size_t n)
{
    copy(out, src, n);
    return out;
}

static struct proc *task(unsigned slot)
{
    return proc_addr(slot == SERVER ? VFS_PROC_NR : 2);
}

/* No page faults can be serviced here. Only the current private stack
 * and supervisor buffers supplied internally to the kernel are eligible. */
static int stack_range(uintptr_t addr, size_t n)
{
    uintptr_t base = active->slots[active->current].code + PAGE;
    return n <= PAGE && addr >= base && addr-base <= PAGE-n;
}
int data_copy(endpoint_t from, vir_bytes src, endpoint_t to, vir_bytes dst, size_t n)
{
    endpoint_t current = task(active->current)->p_endpoint;
    if (!((from == current && to == KERNEL && stack_range(src,n)) ||
        (to == current && from == KERNEL && stack_range(dst,n))))
        return EFAULT;
    copy((void *)dst, (void *)src, n);
    return OK;
}
int copy_msg_from_user(message *src, message *dst)
{
    if (((uintptr_t)src & 15) || !stack_range((uintptr_t)src,sizeof(*src))) return EFAULT;
    *dst = *src;
    return OK;
}
int copy_msg_to_user(message *src, message *dst)
{
    if (((uintptr_t)dst & 15) || !stack_range((uintptr_t)dst,sizeof(*src))) return EFAULT;
    *dst = *src;
    return OK;
}

static struct stackframe_s *schedule(void)
{
    struct proc *rp = amd64_boot_pick();
    REQUIRE(rp == task(SERVER) || rp == task(CLIENT));
    unsigned next = rp == task(SERVER) ? SERVER : CLIENT;
    REQUIRE(proc_is_runnable(rp) && rp->p_seg.p_cr3 == active->slots[next].root);
    if (active->current != next) select_slot(active, next);
    get_cpulocal_var(proc_ptr) = rp;
    if (rp->p_misc_flags & MF_DELIVERMSG) {
        message *m = &rp->p_delivermsg;
        REQUIRE(m->m_source == task(1-next)->p_endpoint);
        /* The bootstrap call ABI returns only RAX. The server's
         * interrupt wrapper preserves RBX, unlike native IPC receive. */
        REQUIRE(!copy_msg_to_user(m, (message *)rp->p_delivermsg_vir));
        rp->p_misc_flags &= ~MF_DELIVERMSG;
        if (next == CLIENT) {
            REQUIRE(m->m_type > 0 && (size_t)m->m_type == active->pending);
            rp->p_reg.retreg = m->m_type;
            active->pending = 0;
            ++transactions;
        }
    }
    check(&active->slots[next], &rp->p_reg);
    return &rp->p_reg;
}

_Noreturn void boot_pair_start(uintptr_t top)
{
    for (unsigned i = 0; i < 3; i++)
        __asm__ volatile ("wrmsr" :: "c"(0xc0000100u+i), "a"(0), "d"(0) : "memory");
    active = (void *)(top-2*PAGE);
    proc_init();
    ipc_call_names[SENDREC] = "SENDREC";
    ipc_call_names[RECEIVE] = "RECEIVE";
    ipc_call_names[SEND] = "SEND";
    get_cpulocal_var(proc_ptr) = task(SERVER);
    for (int i = SERVER; i >= CLIENT; --i) {
        struct slot *s = &active->slots[i];
        struct proc *rp = task(i);
        REQUIRE(isemptyp(rp));
        rp->p_priv = priv_addr(i);
        priv(rp)->s_proc_nr = rp->p_nr;
        set_sys_bit(priv(rp)->s_ipc_to, 1-i);
        priv(rp)->s_trap_mask = i == SERVER ?
            ((1u << RECEIVE) | (1u << SEND)) : (1u << SENDREC);
        rp->p_seg.p_cr3 = s->root;
        arch_proc_init(rp,s->frame.pc,s->frame.sp,0,i ? "console" : "echo");
        REQUIRE(rp->p_reg.psw == 0x202);
        rp->p_priority = i == SERVER ? 1 : 2;
        RTS_UNSET(rp,RTS_SLOT_FREE);
    }
    REQUIRE(amd64_boot_pick() == task(SERVER));
    serial_write("AMD64 CORE: PROC INIT AND RUN QUEUES\r\n");
    /* Exercise both permission checks before unmasking the timer. Neither
     * rejected request is allowed to affect the ready queues. */
    REQUIRE(do_ipc(SEND,task(SERVER)->p_endpoint,0) == ECALLDENIED);
    REQUIRE(do_ipc(SENDREC,task(CLIENT)->p_endpoint,0) == ETRAPDENIED);
    REQUIRE(amd64_boot_pick() == task(SERVER) && proc_is_runnable(task(CLIENT)));
    serial_write("AMD64 CORE: IPC MASKS VERIFIED\r\n");
    system_hz = 100;
    REQUIRE(!intr_init(0) && !init_local_timer(system_hz) &&
        !register_local_timer_handler(tick));
    while (ticks < 3)
        __asm__ volatile ("sti; hlt; cli" ::: "memory");
    serial_write("AMD64 CORE: PIT IRQ0 ACTIVE\r\n");
    minix_amd64_iret_frame(schedule());
}

__attribute__((externally_visible)) struct stackframe_s *
minix_amd64_dispatch_user_frame(struct stackframe_s *f)
{
    struct pair *p = active;
    REQUIRE((uintptr_t)(f+1) == (uintptr_t)p + 2*PAGE);
    struct proc *rp = task(p->current);
    REQUIRE(rp == get_cpulocal_var(proc_ptr) && rp == amd64_boot_pick());
    check(&p->slots[p->current], f);
    rp->p_reg = *f;
    rp->p_reg.retreg = 0;
    uintptr_t arg = f->di;
    switch (f->retreg) {
    case BOOT_RECEIVE:
        REQUIRE(rp == task(SERVER) && !p->inbox && !(arg & 15) &&
            stack_range(arg,sizeof(struct delivery)));
        p->inbox = (void *)arg;
        saved_server_bx = rp->p_reg.bx;
        REQUIRE(!do_ipc(RECEIVE,task(CLIENT)->p_endpoint,arg));
        REQUIRE(RTS_ISSET(rp,RTS_RECEIVING));
        break;
    case BOOT_WRITE: {
        REQUIRE(rp == task(CLIENT) && !p->pending && p->inbox);
        message *m = (void *)arg;
        REQUIRE(!(arg & 15) && stack_range(arg,sizeof(*m)) && m->m_type == VFS_WRITE &&
            m->m_lc_vfs_readwrite.fd == 1 && !m->m_lc_vfs_readwrite.cum_io);
        size_t n = m->m_lc_vfs_readwrite.len;
        uintptr_t buf = m->m_lc_vfs_readwrite.buf;
        unsigned char bytes[128];
        REQUIRE(n && n <= sizeof(bytes) && stack_range(buf,n));
        copy(bytes,(void *)buf,n);
        p->pending = n;
        p->sent = 0;
        reply_address = arg;
        REQUIRE(!do_ipc(SENDREC,task(SERVER)->p_endpoint,arg));
        task(SERVER)->p_reg.bx = saved_server_bx;
        REQUIRE(RTS_ISSET(rp,RTS_RECEIVING));
        struct stackframe_s *frame = schedule();
        REQUIRE(p->current == SERVER && stack_range((uintptr_t)p->inbox,sizeof(*p->inbox)));
        copy(p->inbox->bytes,bytes,n);
        p->inbox = NULL;
        return frame;
    }
    case BOOT_PUTC: {
        REQUIRE(rp == task(SERVER) && p->sent < p->pending &&
            ((arg >= 32 && arg <= 126) || arg == 10 || arg == 8));
        char text[] = {(char)arg,0};
        REQUIRE(!serial_write(text));
        p->sent++;
        break;
    }
    case BOOT_REPLY: {
        REQUIRE(rp == task(SERVER) && p->pending && p->sent == p->pending &&
            !(arg & 15) && stack_range(arg,sizeof(message)) &&
            ((message *)arg)->m_type == (int)p->pending &&
            task(CLIENT)->p_delivermsg_vir == reply_address);
        REQUIRE(!do_ipc(SEND,task(CLIENT)->p_endpoint,arg));
        break;
    }
    case BOOT_EXIT: {
        REQUIRE(!monitoring && rp == task(CLIENT) && !arg && transactions == 6 &&
            !p->pending && RTS_ISSET(task(SERVER),RTS_RECEIVING));
        serial_write("AMD64 CORE: SIX MINIX IPC ROUND TRIPS\r\n");
        serial_write("AMD64 PAIR: SIX REPLIES AND CLIENT EXIT 0\r\n");
        /* Reset the client slot to a separate entry in the immutable image.
         * No stale user registers, TLS or stack data survive this step. */
        uintptr_t code = p->slots[CLIENT].code;
        memset((void *)(code + PAGE),0,PAGE);
        arch_proc_init(rp,code+32,code+2*PAGE-16,0,"monitor");
        monitoring = 1;
        break;
    }
    case BOOT_GETC: {
        unsigned char ch;
        REQUIRE(monitoring && rp == task(CLIENT));
        while (!direct_read_char(&ch))
            __asm__ volatile ("sti; hlt; cli" ::: "memory");
        rp->p_reg.retreg = ch;
        break;
    }
    case BOOT_TICKS:
        REQUIRE(monitoring && rp == task(CLIENT));
        rp->p_reg.retreg = ticks;
        break;
    case BOOT_STAT: {
        REQUIRE(monitoring && rp == task(CLIENT) && !(arg & 3) &&
            stack_range(arg,sizeof(struct boot_stat)));
        struct boot_stat *st = (void *)arg;
        REQUIRE(st->index < 2);
        struct proc *q = task(st->index);
        st->endpoint = q->p_endpoint;
        st->waiting = !!RTS_ISSET(q,RTS_RECEIVING);
        strncpy(st->name,q->p_name,sizeof(st->name)-1);
        st->name[sizeof(st->name)-1] = 0;
        break;
    }
    case BOOT_HALT:
        REQUIRE(monitoring && rp == task(CLIENT) && !p->pending);
        RTS_SET(rp,RTS_PROC_STOP);
        REQUIRE(!amd64_boot_pick());
        stop_local_timer();
        stop("AMD64 CORE: HALTED\r\n");
    default:
        stop("AMD64 CORE: BAD TRAP\r\n");
    }
    return schedule();
}

/* Only error paths of the async notification code reach these diagnostics.
 * Abort this single-purpose image rather than continuing after an error. */
void util_stacktrace(void)
{
    stop("AMD64 CORE: INVALID NOTIFICATION TARGET\r\n");
}
int printf(const char *format, ...)
{
    serial_write("AMD64 CORE: KERNEL DIAGNOSTIC ");
    stop(format);
}

static void print_address(uintptr_t a)
{
    char buf[20] = " 0x";
    for (unsigned i = 0; i < 16; ++i)
        buf[3+i] = "0123456789abcdef"[(a >> (60-4*i)) & 15];
    serial_write(buf);
}

void proc_stacktrace(struct proc *rp)
{
    serial_write("AMD64 CORE: saved user PC");
    print_address(rp->p_reg.pc);
    /* Only follow aligned, strictly ascending links in the mapped stack.
     * With omitted frame pointers the saved PC may be the only frame. */
    if (active && task(active->current) == rp) {
        struct slot *s = &active->slots[active->current];
        uintptr_t fp = rp->p_reg.fp;
        for (unsigned i = 0; i < 16 && !(fp & 7) && fp >= rp->p_reg.sp &&
             stack_range(fp,2*sizeof(uintptr_t)); ++i) {
            uintptr_t pair[2];
            copy(pair,(void *)fp,sizeof(pair));
            if (pair[1] < s->code || pair[1] >= s->end) break;
            print_address(pair[1]);
            if (pair[0] <= fp) break;
            fp = pair[0];
        }
    }
    serial_write("\r\n");
}
