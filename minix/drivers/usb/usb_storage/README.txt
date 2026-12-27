-------------------------------------------------------------------------------
*                           INFORMATION:                                      *
-------------------------------------------------------------------------------
README file for "USB Mass Storage driver" that uses DDEkit and libblockdriver.

created march-april 2014, JPEmbedded (info@jpembedded.eu)

-------------------------------------------------------------------------------
*                           KNOWN LIMITATIONS:                                *
-------------------------------------------------------------------------------
-Hardcoded interface number for bulk-only reset.
-Hardcoded configuration number for simple enumeration.
-Call to ddekit_minix_create_msg_q in _ddekit_usb_thread uses base that
 overlaps that of blockdriver's (in mass_storage_task) so initialization
 must be done in fixed order.
-Some of DDEKit's functions are declared in source files as they are missing
 from headers.
-DDEKit has 'init' but no 'deinit' call, so memory is spilled.
-Hardcoded geometry.
-LUN always set to 0.
-SIGTERM handler uses exit instead of DDEkit semaphores.
-mass_storage.conf taken from dde-linux26-usb-drivers.
-Subpartitioning does not seem to work.
-Type ddekit_usb_dev is not defined in any header file but two variants of it
 should exist (client and server).
-Magic number in URB setup buffer assignment as there is no header for that
 (like usb_ch9.h for descriptors).
BOT/SCSI transfer correctness (local regression qualification):
- READ/WRITE(10) CDBs reject a transfer whose ending LBA exceeds 32 bits,
  independently of the blockdriver partition/window check.
- READ CAPACITY big-endian fields are decoded without signed-shift overflow.
- The service records the exact submitted command, direction and actual data
  URB length; failed or already consumed commands cannot accept a status.
  Fixed-size READ/WRITE/CAPACITY and TEST UNIT READY reject incomplete
  processing even if CSW reports GOOD. INQUIRY and REQUEST SENSE may report
  residue when their meaningful prefix covers all fields the parser uses.
  Short actual URBs are still rejected by the existing transport policy.
- `releasetools/test_usb_storage_limits.sh` exercises the actual CDB/CSW
  code and actual adapter bodies with mock URBs. USB_STORAGE_UBSAN=1 and
  USB_STORAGE_TARGET_COMPILE=1 add UBSan and strict i386 UP/SMP objects.
  No physical USB or driver activation qualification is implied.

Opravy BOT/SCSI: READ/WRITE(10) ověřují také poslední LBA, dekódování
READ CAPACITY nepoužívá přetékající znaménkový posun. Skutečný ovladač
kontroluje příkaz, směr, skutečnou délku URB a stav dokončení; neúplné
zpracování pevných přenosů není úspěch ani při CSW GOOD. INQUIRY a REQUEST
SENSE mohou označit nepoužitý konec odpovědi, jsou-li dostupná všechna
čtená pole. Kratší skutečné URB zůstávají odmítány. Zkoušky pracují s
napodobeným přenosem a skutečným zdrojovým kódem, nikoliv hardwarem.
