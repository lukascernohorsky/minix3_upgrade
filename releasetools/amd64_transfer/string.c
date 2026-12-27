#include <stddef.h>
void *memcpy(void *d,const void *s,size_t n)
{
    for (size_t i=0;i<n;i++) ((unsigned char *)d)[i]=((const unsigned char *)s)[i];
    return d;
}
void *memset(void *d,int c,size_t n)
{
    for (size_t i=0;i<n;i++) ((unsigned char *)d)[i]=c;
    return d;
}
int memcmp(const void *d,const void *s,size_t n)
{
    for(size_t i=0;i<n;i++){
        int r=((const unsigned char *)d)[i]-((const unsigned char *)s)[i];
        if(r) return r;
    }
    return 0;
}
