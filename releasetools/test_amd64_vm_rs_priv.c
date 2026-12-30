/* Host-only fixture for the actual native VM call encoder and receiver.
 * No kernel, VM address space or ACL is modified by this test. */
#define _MAIN 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <errno.h>
#include "glo.h"
#include "proto.h"
#include <stdio.h>
#include <string.h>

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define FIXTURE_SLOT 20
static unsigned transported, received, present, is_system;
static bitchunk_t recorded[VM_CALL_MASK_SIZE];
static const endpoint_t fixture_endpoint=FIXTURE_SLOT;

int vm_isokendpt(endpoint_t ep, int *proc)
{
    if (ep!=fixture_endpoint) return EINVAL;
    *proc=FIXTURE_SLOT;
    return OK;
}

/* Record transport output only; do not model or execute permissions. */
void acl_set(struct vmproc *vmp, bitchunk_t *mask, int sys_proc)
{
    if (vmp!=&vmproc[FIXTURE_SLOT]) __builtin_trap();
    ++received;
    present=mask!=NULL;
    is_system=sys_proc;
    if (mask) memcpy(recorded,mask,sizeof(recorded));
    else memset(recorded,0,sizeof(recorded));
}

int _taskcall(endpoint_t who, int call, message *m)
{
    if (who!=VM_PROC_NR || call!=VM_RS_SET_PRIV) __builtin_trap();
    ++transported;
    m->m_source=RS_PROC_NR;
    m->m_type=call;
    return do_rs_set_priv(m);
}

int main(void)
{
    bitchunk_t mask[VM_CALL_MASK_SIZE]={3,1};
    CHECK(sizeof(mess_native_vm_rs_priv)==56);
    CHECK(sizeof(message)==MINIX_IPC_MESSAGE_BYTES);
    CHECK(vm_set_priv(fixture_endpoint,mask,1)==OK);
    CHECK(transported==1 && received==1 && present && is_system);
    CHECK(recorded[0]==3 && recorded[1]==1);
    /* User-process inheritance has an explicitly absent mask. */
    CHECK(vm_set_priv(fixture_endpoint,NULL,0)==OK);
    CHECK(transported==2 && received==2 && !present && !is_system);
    CHECK(vm_set_priv(fixture_endpoint,NULL,1)==EINVAL);
    CHECK(vm_set_priv(fixture_endpoint,mask,2)==EINVAL);
    CHECK(transported==2 && received==2);
    /* Empty measured mask and absent mask are different records. */
    memset(mask,0,sizeof(mask));
    CHECK(vm_set_priv(fixture_endpoint,mask,0)==OK);
    CHECK(transported==3 && received==3 && present && !is_system);
    CHECK(!recorded[0] && !recorded[1]);
    mess_native_vm_rs_priv wire;
    memset(&wire,0,sizeof(wire));
    CHECK(!minix_native_vm_rs_priv_valid(&wire));
    CHECK(minix_native_vm_rs_priv_pack(&wire,fixture_endpoint,mask,1));
    CHECK(minix_native_vm_rs_priv_valid(&wire));
    CHECK(wire.target==fixture_endpoint && wire.mask_present==1);
    mess_native_vm_rs_priv previous=wire;
    CHECK(!minix_native_vm_rs_priv_pack(&wire,fixture_endpoint,NULL,1));
    CHECK(memcmp(&wire,&previous,sizeof(wire))==0);
    CHECK(minix_native_vm_rs_priv_valid(&wire));
    memset(&wire,0xff,sizeof(wire));
    CHECK(!minix_native_vm_rs_priv_valid(&wire));
    CHECK(minix_native_vm_rs_priv_pack(&wire,fixture_endpoint,NULL,0));
    CHECK(wire.target==fixture_endpoint && !wire.system_process && !wire.mask_present);
    CHECK(!wire.mask[0] && !wire.mask[1]);
    for (unsigned i=0;i<sizeof(wire.reserved);i++) CHECK(!wire.reserved[i]);
    CHECK(minix_native_vm_rs_priv_valid(&wire));
    wire.reserved[0]=1;
    CHECK(!minix_native_vm_rs_priv_valid(&wire));
    puts("PASS: actual native RS/VM inline mask transport; explicit absent mask and wire version");
    return 0;
}
