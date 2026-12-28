#include <stdint.h>
#include "trace_ticks.h"

int main(void)
{
    if (trace_ticks_elapsed(0,0,100)!=0) return 1;
    if (trace_ticks_elapsed(10,11,100)!=10000) return 2;
    if (trace_ticks_elapsed(10,11,60)!=16666) return 3;
    if (trace_ticks_elapsed(UINT32_MAX-1,1,100)!=30000) return 4;
    if (trace_ticks_elapsed(1,0,100)!=UINT32_MAX) return 5;
    if (trace_ticks_elapsed(0,1,0)!=UINT32_MAX) return 6;
    if (trace_ticks_elapsed(0,429497,100)!=UINT32_MAX) return 7;
    return 0;
}
