/* Exercise the exact production SCSI and BOT command/status functions.
 * Wire bytes are local arrays; no USB attachment or hardware execution. */
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "scsi.h"

static void check_command(int cmd, uint32_t lba, uint32_t blocks, int valid)
{
    mass_storage_cbw cbw;
    scsi_transfer t = {lba, blocks*512U};
    const uint8_t *wire = (const uint8_t *)&cbw;
    unsigned i;
    init_cbw(&cbw, 0x12345678U);
    if (!valid) {
        assert(create_scsi_cmd(&cbw,cmd,&t)==EXIT_FAILURE);
        assert(cbw.bCDBLength==0 && cbw.dCBWDataTransferLength==0);
        return;
    }
    assert(create_scsi_cmd(&cbw,cmd,&t)==EXIT_SUCCESS);
    assert(sizeof(cbw)==31 && wire[0]==0x55 && wire[1]==0x53 && wire[2]==0x42 && wire[3]==0x43);
    assert(wire[4]==0x78 && wire[5]==0x56 && wire[6]==0x34 && wire[7]==0x12);
    assert(cbw.dCBWDataTransferLength==blocks*512U && cbw.bCDBLength==10);
    assert(cbw.bCBWFlags==(cmd==SCSI_READ?0x80:0));
    assert(cbw.CBWCB[0]==cmd && cbw.CBWCB[1]==0 && cbw.CBWCB[6]==0 && cbw.CBWCB[9]==0);
    for (i=0;i<4;i++) assert(cbw.CBWCB[2+i]==(uint8_t)(lba>>(24-8*i)));
    assert(cbw.CBWCB[7]==(uint8_t)(blocks>>8) && cbw.CBWCB[8]==(uint8_t)blocks);
    for (i=10;i<16;i++) assert(cbw.CBWCB[i]==0);
}
static void check_status(int cmd, uint32_t expected, uint32_t actual, uint32_t residue, int valid)
{
    mass_storage_csw csw;
    init_csw(&csw);
    assert(sizeof(csw)==13);
    csw.dCSWSignature=CSW_SIGNATURE;
    csw.dCSWTag=123;
    csw.dCSWDataResidue=residue;
    csw.bCSWStatus=CSW_STATUS_GOOD;
    assert((check_csw(&csw,123,cmd,expected,actual)==EXIT_SUCCESS)==valid);
}
int main(void)
{
    const uint32_t addresses[]={0,1,0x7fffffffU,0x80000000U,0xffff0000U,0xfffffffeU,UINT32_MAX};
    const uint32_t counts[]={0,1,2,65534,65535,65536};
    uint8_t capacity[8];
    uint32_t lba,block;
    mass_storage_csw csw={CSW_SIGNATURE,1,0,CSW_STATUS_GOOD};
    mass_storage_cbw cbw;
    scsi_transfer t={0,513};
    unsigned i,j,k;
    int cmd;
    for(i=0;i<256;i++) {
        capacity[0]=(uint8_t)i; capacity[1]=0x91; capacity[2]=0x7e; capacity[3]=0x55;
        capacity[4]=0; capacity[5]=0; capacity[6]=2; capacity[7]=0;
        assert(check_read_capacity_reply(capacity,&lba,&block)==0);
        assert(lba==((uint32_t)i<<24|0x917e55U) && block==512);
        capacity[4]=(uint8_t)i;
        assert(check_read_capacity_reply(capacity,&lba,&block)==0 && block==((uint32_t)i<<24|512U));
    }
    for(i=0;i<sizeof(addresses)/sizeof(addresses[0]);i++)
        for(j=0;j<sizeof(counts)/sizeof(counts[0]);j++)
            for(k=0;k<2;k++)
                check_command(k?SCSI_WRITE:SCSI_READ, addresses[i], counts[j],
                    counts[j]&&counts[j]<=65535&&counts[j]-1<=UINT32_MAX-addresses[i]);
    init_cbw(&cbw,1); assert(create_scsi_cmd(&cbw,SCSI_READ,&t)==EXIT_FAILURE);
    assert(create_scsi_cmd(&cbw,SCSI_WRITE,NULL)==EXIT_FAILURE);
    for(k=0;k<2;k++) {
        cmd=k?SCSI_WRITE:SCSI_READ;
        check_status(cmd,1024,1024,0,1);
        check_status(cmd,1024,1024,1,0);
        check_status(cmd,1024,512,512,0);
        check_status(cmd,1024,512,0,0);
        check_status(cmd,1024,1025,0,0);
        check_status(cmd,1024,1024,1025,0);
        check_status(cmd,0,0,0,0);
        check_status(cmd,513,513,0,0);
    }
    check_status(SCSI_TEST_UNIT_READY,0,0,0,1);
    check_status(SCSI_TEST_UNIT_READY,0,0,1,0);
    check_status(SCSI_TEST_UNIT_READY,1,1,0,0);
    check_status(SCSI_READ_CAPACITY,8,8,0,1);
    check_status(SCSI_READ_CAPACITY,8,8,1,0);
    check_status(SCSI_READ_CAPACITY,8,7,0,0);
    check_status(SCSI_READ_CAPACITY,7,7,0,0);
    /* Valid variable-length replies, including padded full URBs; the
     * current service transport still rejects actual short URBs. */
    for(i=0;i<=37;i++) {
        check_status(SCSI_INQUIRY,36,36,i,i<=4);
        check_status(SCSI_INQUIRY,36,32,i,i==4);
    }
    for(i=0;i<=19;i++) {
        check_status(SCSI_REQUEST_SENSE,18,18,i,i<=4);
        check_status(SCSI_REQUEST_SENSE,18,14,i,i==4);
    }
    check_status(SCSI_MODE_SENSE,32,32,0,1);
    check_status(SCSI_MODE_SENSE,32,32,1,0);
    check_status(0xff,0,0,0,0);
    assert(check_csw(NULL,1,SCSI_TEST_UNIT_READY,0,0)==EXIT_FAILURE);
    assert(check_csw(&csw,2,SCSI_TEST_UNIT_READY,0,0)==EXIT_FAILURE);
    csw.dCSWSignature=0;assert(check_csw(&csw,1,SCSI_TEST_UNIT_READY,0,0)==EXIT_FAILURE);
    csw.dCSWSignature=CSW_SIGNATURE;
    for(i=1;i<=255;i++) {csw.bCSWStatus=(uint8_t)i;assert(check_csw(&csw,1,SCSI_TEST_UNIT_READY,0,0)==EXIT_FAILURE);}
    puts("USB storage actual BOT/SCSI: 512 high-byte decoding, 84 command boundary cases, 116 variable-residue cases and status checks passed");
    return 0;
}
