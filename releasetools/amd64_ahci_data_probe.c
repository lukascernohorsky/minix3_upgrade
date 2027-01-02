/*
 * Disposable SATA qualification fixture.
 * Host mode creates/verifies regular files only; guest mode accepts only
 * a whole MINIX block device with the exact freshly generated contents.
 * This is not an installation utility and is never installed by default.
 */
#define _POSIX_C_SOURCE 200809L
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#ifdef __minix
#include <sys/ioctl.h>
#include <minix/partition.h>
#include <sys/ioc_disk.h>
#endif

enum { SECTOR = 512, SECTORS = 32768, FIRST_WRITE = 8, LAST_WRITE = SECTORS-1 };
#define DISK_BYTES ((off_t)SECTOR * SECTORS)

static int valid_nonce(const char *nonce)
{
    size_t i;
    if (strlen(nonce) != 32) return 0;
    for (i = 0; i < 32; ++i)
        if (!strchr("0123456789abcdef", nonce[i])) return 0;
    return 1;
}

static void expected(unsigned n, int written, const char *nonce,
    unsigned char buf[SECTOR])
{
    const char *tag = NULL;
    memset(buf, 0, SECTOR);
    if (n == 0) tag = "MINIX-AHCI-SCRATCH-";
    else if (written && n == FIRST_WRITE) tag = "MINIX-AHCI-WRITE-A-";
    else if (written && n == LAST_WRITE) tag = "MINIX-AHCI-WRITE-B-";
    if (tag) {
        size_t len = strlen(tag);
        memcpy(buf, tag, len);
        memcpy(buf + len, nonce, 32);
    }
}

static int write_sector(int fd, unsigned n, const unsigned char buf[SECTOR])
{
    ssize_t rc;
    do { rc = pwrite(fd, buf, SECTOR, (off_t)n * SECTOR); }
    while (rc < 0 && errno == EINTR);
    return rc == SECTOR ? 0 : -1;
}

static int check_contents(int fd, int written, const char *nonce)
{
    enum { CHUNK = 16 };
    unsigned n, i;
    static unsigned char buf[SECTOR * CHUNK];
    unsigned char want[SECTOR];
    ssize_t rc;
    for (n = 0; n < SECTORS; n += CHUNK) {
        do { rc = pread(fd, buf, sizeof(buf), (off_t)n * SECTOR); }
        while (rc < 0 && errno == EINTR);
        if (rc != (ssize_t)sizeof(buf)) return -1;
        for (i = 0; i < CHUNK; ++i) {
            expected(n+i, written, nonce, want);
            if (memcmp(buf + i*SECTOR, want, SECTOR)) return -1;
        }
    }
    return 0;
}

static int finish(int fd, int rc)
{
    if (close(fd) < 0) rc = 1;
    if (rc) fputs("AHCI fixture check failed; no success evidence\n", stderr);
    return rc;
}

int main(int argc, char **argv)
{
    int fd;
    struct stat st;
    unsigned char buf[SECTOR];
#ifdef __minix
    struct part_geom geom;
    const char *device;
    const char *nonce;
    int rc = 1, verify_only = 0, check_only = 0;
    /* An initial read-only check distinguishes device readiness from actual
     * write/flush qualification. A fresh guest may also verify persisted
     * contents using the same read-only path. */
    if (argc == 4) {
        verify_only = !strcmp(argv[1], "--verify-only");
        check_only = !strcmp(argv[1], "--check-only");
        if (!verify_only && !check_only) return 2;
        ++argv;
        --argc;
    }
    /* Only the whole disk in the isolated guest, no partition or alias. */
    if (argc != 3 || !valid_nonce(argv[2])) return 2;
    device = argv[1];
    nonce = argv[2];
    if (strlen(device) != 9 || memcmp(device, "/dev/c0d", 8) ||
        device[8] < '0' || device[8] > '7') return 2;
    fd = open(device, ((verify_only || check_only) ? O_RDONLY : O_RDWR) | O_NOFOLLOW);
    if (fd < 0) { perror("AHCI scratch open"); return 1; }
    if (fstat(fd, &st) < 0) {
        perror("AHCI scratch fstat");
        return finish(fd, 1);
    }
    if (!S_ISBLK(st.st_mode)) {
        fputs("AHCI scratch is not a block device\n", stderr);
        return finish(fd, 1);
    }
    if (ioctl(fd, DIOCGETP, &geom) < 0) {
        perror("AHCI scratch DIOCGETP");
        return finish(fd, 1);
    }
    if (geom.base != 0 || geom.size != (u64_t)DISK_BYTES) {
        fputs("AHCI scratch geometry not verified\n", stderr);
        return finish(fd, 1);
    }
    if (verify_only || check_only) {
        if (check_contents(fd, verify_only, nonce)) {
            fputs(verify_only ? "AHCI persisted scratch bytes not verified\n" :
                "AHCI scratch initial bytes not verified\n", stderr);
            return finish(fd, 1);
        }
        rc = finish(fd, 0);
        if (!rc && (puts(verify_only ? "MINIX_AHCI_PERSISTED_READ_OK" :
            "MINIX_AHCI_INITIAL_READ_OK") == EOF || fflush(stdout) == EOF))
            rc = 1;
        return rc;
    }
    if (check_contents(fd, 0, nonce)) {
        fputs("AHCI scratch initial bytes not verified\n", stderr);
        return finish(fd, 1);
    }
    /* All 16 MiB were checked before the first write. Two ordinary
     * sector writes and a real existing block device flush ioctl. */
    expected(FIRST_WRITE, 1, nonce, buf);
    if (write_sector(fd, FIRST_WRITE, buf)) {
        fputs("AHCI first scratch write failed\n", stderr);
        return finish(fd, 1);
    }
    expected(LAST_WRITE, 1, nonce, buf);
    if (write_sector(fd, LAST_WRITE, buf)) {
        fputs("AHCI final scratch write failed\n", stderr);
        return finish(fd, 1);
    }
    if (ioctl(fd, DIOCFLUSH) < 0) {
        perror("AHCI scratch DIOCFLUSH");
        return finish(fd, 1);
    }
    if (check_contents(fd, 1, nonce))
        fputs("AHCI scratch post-flush bytes not verified\n", stderr);
    else rc = 0;
    rc = finish(fd, rc);
    if (!rc && (puts("MINIX_AHCI_READ_WRITE_FLUSH_OK") == EOF ||
        fflush(stdout) == EOF)) rc = 1;
    return rc;
#else
    /* Host mode can never write an existing path, block device or symlink.
     * Host verification is read-only and compares the entire image. */
    int create, written, rc;
    if (argc != 4 || !valid_nonce(argv[3])) return 2;
    create = !strcmp(argv[1], "create");
    written = !strcmp(argv[1], "verify");
    if (!create && !written && strcmp(argv[1], "verify-empty")) return 2;
    fd = open(argv[2], (create ? O_WRONLY | O_CREAT | O_EXCL : O_RDONLY) |
        O_NOFOLLOW | O_NONBLOCK, 0600);
    if (fd < 0) return 1;
    if (fstat(fd, &st) < 0 || !S_ISREG(st.st_mode))
        return finish(fd, 1);
    if (create) {
        expected(0, 0, argv[3], buf);
        rc = ftruncate(fd, DISK_BYTES) < 0 || write_sector(fd, 0, buf) ||
            fsync(fd) < 0;
    } else {
        rc = st.st_size != DISK_BYTES || check_contents(fd, written, argv[3]);
    }
    rc = finish(fd, rc);
    if (!rc && written) puts("HOST_AHCI_COMPLETE_IMAGE_VERIFIED");
    return rc;
#endif
}
