/* Exercise the exact freestanding kernel support objects on Linux x86-64.
 * kputc/panic are test sinks ONLY: the core link gate separately requires
 * the production kernel's own implementations to resolve these imports. */
#include <assert.h>
#include <limits.h>
#include <stdarg.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <minix/timers.h>
#include <minix/cpuavg_helpers.h>
#include <minix/type.h>
#include <minix/cpu_helpers.h>
extern void get_randomness(struct k_randomness *, int);

/* The existing MINIX standalone printf interface has no return value. */
extern void printf(const char *, ...);
extern void vprintf(const char *, va_list);
static char output[256];
static unsigned output_len, flushes, callbacks;
static int order[8];
static uint64_t test_tsc;
static unsigned timestamp_reads;
/* Only the external clock is controlled by this freestanding fixture;
 * native high/low conversion and the IRQ sampling implementation are real. */
void read_tsc_64(uint64_t *ticks)
{
    *ticks = test_tsc;
    timestamp_reads++;
}
static int same(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }

static __attribute__((noreturn)) void finish(int status)
{
    __asm__ volatile("syscall" : : "a"(60L), "D"((long)status) : "rcx", "r11", "memory");
    __builtin_unreachable();
}
void kputc(int c)
{
    if (!c) { flushes++; return; }
    if (output_len >= sizeof(output)-1) finish(90);
    output[output_len++] = (char)c;
}
void panic(const char *fmt, ...)
{
    /* An explicit assertion test expects the actual formatter output and
     * panic argument, not merely an abnormal exit. */
    if (same(fmt, "assert failed") && flushes == 3 &&
        same(output, "source:19: assert \"expr\" failed, function \"func\"\n"))
        finish(77);
    finish(91);
}
static void print_v(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
}
static void watchdog(int arg)
{
    if (callbacks >= sizeof(order)/sizeof(order[0])) finish(92);
    order[callbacks++] = arg;
}
#define CHECK(x, n) do { if (!(x)) finish(n); } while (0)

static __attribute__((unused)) int support_test(void)
{
    unsigned char src[96], dst[96], expected[96];
    char text[64];
    const char pattern[] = "abcdef";
    minix_timer_t a, b, c;
    minix_timer_t *queue = NULL;
    clock_t old = 0, next = 0;
    struct cpuavg ca;
    unsigned i, n, off;

    /* Exhaust alignments and lengths and check both overlap directions. */
    for (i=0;i<sizeof(src);i++) src[i]=(unsigned char)(i*13 + 211);
    for (off=0;off<8;off++) for(n=0;n<64;n++) {
        CHECK(memset(dst, 0x7d, sizeof(dst)) == dst, 1);
        CHECK(memcpy(dst+off, src+7-off, n) == dst+off, 2);
        for(i=0;i<sizeof(dst);i++) CHECK(dst[i] == ((i>=off && i<off+n) ? src[i+7-2*off] : 0x7d), 3);
        CHECK(memcmp(dst+off,src+7-off,n)==0,4);
        CHECK(memmove(dst+off+1,dst+off,n)==dst+off+1,5);
        for(i=0;i<n;i++) CHECK(dst[off+1+i]==src[7-off+i],6);
        CHECK(memmove(dst+off,dst+off+1,n)==dst+off,7);
        for(i=0;i<n;i++) CHECK(dst[off+i]==src[7-off+i],8);
        CHECK(memcpy(expected,dst,sizeof dst)==expected,9);
        if(n) { expected[off] ^= 0x80; CHECK((memcmp(dst+off,expected+off,n)>0)==(dst[off]>expected[off]),10); }
        CHECK(memchr(src+off,src[off+5],n)==(n>=6 ? src+off+5 : NULL),11);
    }
    for(off=0;off<8;off++) {
        memset(text,0x71,sizeof text);
        CHECK(strncpy(text+off,pattern,12)==text+off,12);
        CHECK(strlen(text+off)==6 && text[off+11]==0 && text[off+12]=='q',13);
        CHECK(strlcpy(text+off,pattern,3)==6 && same(text+off,"ab"),14);
        CHECK(strlcpy(text+off,"xy",0)==2 && same(text+off,"ab"),15);
        CHECK(strcat(text+off,"Z")==text+off && same(text+off,"abZ"),16);
        CHECK(strncmp(text+off,"ab\xff",2)==0 && strncmp(text+off,"ab\xff",3)<0,17);
        CHECK(strlcat(text+off,"xyz",5)==6 && same(text+off,"abZx"),31);
        CHECK(strlcat(text+off,"!",4)==5 && same(text+off,"abZx"),32);
    }
    CHECK(atoi("42x")==42 && atoi("-123")==-123 && atoi("")==0,18);
    printf("%08x %lld %s", 0x2a, 4294967297LL, "ok");
    print_v(" %zu", (size_t)8589934593ULL);
    CHECK(flushes==2 && same(output,"0000002a 4294967297 ok 8589934593"),19);

    tmr_inittimer(&a); tmr_inittimer(&b); tmr_inittimer(&c);
    /* Cross 32-bit clock wrap in both payload builds. */
    CHECK(!tmrs_settimer(&queue,&a,UINT_MAX-2,watchdog,1,&old,&next) && next==UINT_MAX-2,20);
    CHECK(tmrs_settimer(&queue,&b,2,watchdog,2,&old,&next) && old==UINT_MAX-2 && next==UINT_MAX-2,21);
    CHECK(tmrs_settimer(&queue,&c,0,watchdog,3,&old,&next) && next==UINT_MAX-2,22);
    CHECK(tmrs_clrtimer(&queue,&b,&old,&next) && next==UINT_MAX-2 && !tmr_is_set(&b),23);
    CHECK(tmrs_settimer(&queue,&b,1,watchdog,2,&old,&next) && next==UINT_MAX-2,24);
    CHECK(tmrs_exptimers(&queue,UINT_MAX-3,&next) && callbacks==0 && next==UINT_MAX-2,25);
    CHECK(tmrs_exptimers(&queue,0,&next) && callbacks==2 && order[0]==1 && order[1]==3 && next==1,26);
    CHECK(!tmrs_exptimers(&queue,1,&next) && callbacks==3 && order[2]==2 && !queue,27);
    CHECK(!tmr_is_set(&a) && !tmr_is_set(&b) && !tmr_is_set(&c),28);
    memset(&ca,0xff,sizeof ca); cpuavg_init(&ca);
    CHECK(!ca.ca_base && !ca.ca_run && !ca.ca_last && !ca.ca_avg,29);
    cpuavg_increment(&ca,100,100);
    CHECK(ca.ca_base==100 && ca.ca_run>0 && !ca.ca_last && !ca.ca_avg,30);
    {
        struct k_randomness samples;
        uint32_t high=0, low=0;
        memset(&samples,0,sizeof samples);
        test_tsc=UINT64_C(0x12345678abcdef01);
        read_tsc(&high,&low);
        CHECK(high==UINT32_C(0x12345678) && low==UINT32_C(0xabcdef01),33);
        for(i=0;i<RANDOM_ELEMENTS;i++) {
            test_tsc=UINT64_C(0xabcde00000000000)+i;
            get_randomness(&samples,RANDOM_SOURCES+3);
            CHECK(samples.bin[3].r_buf[i]==(rand_t)i,34);
        }
        CHECK(samples.bin[3].r_size==RANDOM_ELEMENTS &&
            samples.bin[3].r_next==0 && timestamp_reads==RANDOM_ELEMENTS+1,35);
        test_tsc=UINT64_C(0x1111222233334444);
        get_randomness(&samples,RANDOM_SOURCES+3);
        CHECK(samples.bin[3].r_buf[0]==0 &&
            timestamp_reads==RANDOM_ELEMENTS+1,36);
        get_randomness(&samples,4);
        CHECK(samples.bin[4].r_buf[0]==(rand_t)test_tsc &&
            samples.bin[4].r_size==1 && samples.bin[4].r_next==1 &&
            timestamp_reads==RANDOM_ELEMENTS+2,37);
    }
    return 0;
}
void test_main(void)
{
#ifdef CHECK_ASSERT
    __assert13("source",19,"func","expr");
    finish(93);
#else
    finish(support_test());
#endif
}
/* Linux enters a process with no return address. Supply the SysV ABI stack
 * alignment explicitly, then invoke a C routine that never returns. */
__asm__(".text\n.globl _start\n_start:\n andq $-16,%rsp\n call test_main\n ud2\n");
