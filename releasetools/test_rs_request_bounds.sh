#!/bin/sh
# Exercise the exact common RS scalar validation function, with no
# live requests, service control, kernel calls, or permission changes.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
src=$root/minix/servers/rs/request.c
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stddef.h>
#define OK 0
typedef int endpoint_t;
#define SELF ((endpoint_t) 123456)
C
# Use current real ABI bounds, not independently invented test limits.
for h in minix/include/minix/rs.h minix/include/minix/config.h minix/include/minix/com.h minix/servers/rs/const.h; do
    awk '$1=="#define" && $2 ~ /^(RSS_NR_IRQ|RSS_NR_IO|RSS_IRQ_ALL|RSS_IO_ALL|RS_NR_CONTROL|RS_MAX_LABEL_LEN|RS_CPU_DEFAULT|RS_CPU_BSP|NR_IRQ|NR_IO_RANGE|NR_SCHED_QUEUES|KERNEL|LAST_SPECIAL_PROC_NR|MAX_COMMAND_LEN|MAX_SCRIPT_LEN|MAX_IPC_LIST)$/ {
        sub(/\/\*.*/, ""); print
    }' "$root/$h" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
struct rs_start {
    size_t rss_ipclen, rss_cmdlen, rss_prognamelen, rss_scriptlen;
    int rss_nr_irq, rss_nr_io, rss_nr_control, rss_scheduler, rss_priority,
        rss_quantum, rss_cpu, rss_sigmgr;
};
static struct { unsigned processors_count, bsp_id; } machine;
C
awk '$0=="static int check_request(struct rs_start *rs_start)" {active=1; found++}
active {print}
active && $0=="}" {active=0; done++}
END {if(found!=1 || done!=1 || active) exit 1}' "$src" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static struct rs_start valid(void)
{
    struct rs_start v={.rss_ipclen=1,.rss_cmdlen=1,.rss_scheduler=KERNEL,
        .rss_priority=0,.rss_quantum=1,.rss_cpu=RS_CPU_DEFAULT,
        .rss_sigmgr=SELF};
    return v;
}
#define CASE(field,value,expected) do { \
    struct rs_start v=valid(); v.field=(value); \
    assert(check_request(&v)==(expected)); ++cases; \
} while(0)
int main(void)
{
    unsigned cases=0;
    machine.processors_count=4; machine.bsp_id=1;
    struct rs_start v=valid();
    assert(check_request(&v)==OK); ++cases;
    CASE(rss_ipclen,0,EINVAL);
    CASE(rss_ipclen,MAX_IPC_LIST-1,OK);
    CASE(rss_ipclen,MAX_IPC_LIST,EINVAL);
    CASE(rss_ipclen,SIZE_MAX,EINVAL);
    CASE(rss_cmdlen,0,EINVAL);
    CASE(rss_cmdlen,MAX_COMMAND_LEN-1,OK);
    CASE(rss_cmdlen,MAX_COMMAND_LEN,E2BIG);
    CASE(rss_prognamelen,RS_MAX_LABEL_LEN-1,OK);
    CASE(rss_prognamelen,RS_MAX_LABEL_LEN,E2BIG);
    CASE(rss_scriptlen,MAX_SCRIPT_LEN-1,OK);
    CASE(rss_scriptlen,MAX_SCRIPT_LEN,E2BIG);
    CASE(rss_nr_irq,-1,EINVAL);
    CASE(rss_nr_irq,RSS_NR_IRQ,OK);
    CASE(rss_nr_irq,RSS_IRQ_ALL,OK);
    CASE(rss_nr_irq,RSS_IRQ_ALL+1,EINVAL);
    CASE(rss_nr_io,-1,EINVAL);
    CASE(rss_nr_io,RSS_NR_IO,OK);
    CASE(rss_nr_io,RSS_IO_ALL,OK);
    CASE(rss_nr_io,RSS_IO_ALL+1,EINVAL);
    CASE(rss_nr_control,-1,EINVAL);
    CASE(rss_nr_control,RS_NR_CONTROL,OK);
    CASE(rss_nr_control,RS_NR_CONTROL+1,EINVAL);
    CASE(rss_priority,-1,EINVAL);
    CASE(rss_priority,NR_SCHED_QUEUES-1,OK);
    CASE(rss_priority,NR_SCHED_QUEUES,EINVAL);
    CASE(rss_quantum,0,EINVAL);
    CASE(rss_scheduler,LAST_SPECIAL_PROC_NR,OK);
    CASE(rss_scheduler,LAST_SPECIAL_PROC_NR+1,EINVAL);
    CASE(rss_sigmgr,LAST_SPECIAL_PROC_NR,OK);
    CASE(rss_sigmgr,LAST_SPECIAL_PROC_NR+1,EINVAL);
    CASE(rss_cpu,-3,EINVAL);
    for (int c=0;c<=5;c++) {
        v=valid(); v.rss_cpu=c;
        assert(check_request(&v)==OK);
        assert(v.rss_cpu==(c<4 ? c : 1)); ++cases;
    }
    v=valid(); v.rss_cpu=RS_CPU_BSP;
    assert(check_request(&v)==OK && v.rss_cpu==1); ++cases;
    v=valid(); v.rss_cpu=RS_CPU_DEFAULT;
    assert(check_request(&v)==OK && v.rss_cpu==RS_CPU_DEFAULT); ++cases;
    machine.processors_count=0; CASE(rss_cpu,RS_CPU_BSP,EINVAL);
    machine.processors_count=4; machine.bsp_id=4;
    CASE(rss_cpu,RS_CPU_BSP,EINVAL);
    printf("PASS: common ordinary RS metadata and scheduling bounds (%u cases)\n",cases);
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RS_BOUNDS_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
# Verify the real request entry points use the common check in the
# right order, without touching or emulating the authority check.
awk '
/^int do_edit\(message \*m_ptr\)/ {edit=1}
/^}/ && edit {edit=0}
edit && /check_call_permission\(/ {auth=NR}
edit && /check_request\(&rs_start\)/ {validate=NR}
edit && /sched_stop\(/ {stop=NR}
END {if (!auth || !validate || !stop || !(auth<validate && validate<stop)) exit 1}
' "$src"
echo 'PASS: RS_EDIT validates after authorization and before scheduler stop'
