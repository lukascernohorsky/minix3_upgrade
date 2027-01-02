/* Host-only: verify that stripping an ordinary ELF64 service changes only
 * its non-runtime section metadata. The boot module retains full symbols. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct image { unsigned char *data; size_t len; };

static void
die(const char *reason)
{
    fprintf(stderr, "stripped service: %s\n", reason);
    exit(1);
}

static struct image
read_image(const char *path)
{
    FILE *f = fopen(path, "rb");
    long n;
    struct image image;
    if (!f || fseek(f, 0, SEEK_END) || (n = ftell(f)) < 64 ||
        (uintmax_t)n > SIZE_MAX || fseek(f, 0, SEEK_SET))
        die("cannot read ELF");
    image.len = (size_t)n;
    image.data = malloc(image.len);
    if (!image.data || fread(image.data, 1, image.len, f) != image.len ||
        fclose(f))
        die("incomplete ELF");
    return image;
}

static uint64_t
le(const unsigned char *p, unsigned n)
{
    uint64_t result = 0;
    for (unsigned i = 0; i < n; ++i)
        result |= (uint64_t)p[i] << (8 * i);
    return result;
}

static int
contains(const struct image *image, uint64_t off, uint64_t len)
{
    return off <= image->len && len <= image->len - off;
}

/* e_shoff, e_shentsize, e_shnum, e_shstrndx do not describe the
 * loaded segments. Everything else, including entry, is immutable. */
static int
section_header_field(uint64_t off)
{
    return (off >= 40 && off < 48) || (off >= 58 && off < 64);
}

static void
same_bytes(const struct image *a, const struct image *b,
    uint64_t off, uint64_t len)
{
    if (!contains(a, off, len) || !contains(b, off, len))
        die("segment outside file");
    for (uint64_t i = 0; i < len; ++i)
        if (!section_header_field(off+i) &&
            a->data[off+i] != b->data[off+i])
            die("runtime bytes changed");
}

int
main(int argc, char **argv)
{
    if (argc != 3) return 2;
    struct image a = read_image(argv[1]), b = read_image(argv[2]);
    const unsigned char *h = a.data;
    if (memcmp(h, "\177ELF\002\001\001", 7) ||
        le(h+16, 2) != 2 || le(h+18, 2) != 62 ||
        le(h+52, 2) != 64 || le(h+54, 2) != 56)
        die("not an AMD64 little-endian executable");
    same_bytes(&a, &b, 0, 64);
    uint64_t phoff = le(h+32, 8), phnum = le(h+56, 2);
    if (phoff < 64 || !phnum ||
        !contains(&a, phoff, phnum*56) ||
        !contains(&b, phoff, phnum*56) ||
        memcmp(a.data+phoff, b.data+phoff, (size_t)phnum*56))
        die("program headers changed or invalid");
    unsigned loads = 0;
    for (uint64_t i = 0; i < phnum; ++i) {
        const unsigned char *ph = a.data+phoff+i*56;
        uint64_t type = le(ph, 4), off = le(ph+8, 8),
            filesz = le(ph+32, 8), memsz = le(ph+40, 8);
        if (type == 1) {
            if (filesz > memsz) die("invalid load segment");
            ++loads;
        }
        if (filesz) same_bytes(&a, &b, off, filesz);
    }
    if (!loads || b.len > a.len) die("invalid stripped executable");
    printf("PASS: exact ELF64 program headers and runtime bytes (%zu -> %zu bytes)\n",
        a.len, b.len);
    free(a.data);
    free(b.data);
    return 0;
}
