/* Ordinary library initialization and digest/RNG checks; no connections. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <openssl/opensslv.h>

int main(int argc, char **argv)
{
    static const unsigned char expected[32] = {
        0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
        0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad
    };
    unsigned char digest[EVP_MAX_MD_SIZE], random[32];
    unsigned int length = 0;
    EVP_MD *md = NULL;
    SSL_CTX *ctx = NULL;
    int ok = 0;
    if (argc != 2 || OPENSSL_VERSION_MAJOR != atoi(argv[1]) ||
        strcmp(OpenSSL_version(OPENSSL_VERSION_STRING), argv[1]) != 0)
        return 2;
    md = EVP_MD_fetch(NULL, "SHA256", NULL);
    if (md == NULL || !EVP_Digest("abc", 3, digest, &length, md, NULL) ||
        length != sizeof(expected) || memcmp(digest, expected, sizeof(expected)) != 0)
        goto done;
    if (RAND_bytes(random, sizeof(random)) != 1 || RAND_status() != 1)
        goto done;
    ctx = SSL_CTX_new(TLS_method());
    if (ctx == NULL)
        goto done;
    ok = 1;
done:
    SSL_CTX_free(ctx);
    EVP_MD_free(md);
    if (ok)
        printf("OPENSSL_HOST_CORE_OK %s EVP/SHA256, RNG success, TLS context only\n", argv[1]);
    return ok ? 0 : 1;
}
