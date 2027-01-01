#!/bin/sh
# Actual production AES known-answer regression for aligned/unaligned bytes.
# Public standard test vectors are not used as entropy or production keys.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
src="$root/minix/drivers/system/random/aes"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <sys/types.h>
#include "rijndael-api.h"
static const unsigned char message[16]={0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff};
static const unsigned char key[32]={0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31};
static const unsigned char cipher[3][16]={
 {0x69,0xc4,0xe0,0xd8,0x6a,0x7b,0x04,0x30,0xd8,0xcd,0xb7,0x80,0x70,0xb4,0xc5,0x5a},
 {0xdd,0xa9,0x7c,0xa4,0x86,0x4c,0xdf,0xe0,0x6e,0xaf,0x70,0xa0,0xec,0x0d,0x71,0x91},
 {0x8e,0xa2,0xb7,0xca,0x51,0x67,0x45,0xbf,0xea,0xfc,0x49,0x90,0x4b,0x49,0x60,0x89}};
int main(void){
    for(unsigned k=0;k<3;k++){
        rd_keyinstance ctx;
        assert(rijndael_makekey(&ctx,16+8*k,key)==0);
        for(unsigned i=0;i<4;i++)for(unsigned j=0;j<4;j++){
            _Alignas(4) unsigned char in[24],out[24],decoded[24];
            memset(in,0x5a,sizeof in);memset(out,0x5a,sizeof out);memset(decoded,0x5a,sizeof decoded);
            memcpy(in+i,message,16);
            assert(rijndael_ecb_encrypt(&ctx,in+i,out+j,16,NULL)==16);
            assert(!memcmp(out+j,cipher[k],16)&&!memcmp(in+i,message,16));
            assert(rijndael_ecb_decrypt(&ctx,out+j,decoded+i,16,NULL)==16);
            assert(!memcmp(decoded+i,message,16));
            for(unsigned x=0;x<24;x++){
                if(x<i||x>=i+16)assert(in[x]==0x5a&&decoded[x]==0x5a);
                if(x<j||x>=j+16)assert(out[x]==0x5a);
            }
        }
    }
    puts("PASS: actual AES-128/192/256 public KAT, 48 alignment pairs, round trip and guard bytes");
    return 0;
}
C
case ${MINIX_AES_ALIGN_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Werror=pointer-to-int-cast "$@" -I"$src" \
    "$work/test.c" "$src/rijndael_api.c" "$src/rijndael_alg.c" -o "$work/test"
"$work/test"
