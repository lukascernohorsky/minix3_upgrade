/* Validate the two actual Berkeley DB indexes against libc's V1 record
 * layout. No lookup of host accounts and no target code execution. */
#include "nbtool_config.h"
#include <sys/types.h>
#include <db.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void check(int ok)
{
    if (!ok) {
        fputs("invalid login qualification database\n", stderr);
        exit(1);
    }
}

static DBT lookup(DB *db, void *bytes, size_t len)
{
    DBT key, data;
    key.data=bytes;
    key.size=len;
    check(db->get(db,&key,&data,0)==0);
    return data;
}

static void verify(const char *file, const char *hash)
{
    DB *db=dbopen(file,O_RDONLY,0,DB_HASH,NULL);
    unsigned char uidkey[]={'3',0xe9,3,0,0};
    unsigned char expected[256];
    const unsigned char fields[]={
        0xe9,3,0,0, 0xe9,3,0,0, 0,0,0,0,0,0,0,0, 0
    };
    const char strings[]="Boot QA\0/home/bootqa\0/bin/sh\0"
                         "\0\0\0\0\0\0\0";
    check(db!=NULL);
    DBT v=lookup(db,"VERSION",8);
    check(v.size==4 && !memcmp(v.data,"\1\0\0\0",4));
    DBT root=lookup(db,"1root",5);
    check(root.size>=7 && !memcmp(root.data,"root\0*\0",7));
    size_t n=7;
    memcpy(expected,"bootqa",n);
    memcpy(expected+n,hash,strlen(hash)+1);
    n+=strlen(hash)+1;
    memcpy(expected+n,fields,sizeof fields);
    n+=sizeof fields;
    memcpy(expected+n,strings,sizeof strings);
    n+=sizeof strings;
    DBT a=lookup(db,"1bootqa",7);
    check(a.size==n+4 && !memcmp(a.data,expected,n));
    DBT b=lookup(db,uidkey,sizeof uidkey);
    check(b.size==n+4 && !memcmp(b.data,expected,n));
    check(db->close(db)==0);
}

int main(int argc, char **argv)
{
    char hash[64];
    check(argc==4);
    FILE *f=fopen(argv[3],"r");
    check(f && fgets(hash,sizeof hash,f) && fclose(f)==0);
    hash[strcspn(hash,"\n")]=0;
    check(strlen(hash)==60);
    verify(argv[1],"*");
    verify(argv[2],hash);
    puts("PASS: locked root and bootqa by name and UID in both V1 indexes");
    return 0;
}
