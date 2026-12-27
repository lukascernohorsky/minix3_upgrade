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
size_t strlen(const char *s)
{
    size_t n=0;
    while (s[n]) ++n;
    return n;
}
void *memchr(const void *p,int c,size_t n)
{
    const unsigned char *s=p;
    for (size_t i=0;i<n;++i) if (s[i]==(unsigned char)c) return (void *)(s+i);
    return NULL;
}
