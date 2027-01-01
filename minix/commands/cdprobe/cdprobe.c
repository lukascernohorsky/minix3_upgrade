/*
 * This file contains some code to guess where we have to load the
 * RAM image device from, if started from CD. (In this case it's hard
 * to tell where this is without diving into BIOS heuristics.)
 *
 * There is some nasty hard-codery in here ( MINIX cd label) that can be
 * improved on.
 *
 * Changes:
 *   Jul 14, 2005   Created (Ben Gras)
 *   Feb 10, 2006   Changed into a standalone program (Philip Homburg)
 *   May 25, 2015   Installation CD overhaul (Jean-Baptiste Boric)
 */

#define CD_SECTOR	2048
#define SUPER_OFF	1024
#define AT_MINORS	8
#define MAGIC_OFF	24

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "gpt.h"

/* Installed EFI media use the raw MBR disk signature in byte order.
 * Probe the AHCI driver's eight minor slots (IDE has four), and never
 * choose between clones. Firmware port numbers are not MINIX disk numbers. */
static int
find_mbr(const char *id)
{
	char path[] = "/dev/c0d0", actual[9];
	unsigned char mbr[CD_SECTOR];
	int fd, disk, match = -1;
	ssize_t n;

	if (strlen(id) != 8 || strspn(id, "0123456789abcdef") != 8 ||
	    strcmp(id, "00000000") == 0)
		return 1;
	for (disk = 0; disk < AT_MINORS; disk++) {
		path[8] = '0' + disk;
		fd = open(path, O_RDONLY);
		if (fd < 0) {
			if (errno == ENXIO || errno == ENODEV || errno == ENOENT)
				continue;
			perror(path);
			return 1;
		}
		do { n = read(fd, mbr, sizeof(mbr)); } while (n < 0 && errno == EINTR);
		if (close(fd) < 0) {
			perror(path);
			return 1;
		}
		if (n < 512) {
			fprintf(stderr, "Cannot read MBR on %s\n", path);
			return 1;
		}
		if (mbr[510] != 0x55 || mbr[511] != 0xaa)
			continue;
		snprintf(actual, sizeof(actual), "%02x%02x%02x%02x",
		    mbr[440], mbr[441], mbr[442], mbr[443]);
		if (strcmp(id, actual) != 0)
			continue;
		if (match >= 0) {
			fprintf(stderr, "Duplicate boot disk signature %s\n", id);
			return 1;
		}
		if (mbr[450] != 0x81 || mbr[466] != 0xef)
			return 1;
		match = disk;
	}
	if (match < 0)
		return 1;
	printf("/dev/c0d%dp0s0\n", match);
	return 0;
}

/* Resolve a fixed-profile GPT root by the unique ESP partition GUID.
 * Scan all supported controller-0 minors; refuse duplicate disk identities. */
static int
find_gpt(const char *id)
{
    char path[] = "/dev/c0d0";
    int disk, match = -1, r;
    if (strlen(id)!=32 || strspn(id,"0123456789abcdef")!=32 ||
        strcmp(id,"00000000000000000000000000000000")==0)
        return 1;
    for (disk=0; disk<AT_MINORS; disk++) {
        path[8]='0'+disk;
        r=gpt_root_disk(path,id);
        if (r<0) {
            fprintf(stderr,"Cannot safely resolve GPT on %s\n",path);
            return 1;
        }
        if (!r) continue;
        if (match>=0) {
            fprintf(stderr,"Duplicate GPT ESP identity %s\n",id);
            return 1;
        }
        match=disk;
    }
    if (match<0) return 1;
    printf("/dev/c0d%dp1\n",match);
    return 0;
}

int main(int argc, char **argv)
{
	const int probelist[AT_MINORS] = { 2, 3, 1, 0, 6, 7, 5, 4 };
	int controller, disk, r, fd;
	off_t pos;
	char name[] = "/dev/c0dX";
	char pvd[CD_SECTOR];

	if (argc == 5 && strcmp(argv[1], "-G") == 0)
		return gpt_probe(argv[2], argv[3], argv[4]);
	if (argc == 3 && strcmp(argv[1], "-P") == 0)
		return find_gpt(argv[2]);
	if (argc == 3 && strcmp(argv[1], "-M") == 0)
		return find_mbr(argv[2]);
	if (argc != 1)
		return 1;

	for(controller = 0; controller <= 1; controller++) {
		name[6] = '0' + controller;
		for(disk = 0; disk < AT_MINORS; disk++) {
			name[8]= '0' + probelist[disk];

			fprintf(stderr, "Trying %s  \r", name);
			fflush(stderr);

			fd = open(name, O_RDONLY);
			if (fd < 0) {
				if (errno != ENXIO && errno != ENODEV && errno != ENOENT)
					fprintf(stderr, "open '%s' failed: %s\n",
					        name, strerror(errno));
				continue;
			}

			/* Try to read PVD. */
			pos = lseek(fd, 16*CD_SECTOR, SEEK_SET);
			if (pos != 16*CD_SECTOR) {
				close(fd);
				continue;
			}
			do { r = read(fd, pvd, sizeof(pvd)); } while (r < 0 && errno == EINTR);
			if (close(fd) < 0) {
				perror(name);
				continue;
			}
			if (r != sizeof(pvd)) {
				continue;
			}

			/* Check PVD ID. */
			if (pvd[0] !=  1  || pvd[1] != 'C' || pvd[2] != 'D' ||
			    pvd[3] != '0' || pvd[4] != '0' || pvd[5] != '1' ||
			    pvd[6] != 1 ||
			    strncmp(pvd + 40, "MINIX", 5) != 0) {
				continue;
			}

			fprintf(stderr, "\nFound.\n");
			printf("%s\n", name);
			return 0;
		}
	}

	fprintf(stderr, "\nNot found.\n");
	return 1;
}
