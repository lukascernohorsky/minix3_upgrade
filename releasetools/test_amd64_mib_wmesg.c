#include "wmesg_numeric.h"
#include <limits.h>
#include <stddef.h>
int main(void)
{
    static const int endpoints[]={INT_MIN,INT_MAX,-1,0,1234567};
    for (size_t i=0;i<sizeof(endpoints)/sizeof(endpoints[0]);++i)
        for (int ipc=0;ipc<2;++ipc) {
            char full[32];
            snprintf(full,sizeof(full),"%s%d%s",ipc?"(":"",endpoints[i],ipc?")":"");
            for (size_t size=0;size<=sizeof(full);++size) {
                unsigned char target[34];
                memset(target,0x5a,sizeof(target));
                mib_wmesg_numeric((char *)target+1,size,endpoints[i],ipc);
                if (target[0]!=0x5a || target[size+1]!=0x5a) return 1;
                if (size) {
                    size_t n=strlen(full);
                    if (n>=size) n=size-1;
                    if (memcmp(target+1,full,n) || target[n+1]!=0) return 2;
                }
            }
        }
    puts("PASS actual numeric wait-channel formatting and bounded truncation");
    return 0;
}
