#!/bin/sh
# Actual installed-profile EFI root selector, ordinary local UEFI paths.
# These fixtures are data only. No firmware, disks or guest privileged calls.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "native_efi_identity.h"
static void le32(uint8_t *p,uint32_t n)
{for(unsigned i=0;i<4;i++){p[i]=(uint8_t)n;n>>=8;}}
static void le64(uint8_t *p,uint64_t n)
{for(unsigned i=0;i<8;i++){p[i]=(uint8_t)n;n>>=8;}}
#define CHECK(x) do {if(!(x)){printf("EFI identity check %d: %s\n",__LINE__,#x);return 1;}}while(0)
int main(void)
{
    /* Ordinary SATA controller path + installed ESP hard-drive node + end. */
    uint8_t path[56]={3,18,10,0,0,0,0xff,0xff,0,0,4,1,42,0};
    path[52]=0x7f;path[53]=0xff;path[54]=4;
    uint8_t *hd=path+10;
    le32(hd+4,2);le64(hd+8,8255488);le64(hd+16,131072);
    hd[24]=0x12;hd[25]=0x34;hd[26]=0x56;hd[27]=0x78;hd[40]=1;hd[41]=1;
    char out[64], prior[64];
    const char mbr[]="rootmbr=12345678\0ahci=yes\0";
    const char gpt[]="rootesp=00112233445566778899aabbccddeeff\0ahci=yes\0";
    memset(out,0xa5,sizeof(out));
    CHECK(amd64_efi_sata_identity(path,sizeof(path),out,sizeof(out))==(int)sizeof(mbr));
    CHECK(!memcmp(out,mbr,sizeof(mbr)));
    memcpy(prior,out,sizeof(out));
    path[4]=3; /* ordinary move to SATA port 3: identity must not change */
    CHECK(amd64_efi_sata_identity(path,sizeof(path),out,sizeof(out))==(int)sizeof(mbr));
    CHECK(!memcmp(out,prior,sizeof(out)));
    le32(hd+4,1);le64(hd+8,2048);hd[40]=2;hd[41]=2;
    for(unsigned i=0;i<16;++i)hd[24+i]=(uint8_t)(i*17);
    CHECK(amd64_efi_sata_identity(path,sizeof(path),out,sizeof(out))==(int)sizeof(gpt));
    CHECK(!memcmp(out,gpt,sizeof(gpt)));
    memcpy(prior,out,sizeof(out));
    /* A caller buffer that cannot hold the ordinary identity is unchanged. */
    CHECK(amd64_efi_sata_identity(path,sizeof(path),out,sizeof(gpt)-1)<0);
    CHECK(!memcmp(out,prior,sizeof(out)));
    /* Valid removable-media device path is not a SATA installed profile. */
    uint8_t usb[]={3,5,6,0,1,0,0x7f,0xff,4,0};
    CHECK(amd64_efi_sata_identity(usb,sizeof(usb),out,sizeof(out))<0);
    CHECK(!memcmp(out,prior,sizeof(out)));
    puts("PASS: fixed native installed SATA selector uses raw MBR/GPT identity independent of port");
    return 0;
}
C
for mode in normal ubsan; do
    flags=
    [ "$mode" = normal ] || flags='-fsanitize=undefined -fno-sanitize-recover=all'
    "${CC:-cc}" -std=c17 -O2 -Wall -Wextra -Werror $flags \
        -Iminix/kernel/arch/x86_64/bootloader \
        minix/kernel/arch/x86_64/bootloader/native_efi_identity.c "$work/test.c" -o "$work/test"
    "$work/test"
done
