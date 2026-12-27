/* Exercise the exact device-independent ATA implementation without I/O. */
#include "ata_taskfile.h"
#ifdef ATA_TASKFILE_FREESTANDING
#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
#else
#include <assert.h>
#include <stdio.h>
#define CHECK(x) assert(x)
#endif
static void put(uint8_t *id, unsigned word, uint64_t value, unsigned count)
{
	unsigned i;
	for (i = 0; i < count * 2; i++) id[word * 2 + i] = (uint8_t)(value >> (i * 8));
}
static int checks(void)
{
	uint8_t id[512] = {0};
	struct ata_taskfile_geometry g = {0};
	struct command cmd;
	bool ext;
	uint64_t block = 99, disk = ATA_TF_LBA48_COUNT * 512;
	unsigned count, w, d;
	put(id, 0, 0x40, 1); put(id,49,0x200,1); put(id,83,0x4400,1);
	put(id,106,0x6003,1); put(id,100,UINT64_C(0x123456789ab),4);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK);
	CHECK(g.lba && g.lba48 && g.sectors==UINT64_C(0x123456789ab));
	CHECK(g.cylinders==65535 && g.heads==16 && g.sectors_per_track==63);
	put(id,100,ATA_TF_LBA48_COUNT,4);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK);
	CHECK(g.sectors==ATA_TF_LBA48_COUNT);
	put(id,100,ATA_TF_LBA48_COUNT+1,4);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	CHECK(g.sectors==ATA_TF_LBA48_COUNT);
	put(id,100,0,4); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	put(id,100,ATA_TF_LBA48_COUNT,4); put(id,106,0x5000,1); put(id,117,2048,2);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_UNSUPPORTED_LOGICAL_SECTOR);
	put(id,117,0,2); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_UNSUPPORTED_LOGICAL_SECTOR);
	put(id,106,0,1); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK);
	CHECK(ata_taskfile_identify(id,511,&g)==ATA_IDENTIFY_INVALID);
	put(id,0,0x8000,1); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	put(id,0,4,1); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	put(id,0,0x40,1); put(id,83,0x8400,1); put(id,60,ATA_TF_LBA28_COUNT,2);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK && !g.lba48 && g.lba);
	CHECK(g.sectors==ATA_TF_LBA28_COUNT);
	put(id,60,ATA_TF_LBA28_COUNT+1,2);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	put(id,49,0,1); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_INVALID);
	put(id,1,100,1); put(id,3,4,1); put(id,6,17,1);
	CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK && !g.lba && g.sectors==6800);
	put(id,49,0x200,1); CHECK(ata_taskfile_identify(id,512,&g)==ATA_IDENTIFY_OK && !g.lba);
	CHECK(ata_taskfile_plan(&g,0xa0,69,1,false,false,&cmd,&ext));
	CHECK(!ext && cmd.cyl_lo==1 && cmd.cyl_hi==0 && cmd.sector==2 && cmd.ldh==0xa0);
	CHECK(!ata_taskfile_plan(&g,0xa0,6799,2,false,false,&cmd,&ext));
	g.sectors=ATA_TF_LBA28_COUNT; g.lba=true; g.lba48=false;
	CHECK(ata_taskfile_plan(&g,0xe0,ATA_TF_LBA28_COUNT-1,1,false,false,&cmd,&ext));
	CHECK(!ext && cmd.ldh==0xef && cmd.sector==255);
	CHECK(!ata_taskfile_plan(&g,0xe0,ATA_TF_LBA28_COUNT-1,2,false,false,&cmd,&ext));
	g.sectors=ATA_TF_LBA48_COUNT; g.lba48=true;
	CHECK(ata_taskfile_plan(&g,0xe0,ATA_TF_LBA48_PREFERENCE-1,2,false,false,&cmd,&ext)&&ext);
	CHECK(ata_taskfile_plan(&g,0xe0,ATA_TF_LBA48_PREFERENCE-1,1,false,false,&cmd,&ext)&&!ext);
	for (w=0;w<2;w++) for (d=0;d<2;d++) for(count=1;count<=256;count++) {
		CHECK(ata_taskfile_plan(&g,0xf0,UINT64_C(0x123456789abc),count,w,d,&cmd,&ext));
		CHECK(ext && cmd.ldh==0xf0 && cmd.count==(uint8_t)count && cmd.count_prev==(count>>8));
		CHECK(cmd.sector==0xbc && cmd.cyl_lo==0x9a && cmd.cyl_hi==0x78 && cmd.sector_prev==0x56 && cmd.cyl_lo_prev==0x34 && cmd.cyl_hi_prev==0x12);
		CHECK(cmd.command==(d?(w?0x35:0x25):(w?0x34:0x24)));
	}
	CHECK(ata_taskfile_plan(&g,0xe0,ATA_TF_LBA48_COUNT-1,1,false,false,&cmd,&ext));
	CHECK(ext && cmd.cyl_hi_prev==255);
	CHECK(!ata_taskfile_plan(&g,0xe0,ATA_TF_LBA48_COUNT-1,2,false,false,&cmd,&ext));
	CHECK(!ata_taskfile_plan(&g,0xe0,0,0,false,false,&cmd,&ext));
	CHECK(!ata_taskfile_plan(&g,0xe0,0,257,false,false,&cmd,&ext));
	CHECK(!ata_taskfile_plan(&g,0xa0,0,1,false,false,&cmd,&ext));
	CHECK(cmd.cyl_hi_prev==255 && ext);
	CHECK(ata_taskfile_block(disk,UINT64_C(1)<<43,1024,512,&block));
	CHECK(block==(UINT64_C(1)<<34)+1);
	CHECK(!ata_taskfile_block(disk,disk-512,1024,0,&block));
	CHECK(!ata_taskfile_block(disk,0,1024,1024,&block));
	CHECK(!ata_taskfile_block(disk,0,1024,1,&block));
	CHECK(!ata_taskfile_partition(disk,UINT64_MAX-511,1024));
	CHECK(!ata_taskfile_partition(disk+512,0,512));
	CHECK(!ata_taskfile_partition(disk,1,512));
	CHECK(block==(UINT64_C(1)<<34)+1);
	return 0;
}
#ifdef ATA_TASKFILE_FREESTANDING
void _start(void);
void _start(void) {
	int result=checks();
	__asm__ volatile("int $0x80" : : "a"(1), "b"(result ? 1 : 0) : "memory");
	__builtin_unreachable();
}
#else
int main(void) { int r=checks(); puts("ATA taskfile: 1024 opcode/count/address combinations and boundary checks passed"); return r; }
#endif
