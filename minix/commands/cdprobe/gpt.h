#ifndef MINIX_CDPROBE_GPT_H
#define MINIX_CDPROBE_GPT_H
/* Read-only native GPT identity audit for 512-byte logical sectors.
 * Input GUID is the 16 raw bytes encoded as lowercase hex, as on disk
 * and in an EFI Hard Drive device path. No MINIX partition mapping yet.
 */
int gpt_probe(const char *, const char *, const char *);
#endif
