/* Native MINIX L1E control-plane qualification service (x86 only).
 * No netdriver registration, IRQ, bus mastering, or DMA in this first stage.
 */
#include <minix/drivers.h>
#include <machine/pci.h>
#include <sys/mman.h>
#include <stdint.h>
#include <signal.h>
#include "ale_probe.h"
#include "ale_queue.h"
#include "ale_tx_wire.h"

#define PCI_INTX_DISABLE 0x0400U
#define PCI_CAP_POWER 0x01U
#define PCI_CAP_VPD_ID 0x03U
#define PCI_CAP_MSI_ID 0x05U
#define PCI_CAP_MSIX_ID 0x11U

static int devind = -1;
static void *regs = MAP_FAILED;
static uint32_t regs_size;
static uint16_t original_command;
static int command_changed;

static uint32_t
reg_read(void *cookie, uint32_t off)
{
    volatile uint8_t *base = cookie;
    return *(volatile uint32_t *)(base + off);
}

static void
reg_write(void *cookie, uint32_t off, uint32_t value)
{
    volatile uint8_t *base = cookie;
    *(volatile uint32_t *)(base + off) = value;
}

static void
reg_write16(void *cookie, uint32_t off, uint16_t value)
{
    volatile uint8_t *base = cookie;
    *(volatile uint16_t *)(base + off) = value;
}

static void
reg_delay(void *UNUSED(cookie), unsigned int usecs)
{
    micro_delay(usecs);
}

static const struct ale_io io_template = {
    NULL, reg_read, reg_write, reg_write16, reg_delay
};

/* Check conventional capability list without trusting malformed links.
 * Refuse a non-D0 function or active MSI/MSI-X instead of changing its
 * power or interrupt configuration behind firmware's back.
 */
static int
read_capabilities(int index, int *has_vpd)
{
    unsigned int ptr, id, ctl;
    uint64_t visited = 0, bit;

    *has_vpd = 0;
    if (!(pci_attr_r16(index, PCI_SR) & PSR_CAPPTR))
        return OK;
    ptr = pci_attr_r8(index, PCI_CAPPTR);
    while (ptr) {
        if (ptr < 0x40 || ptr > 0xfc || (ptr & 3))
            return EINVAL;
        bit = UINT64_C(1) << (ptr / 4);
        if (visited & bit)
            return EINVAL;
        visited |= bit;
        id = pci_attr_r8(index, ptr);
        switch (id) {
        case PCI_CAP_POWER:
            if (ptr > 0xf8)
                return EINVAL;
            ctl = pci_attr_r16(index, ptr + 4);
            if ((ctl & 3) != 0)
                return EBUSY;
            break;
        case PCI_CAP_MSI_ID:
            if (pci_attr_r16(index, ptr + 2) & 1)
                return EBUSY;
            break;
        case PCI_CAP_MSIX_ID:
            if (pci_attr_r16(index, ptr + 2) & 0x8000)
                return EBUSY;
            break;
        case PCI_CAP_VPD_ID:
            *has_vpd = 1;
            break;
        case 0xff:
            return EIO;
        }
        ptr = pci_attr_r8(index, ptr + 1);
    }
    return OK;
}

static int
find_controller(void)
{
    int index, r, found = -1;
    u16_t vid, did;

    pci_init();
    for (r = pci_first_dev(&index, &vid, &did); r > 0;
         r = pci_next_dev(&index, &vid, &did)) {
        if (!ale_match(vid, did, pci_attr_r8(index, PCI_BCR),
            pci_attr_r8(index, PCI_SCR)))
            continue;
        /* Avoid silently selecting one of several physical NICs. */
        if (found != -1)
            return -1;
        found = index;
    }
    return r < 0 ? -1 : found;
}

/* Disable bus mastering and interrupts; never restore BME, even when the
 * firmware previously had it enabled. After unmapping, restore memory
 * decode only if it was initially enabled.
 */
static int
cleanup(void)
{
    struct ale_io io;
    int error = OK, r;
    uint16_t cmd;

    if (regs != MAP_FAILED) {
        io = io_template;
        io.cookie = regs;
        error = ale_quiesce(&io);
        r = vm_unmap_phys(SELF, regs, regs_size);
        if (r != OK)
            error = r;
        regs = MAP_FAILED;
    }

    if (command_changed) {
        cmd = pci_attr_r16(devind, PCI_CR);
        if (cmd == 0xffff)
            return EIO; /* retain pending cleanup for a possible retry */
        cmd &= ~(PCI_CR_MAST_EN | PCI_CR_MEM_EN);
        cmd |= PCI_INTX_DISABLE | (original_command & PCI_CR_MEM_EN);
        pci_attr_w16(devind, PCI_CR, cmd);
        cmd = pci_attr_r16(devind, PCI_CR);
        if (cmd == 0xffff ||
            (cmd & (PCI_CR_MAST_EN | PCI_CR_MEM_EN | PCI_INTX_DISABLE)) !=
            (PCI_INTX_DISABLE | (original_command & PCI_CR_MEM_EN)))
            error = EIO;
        else
            command_changed = 0;
    }
    return error;
}

static const char *
media_name(enum ale_media_state media)
{
    switch (media) {
    case ALE_MEDIA_DOWN: return "down";
    case ALE_MEDIA_INACTIVE: return "inactive";
    case ALE_MEDIA_UNRESOLVED: return "unresolved";
    case ALE_MEDIA_UNKNOWN_PHY: return "unknown PHY";
    case ALE_MEDIA_RESOLVED: return "resolved";
    case ALE_MEDIA_UNAVAILABLE: return "unavailable";
    }
    return "unknown";
}

static const char *
pause_name(enum ale_pause_state pause)
{
    switch (pause) {
    case ALE_PAUSE_UNKNOWN: return "unknown";
    case ALE_PAUSE_NOT_APPLICABLE: return "not applicable";
    case ALE_PAUSE_NONE: return "none";
    case ALE_PAUSE_RX: return "RX";
    case ALE_PAUSE_TX: return "TX";
    case ALE_PAUSE_BOTH: return "RX+TX";
    }
    return "unknown";
}

static const char *
role_1000t_name(enum ale_1000t_role role)
{
    switch (role) {
    case ALE_1000T_UNKNOWN: return "unknown";
    case ALE_1000T_NOT_APPLICABLE: return "not applicable";
    case ALE_1000T_MASTER: return "clock master";
    case ALE_1000T_SLAVE: return "clock slave";
    }
    return "unknown";
}

static const char *
capability_name(uint16_t capabilities, uint16_t mask)
{
    return capabilities & mask ? "yes" : "no";
}

static void
print_phy_caps(const struct ale_info *hw)
{
    uint16_t base = hw->phy_base_caps;

    if (!hw->phy_caps_valid) {
        printf("ale_probe: PHY capability snapshot unavailable\n");
        return;
    }
    printf("ale_probe: PHY capabilities: autoneg=%s "
        "10T/H=%s 10T/F=%s 100TX/H=%s 100TX/F=%s\n",
        capability_name(base, ALE_BMSR_ANEG),
        capability_name(base, ALE_BMSR_10THDX),
        capability_name(base, ALE_BMSR_10TFDX),
        capability_name(base, ALE_BMSR_100TXHDX),
        capability_name(base, ALE_BMSR_100TXFDX));
    printf("ale_probe: PHY capabilities: 100T4=%s 100T2/H=%s 100T2/F=%s\n",
        capability_name(base, ALE_BMSR_100T4),
        capability_name(base, ALE_BMSR_100T2HDX),
        capability_name(base, ALE_BMSR_100T2FDX));
    if (hw->phy_ext_sampled)
        printf("ale_probe: PHY capabilities: 1000T/H=%s 1000T/F=%s\n",
            capability_name(hw->phy_ext_caps, ALE_EXTSR_1000THDX),
            capability_name(hw->phy_ext_caps, ALE_EXTSR_1000TFDX));
    else
        printf("ale_probe: PHY extended copper capabilities not sampled\n");
}

static int
probe_init(int UNUSED(type), sef_init_info_t *UNUSED(info))
{
    struct ale_io io;
    struct ale_info hw;
    struct ale_queue_plan queue_plan;
    uint32_t base, raw_bar, bar_hi = 0;
    unsigned int revision;
    int flag, r, has_vpd, cleanup_r;
    uint16_t cmd;

    /* Sizing only, no DMA allocation or new hardware access. */
    if ((r = ale_queue_plan_make(ALE_PLAN_TX_DEFAULT, &queue_plan)) != OK)
        return r;
    devind = find_controller();
    if (devind < 0) {
        printf("ale_probe: exactly one matching PCI 1969:1026 controller required\n");
        return ENXIO;
    }
    if ((r = pci_reserve_ok(devind)) != OK)
        return r;
    if ((r = read_capabilities(devind, &has_vpd)) != OK) {
        printf("ale_probe: inaccessible or active PCI capability state: %d\n", r);
        return r;
    }

    raw_bar = pci_attr_r32(devind, PCI_BAR);
    if ((raw_bar & (PCI_BAR_IO | PCI_BAR_TYPE)) == PCI_TYPE_64)
        bar_hi = pci_attr_r32(devind, PCI_BAR_2);
    if ((r = pci_get_bar(devind, PCI_BAR, &base, &regs_size, &flag)) != OK)
        return r;
    if (!ale_bar_valid(raw_bar, bar_hi, base, regs_size, flag))
        return ENXIO;

    original_command = pci_attr_r16(devind, PCI_CR);
    if (original_command == 0xffff)
        return EIO;
    cmd = (original_command & ~PCI_CR_MAST_EN) |
        PCI_CR_MEM_EN | PCI_INTX_DISABLE;
    pci_attr_w16(devind, PCI_CR, cmd);
    command_changed = 1;
    cmd = pci_attr_r16(devind, PCI_CR);
    if ((cmd & (PCI_CR_MAST_EN | PCI_CR_MEM_EN | PCI_INTX_DISABLE)) !=
        (PCI_CR_MEM_EN | PCI_INTX_DISABLE)) {
        cleanup();
        return EIO;
    }

    regs = vm_map_phys(SELF, (void *)(uintptr_t)base, regs_size);
    if (regs == MAP_FAILED) {
        cleanup();
        return ENOMEM;
    }
    io = io_template;
    io.cookie = regs;
    revision = pci_attr_r8(devind, PCI_REV);
    r = ale_probe_hw(&io, revision, has_vpd, &hw);
    cleanup_r = cleanup();
    if (r || cleanup_r) {
        printf("ale_probe: controller probe failed (%d), cleanup (%d)\n",
            r, cleanup_r);
        return r ? r : cleanup_r;
    }

    printf("ale_probe: rev=%02x chip=%04x variant=%s RX/TX FIFO=%u/%u\n",
        revision, (unsigned int)hw.chip,
        hw.gigabit_variant ? "AR8121 L1E" : "AR8113/AR8114 fast Ethernet",
        hw.rx_fifo, hw.tx_fifo);
    printf("ale_probe: MAC=%02x:%02x:%02x:%02x:%02x:%02x PHY=%04x:%04x BMSR=%04x link=%s\n",
        (unsigned int)hw.mac[0], (unsigned int)hw.mac[1],
        (unsigned int)hw.mac[2], (unsigned int)hw.mac[3],
        (unsigned int)hw.mac[4], (unsigned int)hw.mac[5],
        (unsigned int)hw.phy_id1, (unsigned int)hw.phy_id2,
        (unsigned int)hw.phy_status,
        hw.phy_status & ALE_BMSR_LINK ? "up" : "down");
    print_phy_caps(&hw);
    printf("ale_probe: PHY media snapshot=%s BMCR=%04x\n",
        media_name(hw.media), (unsigned int)hw.phy_control);
    if (hw.media == ALE_MEDIA_RESOLVED)
        printf("ale_probe: PHY media=%u Mbps %s duplex; negotiated pause=%s\n",
            hw.speed_mbps, hw.full_duplex ? "full" : "half",
            pause_name(hw.pause));
    if (hw.media == ALE_MEDIA_RESOLVED && hw.speed_mbps == 1000)
        printf("ale_probe: 1000BASE-T timing role snapshot=%s\n",
            role_1000t_name(hw.role_1000t));
    printf("ale_probe: CPU-only queue plan: TX entries=%u (usable=%u) "
        "bytes=%u max segments=%u; RX pages=%u page bytes=%u backing bytes=%u "
        "max record bytes=%u\n",
        queue_plan.tx_entries, queue_plan.tx_usable_entries,
        queue_plan.tx_ring_bytes, queue_plan.tx_max_segments,
        queue_plan.rx_pages, queue_plan.rx_page_bytes,
        queue_plan.rx_backing_bytes, queue_plan.rx_max_record_bytes);
    printf("ale_probe: CPU TX wire admission cap=%u (hardware publication unavailable)\n",
        queue_plan.tx_entries - ALE_TX_WIRE_GUARD);
    printf("ale_probe: controller quiescent; DMA and Ethernet unavailable in this stage\n");
    return OK;
}

static void
probe_signal(int signo)
{
    if (signo == SIGTERM) {
        int error = cleanup();
        if (error != OK)
            printf("ale_probe: cleanup could not be verified (%d)\n", error);
        exit(error != OK);
    }
}

int
main(void)
{
    message m;

    sef_setcb_init_fresh(probe_init);
    sef_setcb_init_restart(probe_init);
    sef_setcb_signal_handler(probe_signal);
    sef_startup();
    /* Keep PCI reservation while the qualification service is active.
     * Accept no data-plane or filesystem messages.
     */
    for (;;) {
        if (sef_receive(ANY, &m) != OK)
            continue;
    }
}
