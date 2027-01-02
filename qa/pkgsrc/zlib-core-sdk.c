/* Ordinary installed zlib static API and gzip file roundtrip. */
#include <stdio.h>
#include <string.h>
#include <zlib.h>

int main(int argc, char **argv)
{
    static const unsigned char expected[] = {'M','I','N','I','X',0,0x80,0xff,'\n'};
    unsigned char compressed[128], data[32];
    uLongf compressed_len = sizeof(compressed), data_len = sizeof(data);
    gzFile file;
    int ok, n, eof;
    if (argc != 2 || strcmp(ZLIB_VERSION, "1.3.1") != 0 ||
        strcmp(zlibVersion(), "1.3.1") != 0)
        return 2;
    if (compress2(compressed, &compressed_len, expected, sizeof(expected),
            Z_BEST_COMPRESSION) != Z_OK ||
        uncompress(data, &data_len, compressed, compressed_len) != Z_OK ||
        data_len != sizeof(expected) || memcmp(data, expected, data_len) != 0)
        return 3;
    file = gzopen(argv[1], "wb");
    if (file == NULL)
        return 4;
    ok = gzwrite(file, expected, sizeof(expected)) == (int)sizeof(expected);
    if (gzclose(file) != Z_OK)
        ok = 0;
    if (!ok) {
        remove(argv[1]);
        return 5;
    }
    file = gzopen(argv[1], "rb");
    if (file == NULL) {
        remove(argv[1]);
        return 6;
    }
    n = gzread(file, data, sizeof(data));
    ok = n == (int)sizeof(expected) && memcmp(data, expected, sizeof(expected)) == 0;
    eof = gzread(file, data, sizeof(data));
    if (eof != 0 || !gzeof(file))
        ok = 0;
    if (gzclose(file) != Z_OK)
        ok = 0;
    if (remove(argv[1]) != 0)
        ok = 0;
    if (ok)
        puts("ZLIB_CORE_SDK_OK 1.3.1 compression/gzip roundtrip");
    return ok ? 0 : 7;
}
