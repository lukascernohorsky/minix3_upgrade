/* Host functional check of the actual shared driver announcement key code. */
#include <assert.h>
#include <string.h>
#include "driver_announce_key.h"
int main(void)
{
    char out[8];
    const char nonterm[3]={'x','y','z'};
    memset(out,'?',sizeof out);
    assert(driver_announce_key(out,sizeof out,"blk:","abc",4)==0);
    assert(strcmp(out,"blk:abc")==0);
    memset(out,'?',sizeof out);
    assert(driver_announce_key(out,sizeof out,"blk:","abcd",5)==-1);
    assert(memcmp(out,"????????",8)==0);
    assert(driver_announce_key(out,sizeof out,"x",nonterm,sizeof nonterm)==-1);
    assert(memcmp(out,"????????",8)==0);
    assert(driver_announce_key(out,0,"blk:","",1)==-1);
    assert(memcmp(out,"????????",8)==0);
    assert(driver_announce_key(out,sizeof out,"","",1)==0 && out[0]==0);
    return 0;
}
