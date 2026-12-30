.include <bsd.own.mk>

INCSDIR= /usr/include/minix

# Each SDK installs exactly one immutable IPC ABI identity.
MINIX_IPC_PAYLOAD?=56
.if ${MACHINE_ARCH} == "x86_64"
.if ${MINIX_IPC_PAYLOAD} != "56" && ${MINIX_IPC_PAYLOAD} != "120"
.error AMD64 MINIX_IPC_PAYLOAD must be 56 or 120
.endif
IPC_ABI_PROFILE=amd64-${MINIX_IPC_PAYLOAD}
.else
.if ${MINIX_IPC_PAYLOAD} != "56"
.error Legacy MINIX_IPC_PAYLOAD must be 56
.endif
IPC_ABI_PROFILE=legacy
.endif
IPC_ABI_CONFIG=${.CURDIR}/ipc_abi/${IPC_ABI_PROFILE}/minix/ipc_abi_config.h
.if exists(${DESTDIR}${INCSDIR}/ipc_abi_config.h)
IPC_ABI_MATCH!= cmp -s "${IPC_ABI_CONFIG}" "${DESTDIR}${INCSDIR}/ipc_abi_config.h" && echo yes || echo no
.if ${IPC_ABI_MATCH} != "yes"
.error Existing installed IPC ABI differs; use a separate DESTDIR
.endif
.elif ${MACHINE_ARCH} == "x86_64" && exists(${DESTDIR}${INCSDIR}/ipc_wire.h)
.error Existing unmarked AMD64 IPC SDK; use a separate DESTDIR
.endif
.PATH: ${.CURDIR}/ipc_abi/${IPC_ABI_PROFILE}/minix
INCS+= ipc_abi_config.h

INCS+=	paths.h param.h
INCS+=	acpi.h addr_types.h audio_fw.h bitmap.h \
	bdev.h blockdriver.h blockdriver_mt.h \
	board.h boot_params.h boot_proc_count.h bpf.h btrace.h \
	callnr.h chardriver.h clkconf.h clock_helpers.h com.h \
	config.h const.h cpu_helpers.h cpuavg_helpers.h cpufeature.h \
	debug.h devio.h devman.h diagnostic_helpers.h dmap.h \
	driver.h drivers.h drvlib.h ds.h \
	endpoint.h fb.h fsdriver.h fslib.h gpio.h gcov.h gpt_layout.h hash.h \
	hgfs.h i2c.h i2cdriver.h if.h input.h inputdriver.h \
	ioctl.h ipc.h ipc_filter.h ipc_mount.h ipc_path.h ipc_payload.h ipc_wire.h ipcconst.h \
	keymap.h log.h mbr_partition.h mmio.h mthread.h minlib.h \
	native_vm_rs_priv.h netdriver.h optset.h padconf.h partition.h pci_amd.h pci_intel.h pci_regs.h pci_sis.h pci_via.h portio.h \
	priv.h proc_snapshot.h proc_status.h procfs.h profile.h \
	rmib.h rs.h safecopies.h sched.h sef.h service.h service_timer_helpers.h sffs.h \
	sockdriver.h sockevent.h sound.h spin.h \
	sys_config.h sysctl.h sysinfo.h \
	syslib.h sysutil.h timers.h type.h \
	u64.h usb.h usb_ch9.h utility_helpers.h vbox.h \
	vboxfs.h vboxif.h vboxtype.h vm.h \
	vfsif.h vtreefs.h libminixfs.h \
	virtio.h

.include <bsd.kinc.mk>

