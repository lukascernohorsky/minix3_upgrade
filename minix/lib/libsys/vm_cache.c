
#include "syslib.h"

#include <string.h>
#include <assert.h>
#include <errno.h>
#include <stdint.h>

#include <sys/mman.h>

#include <minix/vm.h>
#include <minix/sysutil.h>

#include <machine/param.h>
#include <machine/vmparam.h>

static int vm_cachecall(message *m, int call, void *addr, dev_t dev,
	off_t dev_offset, ino_t ino, off_t ino_offset, u32_t *flags,
	int blocksize, int setflags)
{
    /* The cache request ABI has an eight-bit count in all IPC profiles.
     * Validate before narrowing: 256 pages used to wrap to zero and 257
     * pages could silently map or forget only one page. */
    if (blocksize <= 0 || blocksize % PAGE_SIZE ||
        blocksize / PAGE_SIZE > UINT8_MAX)
        return EINVAL;

    if(ino_offset % PAGE_SIZE)
    	panic("inode offset %lld should be a multiple of pagesize %d\n",
		(long long)ino_offset, PAGE_SIZE);

    if(dev_offset % PAGE_SIZE)
    	panic("dev offset offset %lld should be a multiple of pagesize %d\n",
		(long long)dev_offset, PAGE_SIZE);

    memset(m, 0, sizeof(*m));

    assert(dev != NO_DEV);

    m->m_vmmcp.dev_offset = dev_offset;
    m->m_vmmcp.ino_offset = ino_offset;
    m->m_vmmcp.ino = ino;
    m->m_vmmcp.block = addr;
    m->m_vmmcp.flags_ptr = flags;
    m->m_vmmcp.dev = dev;
    m->m_vmmcp.pages = blocksize / PAGE_SIZE;
    m->m_vmmcp.flags = setflags;

    return _taskcall(VM_PROC_NR, call, m);
}

int vm_map_cacheblock_status(dev_t dev, off_t dev_offset,
    ino_t ino, off_t ino_offset, u32_t *flags, int blocksize, void **result)
{
    message m;
    int r;
    if (!result) return EINVAL;
    *result=MAP_FAILED;
    r=vm_cachecall(&m,VM_MAPCACHEPAGE,NULL,dev,dev_offset,
        ino,ino_offset,flags,blocksize,0);
    if (r==OK) *result=m.m_vmmcp_reply.addr;
    return r;
}

void *vm_map_cacheblock(dev_t dev, off_t dev_offset,
	ino_t ino, off_t ino_offset, u32_t *flags, int blocksize)
{
    void *result;
    if (vm_map_cacheblock_status(dev,dev_offset,ino,ino_offset,flags,
        blocksize,&result)!=OK) return MAP_FAILED;
    return result;
}

int vm_set_cacheblock(void *block, dev_t dev, off_t dev_offset,
	ino_t ino, off_t ino_offset, u32_t *flags, int blocksize, int setflags)
{
	message m;

	return vm_cachecall(&m, VM_SETCACHEPAGE, block, dev, dev_offset,
		ino, ino_offset, flags, blocksize, setflags);
}

int vm_forget_cacheblock(dev_t dev, off_t dev_offset, int blocksize)
{
	message m;

	return vm_cachecall(&m, VM_FORGETCACHEPAGE, NULL, dev, dev_offset,
		VMC_NO_INODE, 0, 0, blocksize, 0);
}

int
vm_clear_cache(dev_t dev)
{
	message m;

	assert(dev != NO_DEV);

	memset(&m, 0, sizeof(m));

	m.m_vmmcp.dev = dev;

	return _taskcall(VM_PROC_NR, VM_CLEARCACHE, &m);
}
