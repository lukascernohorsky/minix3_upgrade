/* Exercise the production PC sequence with inert port recorders only.
 * Never call the real reset, halt or I/O interfaces from the host. */
#include "native_pc_shutdown.h"
#include <sys/reboot.h>
#include <stddef.h>

struct event { unsigned kind, port, value; };
struct fixture { struct event events[20]; size_t count; uint8_t port92; int overflow; };

static void record(struct fixture *f, unsigned kind, unsigned port, unsigned value)
{
    if (f->count>=sizeof(f->events)/sizeof(f->events[0])) {f->overflow=1;return;}
    f->events[f->count++]=(struct event){kind,port,value};
}
static uint8_t read_port(void *arg, uint16_t port)
{
    struct fixture *f=arg;
    record(f,1,port,0);
    return f->port92;
}
static void write_port(void *arg, uint16_t port, uint8_t val)
{
    record(arg,2,port,val);
}
static void delay(void *arg, unsigned ms)
{
    record(arg,3,0,ms);
}
static int same(const struct fixture *f, const struct event *e, size_t count)
{
    if (f->overflow || f->count!=count) return 0;
    for (size_t i=0;i<count;++i)
        if (f->events[i].kind!=e[i].kind || f->events[i].port!=e[i].port ||
            f->events[i].value!=e[i].value) return 0;
    return 1;
}
#define CHECK(c,n) do { if (!(c)) return (n); } while (0)
int main(void)
{
    struct fixture f={0};
    struct amd64_shutdown_io io={read_port,write_port,delay,&f};
    const struct event reset_common[]={
        {2,0x64,0xfe},{3,0,100},{2,0x64,0xfe},{3,0,100},
        {2,0xcf9,2},{2,0xcf9,6},{3,0,500},{1,0x92,0}
    };
    const struct event reset_present[]={
        {2,0x64,0xfe},{3,0,100},{2,0x64,0xfe},{3,0,100},
        {2,0xcf9,2},{2,0xcf9,6},{3,0,500},{1,0x92,0},
        {2,0x92,2},{2,0x92,3},{3,0,500}
    };
    const struct event reset_clear[]={
        {2,0x64,0xfe},{3,0,100},{2,0x64,0xfe},{3,0,100},
        {2,0xcf9,2},{2,0xcf9,6},{3,0,500},{1,0x92,0},
        {2,0x92,3},{3,0,500}
    };
    CHECK(amd64_pc_shutdown_mode(RB_AUTOBOOT,0)==AMD64_SHUTDOWN_RESET,1);
    CHECK(amd64_pc_shutdown_mode(RB_HALT,0)==AMD64_SHUTDOWN_HALT,2);
    CHECK(amd64_pc_shutdown_mode(RB_POWERDOWN,0)==AMD64_SHUTDOWN_POWEROFF,3);
    CHECK(amd64_pc_shutdown_mode(RB_POWERDOWN,1)==AMD64_SHUTDOWN_RESET,4);
    CHECK(amd64_pc_shutdown_mode(RB_HALT,1)==AMD64_SHUTDOWN_RESET,5);
    f.port92=0xff;
    amd64_pc_reset_attempts(&io);
    CHECK(same(&f,reset_common,sizeof(reset_common)/sizeof(reset_common[0])),6);
    f=(struct fixture){.port92=3};
    amd64_pc_reset_attempts(&io);
    CHECK(same(&f,reset_present,sizeof(reset_present)/sizeof(reset_present[0])),7);
    f=(struct fixture){.port92=2};
    amd64_pc_reset_attempts(&io);
    CHECK(same(&f,reset_clear,sizeof(reset_clear)/sizeof(reset_clear[0])),8);
    f=(struct fixture){0};
    amd64_pc_poweroff_attempt(&io);
    const char command[]="Shutdown";
    CHECK(f.count==sizeof(command)-1 && !f.overflow,9);
    for (unsigned i=0;i<sizeof(command)-1;++i)
        CHECK(f.events[i].kind==2 && f.events[i].port==0x8900 &&
            f.events[i].value==(unsigned char)command[i],10);
    return 0;
}
