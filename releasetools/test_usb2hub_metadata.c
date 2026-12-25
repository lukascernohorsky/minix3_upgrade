/* Ordinary external USB 2.0 hub descriptor and port status fixtures. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	const uint8_t hub4[] = {
		9, 0x29, 4, 0x09, 0, 50, 100, 0x02, 0xff
	};
	/* Eight ports include port 8 in a second bitmap byte. */
	const uint8_t hub8[] = {
		11, 0x29, 8, 0x02, 0, 25, 50,
		0x00, 0x01, 0xff, 0xff
	};
	const uint8_t all_removable[] = { 9, 0x29, 4, 9, 0, 50, 100, 0, 0xff };
	const uint8_t all_permanent[] = { 9, 0x29, 4, 9, 0, 50, 100, 0x1e, 0xff };
	const uint8_t crossing[] = { 11, 0x29, 8, 2, 0, 25, 50,
		0x80, 0x01, 0xff, 0xff };
	const uint8_t high[] = { 0x03, 0x05, 0x01, 0 };
	const uint8_t full[] = { 0x03, 0x01, 0, 0 };
	const uint8_t low[] = { 0x03, 0x03, 0, 0 };
	const uint8_t reset[] = { 0x11, 0x01, 0, 0 };
	const uint8_t detached[] = { 0, 0x01, 0x01, 0 };
	const uint8_t suspended[] = { 0x07, 0x01, 0x04, 0 };
	const uint8_t hs_device[] = {
		18, 1, 0, 2, 9, 0, 1, 64, 0x34, 0x12, 0x78, 0x56,
		0, 1, 0, 0, 0, 1
	};
	const uint8_t hs_config[] = {
		9, 2, 25, 0, 1, 1, 0, 0x80, 25,
		9, 4, 0, 0, 1, 9, 0, 0, 0,
		7, 5, 0x81, 3, 2, 0, 12
	};
	const uint8_t changed4[] = { 0x15 };
	const uint8_t idle4[] = { 0 };
	const uint8_t changed8[] = { 0x80, 0x01 };
	struct usb2_device_descriptor device = { 0 };
	struct usb2_hub_candidate candidate = { 0 };
	struct usb2_hub_changes changes = { 0 };
	struct usb2_hub_descriptor hub = { 0 };
	struct usb2_hub_capabilities capabilities = { 0 };
	struct usb2_hub_port_inventory inventory = { 0 };
	struct usb2_hub_port_status port = { 0 };
	int removable = 0, pending = 0;

	assert(usb2_decode_hub_descriptor(hub4, sizeof(hub4), &hub) ==
	    USB2_OK);
	assert(hub.ports == 4 && hub.characteristics == 9 &&
	    hub.power_on_delay_ms == 100 && hub.controller_current_ma == 100);
	assert(hub.bitmap_bytes == 1 && hub.power_control_mask[0] == 0xff);
	assert(usb2_hub_capabilities(&hub, &capabilities) == USB2_OK);
	assert(capabilities.power_switching == USB2_HUB_POWER_INDIVIDUAL &&
	    capabilities.overcurrent_mode == USB2_HUB_OVERCURRENT_INDIVIDUAL &&
	    !capabilities.compound_device && !capabilities.port_indicators);
	{
		const uint8_t ganged[] = { 9, 0x29, 4, 0, 0, 50, 100, 0, 0xff };
		const uint8_t fixed[] = { 9, 0x29, 4, 0x96, 0, 50, 100, 2, 0xff };
		const uint8_t fixed_alt[] = { 9, 0x29, 4, 0x1b, 0, 50, 100, 0, 0xff };
		struct usb2_hub_descriptor other = { 0 };
		assert(usb2_decode_hub_descriptor(ganged, sizeof(ganged), &other) == USB2_OK);
		assert(usb2_hub_capabilities(&other, &capabilities) == USB2_OK);
		assert(capabilities.power_switching == USB2_HUB_POWER_GANGED &&
		    capabilities.overcurrent_mode == USB2_HUB_OVERCURRENT_GLOBAL &&
		    !capabilities.compound_device && !capabilities.port_indicators);
		assert(usb2_decode_hub_descriptor(fixed, sizeof(fixed), &other) == USB2_OK);
		assert(usb2_hub_capabilities(&other, &capabilities) == USB2_OK);
		assert(capabilities.power_switching == USB2_HUB_POWER_NONE &&
		    capabilities.overcurrent_mode == USB2_HUB_OVERCURRENT_NONE &&
		    capabilities.compound_device && capabilities.port_indicators);
		assert(usb2_decode_hub_descriptor(fixed_alt, sizeof(fixed_alt), &other) == USB2_OK);
		assert(usb2_hub_capabilities(&other, &capabilities) == USB2_OK);
		assert(capabilities.power_switching == USB2_HUB_POWER_NONE &&
		    capabilities.overcurrent_mode == USB2_HUB_OVERCURRENT_NONE &&
		    !capabilities.compound_device && !capabilities.port_indicators);
	}
	assert(usb2_hub_port_removable(&hub, 1, &removable) == USB2_OK &&
	    removable == 0);
	assert(usb2_hub_port_removable(&hub, 4, &removable) == USB2_OK &&
	    removable == 1);
	assert(usb2_hub_port_inventory(&hub, &inventory) == USB2_OK);
	assert(inventory.ports == 4 && inventory.removable_ports == 3 &&
	    inventory.nonremovable_ports == 1);

	assert(usb2_decode_hub_changes(&hub, changed4, sizeof(changed4),
	    &changes) == USB2_OK);
	assert(changes.hub_pending == 1 && changes.pending_ports == 2);
	assert(usb2_hub_port_pending(&changes, 2, &pending) == USB2_OK &&
	    pending == 1);
	assert(usb2_hub_port_pending(&changes, 4, &pending) == USB2_OK &&
	    pending == 1);
	assert(usb2_hub_port_pending(&changes, 3, &pending) == USB2_OK &&
	    pending == 0);
	assert(usb2_decode_hub_changes(&hub, idle4, sizeof(idle4),
	    &changes) == USB2_OK);
	assert(changes.hub_pending == 0 && changes.pending_ports == 0);

	assert(usb2_decode_hub_descriptor(hub8, sizeof(hub8), &hub) ==
	    USB2_OK);
	assert(hub.ports == 8 && hub.bitmap_bytes == 2 &&
	    hub.power_on_delay_ms == 50 && hub.controller_current_ma == 50);
	assert(usb2_hub_port_removable(&hub, 7, &removable) == USB2_OK &&
	    removable == 1);
	assert(usb2_hub_port_removable(&hub, 8, &removable) == USB2_OK &&
	    removable == 0);
	assert(usb2_hub_port_inventory(&hub, &inventory) == USB2_OK);
	assert(inventory.ports == 8 && inventory.removable_ports == 7 &&
	    inventory.nonremovable_ports == 1);
	{
		struct usb2_hub_descriptor other = { 0 };
		assert(usb2_decode_hub_descriptor(all_removable,
		    sizeof(all_removable), &other) == USB2_OK);
		assert(usb2_hub_port_inventory(&other, &inventory) == USB2_OK);
		assert(inventory.ports == 4 && inventory.removable_ports == 4 &&
		    inventory.nonremovable_ports == 0);
		assert(usb2_decode_hub_descriptor(all_permanent,
		    sizeof(all_permanent), &other) == USB2_OK);
		assert(usb2_hub_port_inventory(&other, &inventory) == USB2_OK);
		assert(inventory.ports == 4 && inventory.removable_ports == 0 &&
		    inventory.nonremovable_ports == 4);
		assert(usb2_decode_hub_descriptor(crossing,
		    sizeof(crossing), &other) == USB2_OK);
		assert(usb2_hub_port_inventory(&other, &inventory) == USB2_OK);
		assert(inventory.ports == 8 && inventory.removable_ports == 6 &&
		    inventory.nonremovable_ports == 2);
	}

	assert(usb2_decode_device(hs_device, sizeof(hs_device),
	    USB2_SPEED_HIGH, &device) == USB2_OK);
	assert(usb2_hub_candidate(&device, &hub, hs_config, sizeof(hs_config),
	    0, 0, &candidate) == USB2_OK);
	assert(candidate.device_protocol == 1 &&
	    candidate.notification_bytes == 2 &&
	    candidate.input.address == 0x81 &&
	    candidate.input.max_packet_size == 2);
	assert(usb2_decode_hub_changes(&hub, changed8, sizeof(changed8),
	    &changes) == USB2_OK);
	assert(changes.hub_pending == 0 && changes.pending_ports == 2);
	assert(usb2_hub_port_pending(&changes, 7, &pending) == USB2_OK &&
	    pending == 1);
	assert(usb2_hub_port_pending(&changes, 8, &pending) == USB2_OK &&
	    pending == 1);
	assert(usb2_hub_port_pending(&changes, 1, &pending) == USB2_OK &&
	    pending == 0);

	assert(usb2_decode_hub_port_status(high, sizeof(high), &port) ==
	    USB2_OK);
	assert(port.connected && port.enabled && port.powered &&
	    port.speed == USB2_SPEED_HIGH && port.change == 1);
	assert(usb2_decode_hub_port_status(full, sizeof(full), &port) ==
	    USB2_OK && port.speed == USB2_SPEED_FULL);
	assert(usb2_decode_hub_port_status(low, sizeof(low), &port) ==
	    USB2_OK && port.speed == USB2_SPEED_LOW);
	assert(usb2_decode_hub_port_status(reset, sizeof(reset), &port) ==
	    USB2_OK);
	assert(port.resetting && port.connected && !port.enabled &&
	    port.speed == USB2_SPEED_NONE);
	assert(usb2_decode_hub_port_status(suspended, sizeof(suspended),
	    &port) == USB2_OK);
	assert(port.suspended && port.speed == USB2_SPEED_FULL &&
	    port.change == 4);
	assert(usb2_decode_hub_port_status(detached, sizeof(detached),
	    &port) == USB2_OK);
	assert(!port.connected && !port.enabled && port.powered &&
	    port.speed == USB2_SPEED_NONE && port.change == 1);
	{
		struct usb2_hub_port_observation observations[8] = { { 0 } };
		struct usb2_hub_status_inventory counts = { 0 };
		const uint8_t *snapshots[] = { high, full, low, reset, detached, suspended };
		unsigned i;
		for (i = 0; i < 6; i++) {
			observations[i].available = 1;
			assert(usb2_decode_hub_port_status(snapshots[i], 4,
			    &observations[i].status) == USB2_OK);
		}
		assert(usb2_hub_status_inventory(&hub, observations, 8, &counts) == USB2_OK);
		assert(counts.ports == 8 && counts.observed == 6 &&
		    counts.unavailable == 2 && counts.connected == 5 &&
		    counts.enabled == 4 && counts.powered == 6 &&
		    counts.suspended == 1 && counts.resetting == 1 &&
		    counts.overcurrent == 0 && counts.low_speed == 1 &&
		    counts.full_speed == 2 && counts.high_speed == 1);
		assert(usb2_hub_status_inventory(&hub, observations, 7, &counts) == USB2_INVALID);
		assert(counts.observed == 6 && counts.unavailable == 2);
		for (i = 0; i < 8; i++) observations[i].available = 0;
		assert(usb2_hub_status_inventory(&hub, observations, 8, &counts) == USB2_OK);
		assert(counts.observed == 0 && counts.unavailable == 8 &&
		    counts.connected == 0 && counts.powered == 0 && counts.high_speed == 0);
	}
	puts("USB2 external hub candidate, descriptor and notification metadata passed");
	return 0;
}
