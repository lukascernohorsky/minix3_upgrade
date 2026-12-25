/* Standard configuration metadata with ordinary USB device profiles. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	/* A self-powered composite HID + USB mass-storage configuration.
	 * The HID class descriptor is opaque to this standard parser.
	 */
	const uint8_t composite[] = {
		9, 2, 57, 0, 2, 1, 4, 0xc0, 25,
		9, 4, 0, 0, 1, 3, 0, 0, 0,
		9, 0x21, 0x11, 0x01, 0, 1, 0x22, 32, 0,
		7, 5, 0x81, 3, 8, 0, 10,
		9, 4, 1, 0, 2, 8, 6, 0x50, 0,
		7, 5, 0x82, 2, 0, 2, 0,
		7, 5, 0x03, 2, 0, 2, 0
	};
	/* Streaming-style alternate setting: default idle, alt 1 active. */
	const uint8_t alternate[] = {
		9, 2, 36, 0, 1, 2, 0, 0x80, 50,
		9, 4, 0, 0, 0, 1, 2, 0, 0,
		9, 4, 0, 1, 1, 1, 2, 0, 0,
		9, 5, 0x81, 1, 64, 0, 1, 0, 0
	};
	/* Standard HID class descriptor with a 320-byte report
	 * descriptor and one optional physical descriptor.
	 */
	const uint8_t hid_class[] = {
		12, 0x21, 0x11, 0x01, 33, 2,
		0x22, 0x40, 0x01, 0x23, 8, 0
	};
	struct usb2_hid_class_descriptor hid = { 0 };
	/* Opposite-speed view of a bulk storage interface. */
	const uint8_t other_speed[] = {
		9, 7, 32, 0, 1, 3, 0, 0x80, 50,
		9, 4, 0, 0, 2, 8, 6, 0x50, 0,
		7, 5, 0x81, 2, 64, 0, 0,
		7, 5, 0x02, 2, 64, 0, 0
	};
	/* Composite CDC communication/data function and independent HID. */
	const uint8_t groups[] = {
		9, 2, 72, 0, 3, 1, 0, 0x80, 50,
		8, 11, 0, 2, 2, 2, 1, 4,
		9, 4, 0, 0, 1, 2, 2, 1, 0,
		7, 5, 0x81, 3, 16, 0, 16,
		9, 4, 1, 0, 2, 10, 0, 0, 0,
		7, 5, 0x82, 2, 64, 0, 0,
		7, 5, 0x02, 2, 64, 0, 0,
		9, 4, 2, 0, 1, 3, 0, 0, 0,
		7, 5, 0x83, 3, 8, 0, 10
	};
	struct usb2_interface_association association = { 0 };
	/* CDC ACM control and data interfaces with standard functional
	 * descriptors. Packet values are not scheduling information.
	 */
	const uint8_t cdc_acm[] = {
		9, 2, 75, 0, 2, 1, 0, 0x80, 50,
		8, 11, 0, 2, 2, 2, 1, 4,
		9, 4, 0, 0, 1, 2, 2, 1, 0,
		5, 0x24, 0, 0x10, 0x01,
		5, 0x24, 1, 3, 1,
		4, 0x24, 2, 6,
		5, 0x24, 6, 0, 1,
		7, 5, 0x81, 3, 16, 0, 16,
		9, 4, 1, 0, 2, 10, 0, 0, 0,
		7, 5, 0x82, 2, 64, 0, 0,
		7, 5, 0x02, 2, 64, 0, 0
	};
	struct usb2_cdc_acm_metadata cdc = { 0 };
	/* Ethernet Control Model: control interface and data alternate pair.
	 * The functional descriptor advertises ordinary link metadata only.
	 */
	const uint8_t cdc_ethernet[] = {
		9, 2, 88, 0, 2, 1, 0, 0x80, 50,
		8, 11, 0, 2, 2, 6, 0, 4,
		9, 4, 0, 0, 1, 2, 6, 0, 0,
		5, 0x24, 0, 0x10, 0x01,
		5, 0x24, 6, 0, 1,
		13, 0x24, 0x0f, 5, 1, 0, 0, 1,
		0xea, 0x05, 0x08, 0x80, 2,
		7, 5, 0x81, 3, 16, 0, 16,
		9, 4, 1, 0, 0, 10, 0, 0, 0,
		9, 4, 1, 1, 2, 10, 0, 0, 0,
		7, 5, 0x82, 2, 64, 0, 0,
		7, 5, 0x02, 2, 64, 0, 0
	};
	struct usb2_cdc_ethernet_descriptor ethernet = { 0 };
	struct usb2_cdc_ecm_group ecm = { 0 };
	/* Ordinary UVC 1.1 48 MHz, and UVC 1.0 27 MHz control headers. */
	const uint8_t uvc11[] = {13, 0x24, 1, 0x10, 1, 64, 0,
	    0, 0x6c, 0xdc, 2, 1, 1};
	const uint8_t uvc10[] = {13, 0x24, 1, 0, 1, 48, 0,
	    0xc0, 0xfc, 0x9b, 1, 1, 2};
	struct usb2_uvc_vc_header video = { 0 };
	const uint8_t yuy2[] = {27, 0x24, 4, 1, 1, 'Y','U','Y','2',
	    0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71,
	    16,1,0,0,0,0};
	const uint8_t nv12[] = {27, 0x24, 4, 2, 1, 'N','V','1','2',
	    0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71,
	    12,1,0,0,0,0};
	const uint8_t mjpeg[] = {11, 0x24, 6, 3, 1, 0, 1, 0, 0, 0, 0};
	/* Standard 640x480 uncompressed and 320x240 MJPEG frame entries. */
	const uint8_t vga_frame[] = {30,0x24,5,1,0,0x80,2,0xe0,1,
	    0,0,0xca,8,0,0,0xca,8,0,0x60,9,0,0x15,0x16,5,0,1,
	    0x15,0x16,5,0};
	const uint8_t nv12_frame[] = {30,0x24,5,1,0,0x80,2,0xe0,1,
	    0,0x80,0x97,6,0,0x80,0x97,6,0,8,7,0,0x15,0x16,5,0,1,
	    0x15,0x16,5,0};
	const uint8_t qvga_frame[] = {30,0x24,7,1,0,0x40,1,0xf0,0,
	    0x40,0x42,0x0f,0,0x80,0x96,0x98,0,0,0x58,2,0,0x15,0x16,5,0,1,
	    0x15,0x16,5,0};
	const uint8_t two_intervals[] = {34,0x24,5,1,0,0x80,2,0xe0,1,
	    0,0,0xca,8,0,0,0xca,8,0,0x60,9,0,0x15,0x16,5,0,2,
	    0x15,0x16,5,0,0x2a,0x2c,0x0a,0};
	const uint8_t continuous[] = {38,0x24,7,1,0,0x40,1,0xf0,0,
	    0x40,0x42,0x0f,0,0x80,0x96,0x98,0,0,0x58,2,0,0x2a,0x2c,0x0a,0,0,
	    0x15,0x16,5,0,0x2a,0x2c,0x0a,0,0x15,0x16,5,0};
	struct usb2_uvc_format_metadata format = { 0 };
	struct usb2_uvc_frame_metadata frame = { 0 };
	struct usb2_uvc_frame_timing timing = { 0 };
	/* UAC 1.0 conventional mono/stereo formats: discrete and range. */
	const uint8_t audio_rates[] = {14,0x24,2,1,2,2,16,2,
	    0x44,0xac,0,0x80,0xbb,0};
	const uint8_t audio_range[] = {14,0x24,2,1,1,3,24,0,
	    0x40,0x1f,0,0x80,0xbb,0};
	const uint8_t audio_fixed[] = {11,0x24,2,1,1,2,16,1,
	    0x80,0xbb,0};
	const uint8_t audio_multichannel[] = {17,0x24,2,1,6,4,24,3,
	    0x00,0x77,0x01,0x44,0xac,0,0x80,0xbb,0};
	struct usb2_uac_type1_metadata audio = { 0 };
	int advertised = 0;
	struct usb2_uac_nominal_geometry geometry = { 0 };
	struct usb2_uac_payload_bounds bounds = { 0 };
	/* Standard AS General header with explicit ordinary encoding tags. */
	const uint8_t pcm_general[] = {7,0x24,1,2,1,1,0};
	const uint8_t pcm8_general[] = {7,0x24,1,3,2,2,0};
	const uint8_t float_general[] = {7,0x24,1,4,0,3,0};
	struct usb2_uac_as_general general = { 0 };
	const uint8_t stereo_feature[] = {10,0x24,6,2,1,1,3,2,2,4};
	const uint8_t master_feature[] = {8,0x24,6,3,2,1,1,0};
	const uint8_t wide_feature[] = {9,0x24,6,3,2,2,1,0,0};
	struct usb2_uac_feature_metadata feature = { 0 };
	struct usb2_configuration_descriptor header = { 0 };
	struct usb2_configuration_summary summary = { { 0 }, 0, 0 };
	struct usb2_configuration_power power = { 0 };
	struct usb2_interface_descriptor iface = { 0 };
	struct usb2_endpoint_descriptor ep = { 0 };

	assert(sizeof(composite) == 57 && sizeof(alternate) == 36);
	assert(usb2_decode_configuration_header(composite, 9, &header) ==
	    USB2_OK);
	assert(header.total_length == sizeof(composite));
	assert(header.interfaces == 2 && header.configuration_value == 1);
	assert(header.configuration_string == 4 && header.attributes == 0xc0);
	assert(header.max_power_ma == 50);
	assert(usb2_configuration_power(composite, sizeof(composite),
	    &power) == USB2_OK);
	assert(power.self_powered && !power.remote_wakeup &&
	    power.max_bus_current_ma == 50);
	assert(usb2_configuration_power(alternate, sizeof(alternate),
	    &power) == USB2_OK);
	assert(!power.self_powered && !power.remote_wakeup &&
	    power.max_bus_current_ma == 100);
	{
		const uint8_t keyboard[] = {
			9, 2, 34, 0, 1, 1, 0, 0xa0, 25,
			9, 4, 0, 0, 1, 3, 1, 1, 0,
			9, 0x21, 0x11, 0x01, 0, 1, 0x22, 63, 0,
			7, 5, 0x81, 3, 8, 0, 10
		};
		const uint8_t hub[] = {
			9, 2, 25, 0, 1, 1, 0, 0xe0, 0,
			9, 4, 0, 0, 1, 9, 0, 0, 0,
			7, 5, 0x81, 3, 1, 0, 12
		};
		const uint8_t storage[] = {
			9, 2, 32, 0, 1, 1, 0, 0x80, 250,
			9, 4, 0, 0, 2, 8, 6, 0x50, 0,
			7, 5, 0x81, 2, 64, 0, 0,
			7, 5, 0x02, 2, 64, 0, 0
		};
		assert(usb2_configuration_power(keyboard, sizeof(keyboard),
		    &power) == USB2_OK);
		assert(!power.self_powered && power.remote_wakeup &&
		    power.max_bus_current_ma == 50);
		assert(usb2_configuration_power(hub, sizeof(hub), &power) ==
		    USB2_OK);
		assert(power.self_powered && power.remote_wakeup &&
		    power.max_bus_current_ma == 0);
		assert(usb2_configuration_power(storage, sizeof(storage),
		    &power) == USB2_OK);
		assert(!power.self_powered && !power.remote_wakeup &&
		    power.max_bus_current_ma == 500);
		/* A header alone cannot establish complete metadata and must
		 * leave the previous observation unchanged.
		 */
		assert(usb2_configuration_power(hub, 9, &power) ==
		    USB2_TRANSFER);
		assert(!power.self_powered && !power.remote_wakeup &&
		    power.max_bus_current_ma == 500);
	}

	assert(usb2_decode_configuration(composite, sizeof(composite),
	    &summary) == USB2_OK);
	assert(summary.header.total_length == header.total_length);
	assert(summary.header.interfaces == 2 &&
	    summary.interface_descriptors == 2 &&
	    summary.endpoint_descriptors == 3);

	assert(usb2_decode_configuration(alternate, sizeof(alternate),
	    &summary) == USB2_OK);
	assert(summary.header.interfaces == 1 &&
	    summary.header.configuration_value == 2 &&
	    summary.header.max_power_ma == 100);
	assert(summary.interface_descriptors == 2 &&
	    summary.endpoint_descriptors == 1);

	/* Initial header read alone is valid for planning a second read,
	 * not for publishing a complete configuration summary. */
	assert(usb2_decode_configuration(composite, 9, &summary) ==
	    USB2_TRANSFER);
	assert(summary.header.configuration_value == 2 &&
	    summary.endpoint_descriptors == 1);
	/* Discover class information and its endpoints without interpreting
	 * the intervening HID class descriptor.
	 */
	assert(usb2_find_interface(composite, sizeof(composite), 0, 0,
	    &iface) == USB2_OK);
	assert(iface.number == 0 && iface.alternate == 0 &&
	    iface.interface_class == 3 && iface.endpoints == 1);
	assert(usb2_find_endpoint(composite, sizeof(composite), 0, 0, 0,
	    &ep) == USB2_OK);
	assert(ep.address == 0x81 && ep.attributes == 3 &&
	    ep.max_packet_size == 8 && ep.interval == 10);

	assert(usb2_find_interface(composite, sizeof(composite), 1, 0,
	    &iface) == USB2_OK);
	assert(iface.number == 1 && iface.endpoints == 2 &&
	    iface.interface_class == 8 && iface.interface_subclass == 6 &&
	    iface.interface_protocol == 0x50);
	assert(usb2_find_endpoint(composite, sizeof(composite), 1, 0, 0,
	    &ep) == USB2_OK);
	assert(ep.address == 0x82 && ep.attributes == 2 &&
	    ep.max_packet_size == 512 && ep.interval == 0);
	assert(usb2_find_endpoint(composite, sizeof(composite), 1, 0, 1,
	    &ep) == USB2_OK);
	assert(ep.address == 0x03 && ep.max_packet_size == 512);

	assert(usb2_find_interface(alternate, sizeof(alternate), 0, 1,
	    &iface) == USB2_OK);
	assert(iface.number == 0 && iface.alternate == 1 &&
	    iface.endpoints == 1);
	assert(usb2_find_endpoint(alternate, sizeof(alternate), 0, 1, 0,
	    &ep) == USB2_OK);
	assert(ep.address == 0x81 && ep.attributes == 1 &&
	    ep.max_packet_size == 64 && ep.interval == 1);
	assert(usb2_find_interface(alternate, sizeof(alternate), 0, 0,
	    &iface) == USB2_OK);
	assert(iface.alternate == 0 && iface.endpoints == 0);
	assert(usb2_find_endpoint(alternate, sizeof(alternate), 0, 0, 0,
	    &ep) == USB2_NOT_FOUND);
	assert(ep.address == 0x81 && ep.max_packet_size == 64);
	assert(usb2_find_interface(alternate, sizeof(alternate), 0, 2,
	    &iface) == USB2_NOT_FOUND);
	assert(iface.alternate == 0 && iface.endpoints == 0);
	assert(usb2_decode_hid_class_descriptor(hid_class,
	    sizeof(hid_class), &hid) == USB2_OK);
	assert(hid.hid_version == 0x0111 && hid.country_code == 33 &&
	    hid.report_length == 320 && hid.subordinate_count == 2 &&
	    hid.physical_count == 1);

	assert(usb2_find_hid_class_descriptor(composite, sizeof(composite),
	    0, 0, &hid) == USB2_OK);
	assert(hid.hid_version == 0x0111 && hid.country_code == 0 &&
	    hid.report_length == 32 && hid.subordinate_count == 1 &&
	    hid.physical_count == 0);
	assert(usb2_find_hid_class_descriptor(composite, sizeof(composite),
	    1, 0, &hid) == USB2_UNSUPPORTED);
	assert(hid.report_length == 32);
	assert(usb2_decode_other_speed_configuration(other_speed,
	    sizeof(other_speed), &summary) == USB2_OK);
	assert(summary.header.configuration_value == 3 &&
	    summary.interface_descriptors == 1 &&
	    summary.endpoint_descriptors == 2);
	/* No other-speed descriptor is a current-speed candidate. */
	assert(usb2_decode_configuration(other_speed, sizeof(other_speed),
	    &summary) == USB2_TRANSFER);
	assert(usb2_find_interface(other_speed, sizeof(other_speed),
	    0, 0, &iface) == USB2_TRANSFER);
	assert(usb2_decode_other_speed_configuration(composite,
	    sizeof(composite), &summary) == USB2_TRANSFER);
	assert(summary.header.configuration_value == 3);
	assert(sizeof(groups) == 72);
	assert(usb2_find_interface_association(groups, sizeof(groups),
	    0, &association) == USB2_OK);
	assert(association.first_interface == 0 &&
	    association.interfaces == 2 && association.function_class == 2 &&
	    association.function_subclass == 2 &&
	    association.function_protocol == 1 &&
	    association.function_string == 4);
	assert(usb2_find_interface_association(groups, sizeof(groups),
	    1, &association) == USB2_OK && association.interfaces == 2);
	assert(usb2_find_interface_association(groups, sizeof(groups),
	    2, &association) == USB2_NOT_FOUND);
	assert(association.first_interface == 0 && association.interfaces == 2);
	assert(usb2_find_interface_association(alternate, sizeof(alternate),
	    0, &association) == USB2_NOT_FOUND);
	assert(usb2_find_interface(groups, sizeof(groups), 2, 0, &iface) ==
	    USB2_OK && iface.interface_class == 3);
	assert(sizeof(cdc_acm) == 75);
	assert(usb2_find_cdc_acm(cdc_acm, sizeof(cdc_acm), 0, 0, &cdc)
	    == USB2_OK);
	assert(cdc.cdc_version == 0x0110 && cdc.control_interface == 0 &&
	    cdc.data_interface == 1 && cdc.acm_capabilities == 6 &&
	    cdc.call_management_present && cdc.call_capabilities == 3 &&
	    cdc.call_data_interface == 1);
	/* A standalone control-like interface without CDC function
	 * descriptors is not classified as a complete ACM candidate.
	 */
	assert(usb2_find_cdc_acm(groups, sizeof(groups), 0, 0, &cdc) ==
	    USB2_NOT_FOUND);
	assert(usb2_find_cdc_acm(cdc_acm, sizeof(cdc_acm), 1, 0, &cdc) ==
	    USB2_UNSUPPORTED);
	assert(cdc.data_interface == 1 && cdc.cdc_version == 0x0110);
	assert(sizeof(cdc_ethernet) == 88);
	assert(usb2_decode_cdc_ethernet_descriptor(cdc_ethernet + 36,
	    USB2_CDC_ETHERNET_DESCRIPTOR_SIZE, &ethernet) == USB2_OK);
	assert(ethernet.mac_string == 5 && ethernet.max_segment_size == 1514 &&
	    ethernet.statistics == 0x01000001 &&
	    ethernet.multicast_filters == 0x8008 && ethernet.power_filters == 2);
	assert(usb2_find_cdc_ethernet_descriptor(cdc_ethernet,
	    sizeof(cdc_ethernet), 0, 0, &ethernet) == USB2_OK);
	assert(ethernet.mac_string == 5 && ethernet.max_segment_size == 1514 &&
	    ethernet.statistics == 0x01000001 &&
	    ethernet.multicast_filters == 0x8008 && ethernet.power_filters == 2);
	assert(usb2_find_cdc_ethernet_descriptor(cdc_ethernet,
	    sizeof(cdc_ethernet), 1, 1, &ethernet) == USB2_UNSUPPORTED);
	assert(usb2_find_cdc_ethernet_descriptor(cdc_acm,
	    sizeof(cdc_acm), 0, 0, &ethernet) == USB2_UNSUPPORTED);
	assert(ethernet.mac_string == 5 && ethernet.max_segment_size == 1514);
	assert(usb2_find_cdc_ecm_group(cdc_ethernet, sizeof(cdc_ethernet),
	    0, 0, 1, &ecm) == USB2_OK);
	assert(ecm.control.number == 0 && ecm.data.number == 1 &&
	    ecm.data.alternate == 1 && ecm.ethernet.max_segment_size == 1514);
	assert(ecm.notification.address == 0x81 &&
	    ecm.bulk_input.address == 0x82 && ecm.bulk_output.address == 0x02);
	assert((ecm.notification.attributes & 3U) == 3 &&
	    (ecm.bulk_input.attributes & 3U) == 2 &&
	    ecm.bulk_input.max_packet_size == 64 &&
	    ecm.bulk_output.max_packet_size == 64);
	/* Idle alternate zero is not a classified active data group. */
	assert(usb2_find_cdc_ecm_group(cdc_ethernet, sizeof(cdc_ethernet),
	    0, 0, 0, &ecm) == USB2_UNSUPPORTED);
	assert(usb2_find_cdc_ecm_group(cdc_acm, sizeof(cdc_acm),
	    0, 0, 1, &ecm) == USB2_UNSUPPORTED);
	assert(ecm.data.alternate == 1 && ecm.bulk_input.address == 0x82);
	assert(usb2_decode_uvc_vc_header(uvc11, sizeof(uvc11), &video) == USB2_OK);
	assert(video.version_bcd == 0x0110 && video.class_total_length == 64 &&
	    video.clock_hz == 48000000 && video.streaming_interface == 1);
	assert(usb2_decode_uvc_vc_header(uvc10, sizeof(uvc10), &video) == USB2_OK);
	assert(video.version_bcd == 0x0100 && video.class_total_length == 48 &&
	    video.clock_hz == 27000000 && video.streaming_interface == 2);
	assert(usb2_decode_uvc_format_metadata(yuy2, sizeof(yuy2), &format) == USB2_OK);
	assert(format.kind == USB2_UVC_FORMAT_YUY2 && format.format_index == 1 &&
	    format.bits_per_pixel == 16 && format.default_frame == 1 && format.frame_count == 1);
	assert(usb2_decode_uvc_frame_metadata(vga_frame, sizeof(vga_frame),
	    format.kind, &frame) == USB2_OK && frame.width == 640 && frame.height == 480);
	assert(usb2_decode_uvc_format_metadata(nv12, sizeof(nv12), &format) == USB2_OK);
	assert(format.kind == USB2_UVC_FORMAT_NV12 && format.format_index == 2 &&
	    format.bits_per_pixel == 12);
	assert(usb2_decode_uvc_frame_metadata(nv12_frame, sizeof(nv12_frame),
	    format.kind, &frame) == USB2_OK && frame.frame_index == 1);
	assert(usb2_decode_uvc_format_metadata(mjpeg, sizeof(mjpeg), &format) == USB2_OK);
	assert(format.kind == USB2_UVC_FORMAT_MJPEG && format.format_index == 3 &&
	    !format.bits_per_pixel);
	assert(usb2_decode_uvc_frame_metadata(qvga_frame, sizeof(qvga_frame),
	    format.kind, &frame) == USB2_OK && frame.width == 320 && frame.height == 240);
	assert(usb2_decode_uvc_frame_timing(vga_frame, sizeof(vga_frame),
	    USB2_UVC_FORMAT_YUY2, &timing) == USB2_OK);
	assert(timing.discrete_count == 1 && timing.default_interval == 333333U &&
	    timing.min_interval == 333333U && timing.max_interval == 333333U && !timing.step_interval);
	assert(usb2_decode_uvc_frame_timing(nv12_frame, sizeof(nv12_frame),
	    USB2_UVC_FORMAT_NV12, &timing) == USB2_OK && timing.default_interval == 333333U);
	assert(usb2_decode_uvc_frame_timing(qvga_frame, sizeof(qvga_frame),
	    USB2_UVC_FORMAT_MJPEG, &timing) == USB2_OK && timing.default_interval == 333333U);
	assert(usb2_decode_uvc_frame_timing(two_intervals, sizeof(two_intervals),
	    USB2_UVC_FORMAT_YUY2, &timing) == USB2_OK && timing.discrete_count == 2 &&
	    timing.min_interval == 333333U && timing.max_interval == 666666U && !timing.step_interval);
	assert(usb2_decode_uvc_frame_timing(continuous, sizeof(continuous),
	    USB2_UVC_FORMAT_MJPEG, &timing) == USB2_OK && !timing.discrete_count &&
	    timing.default_interval == 666666U && timing.min_interval == 333333U &&
	    timing.max_interval == 666666U && timing.step_interval == 333333U);
    /* Exact advertised intervals; no inference from the discrete bounds. */
    assert(usb2_uvc_interval_advertised(two_intervals, sizeof(two_intervals),
        USB2_UVC_FORMAT_YUY2, 333333, &advertised) == USB2_OK && advertised);
    assert(usb2_uvc_interval_advertised(two_intervals, sizeof(two_intervals),
        USB2_UVC_FORMAT_YUY2, 666666, &advertised) == USB2_OK && advertised);
    assert(usb2_uvc_interval_advertised(two_intervals, sizeof(two_intervals),
        USB2_UVC_FORMAT_YUY2, 500000, &advertised) == USB2_OK && !advertised);
    assert(usb2_uvc_interval_advertised(continuous, sizeof(continuous),
        USB2_UVC_FORMAT_MJPEG, 333333, &advertised) == USB2_OK && advertised);
    assert(usb2_uvc_interval_advertised(continuous, sizeof(continuous),
        USB2_UVC_FORMAT_MJPEG, 666666, &advertised) == USB2_OK && advertised);
    assert(usb2_uvc_interval_advertised(continuous, sizeof(continuous),
        USB2_UVC_FORMAT_MJPEG, 500000, &advertised) == USB2_OK && !advertised);
    assert(usb2_uvc_interval_advertised(continuous, sizeof(continuous),
        USB2_UVC_FORMAT_MJPEG, 1000000, &advertised) == USB2_OK && !advertised);
    assert(usb2_uvc_interval_advertised(vga_frame, sizeof(vga_frame),
        USB2_UVC_FORMAT_YUY2, 333333, &advertised) == USB2_OK && advertised);
    assert(usb2_uvc_interval_advertised(vga_frame, sizeof(vga_frame),
        USB2_UVC_FORMAT_YUY2, 0, &advertised) == USB2_INVALID && advertised);
	assert(usb2_decode_uac_type1_metadata(audio_rates,
	    sizeof(audio_rates), &audio) == USB2_OK);
	assert(audio.channels == 2 && audio.subframe_bytes == 2 &&
	    audio.resolution_bits == 16 && audio.discrete_count == 2 &&
	    audio.min_hz == 44100 && audio.max_hz == 48000 &&
	    audio.discrete_hz[0] == 44100 && audio.discrete_hz[1] == 48000);
	assert(usb2_uac_rate_advertised(&audio, 44100, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 48000, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 46000, &advertised) == USB2_OK && !advertised);
	assert(usb2_uac_nominal_geometry(&audio, 44100, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 4 && geometry.bytes_per_second == 176400);
	assert(usb2_uac_nominal_geometry(&audio, 48000, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 4 && geometry.bytes_per_second == 192000);
	assert(usb2_uac_nominal_geometry(&audio, 46000, &geometry) == USB2_UNSUPPORTED &&
	    geometry.frame_bytes == 4 && geometry.bytes_per_second == 192000);
	assert(usb2_uac_nominal_bounds(&audio, &bounds) == USB2_OK &&
	    bounds.frame_bytes == 4 && bounds.min_bytes_per_second == 176400 &&
	    bounds.max_bytes_per_second == 192000);
	assert(usb2_decode_uac_type1_metadata(audio_range,
	    sizeof(audio_range), &audio) == USB2_OK);
	assert(audio.channels == 1 && audio.subframe_bytes == 3 &&
	    audio.resolution_bits == 24 && !audio.discrete_count &&
	    audio.min_hz == 8000 && audio.max_hz == 48000 &&
	    !audio.discrete_hz[0]);
	assert(usb2_uac_rate_advertised(&audio, 8000, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 44100, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 48000, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 96000, &advertised) == USB2_OK && !advertised);
	assert(usb2_uac_nominal_geometry(&audio, 8000, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 3 && geometry.bytes_per_second == 24000);
	assert(usb2_uac_nominal_geometry(&audio, 44100, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 3 && geometry.bytes_per_second == 132300);
	assert(usb2_uac_nominal_geometry(&audio, 48000, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 3 && geometry.bytes_per_second == 144000);
	assert(usb2_uac_nominal_geometry(&audio, 96000, &geometry) == USB2_UNSUPPORTED &&
	    geometry.frame_bytes == 3 && geometry.bytes_per_second == 144000);
	assert(usb2_uac_nominal_bounds(&audio, &bounds) == USB2_OK &&
	    bounds.frame_bytes == 3 && bounds.min_bytes_per_second == 24000 &&
	    bounds.max_bytes_per_second == 144000);
	assert(usb2_decode_uac_type1_metadata(audio_fixed,
	    sizeof(audio_fixed), &audio) == USB2_OK);
	assert(audio.channels == 1 && audio.discrete_count == 1 &&
	    audio.min_hz == 48000 && audio.max_hz == 48000 &&
	    audio.discrete_hz[0] == 48000 && !audio.discrete_hz[1]);
	assert(usb2_uac_rate_advertised(&audio, 48000, &advertised) == USB2_OK && advertised);
	assert(usb2_uac_rate_advertised(&audio, 44100, &advertised) == USB2_OK && !advertised);
	assert(usb2_uac_nominal_geometry(&audio, 48000, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 2 && geometry.bytes_per_second == 96000);
	assert(usb2_uac_nominal_geometry(&audio, 44100, &geometry) == USB2_UNSUPPORTED &&
	    geometry.frame_bytes == 2 && geometry.bytes_per_second == 96000);
	assert(usb2_uac_nominal_bounds(&audio, &bounds) == USB2_OK &&
	    bounds.frame_bytes == 2 && bounds.min_bytes_per_second == 96000 &&
	    bounds.max_bytes_per_second == 96000);
	assert(usb2_decode_uac_type1_metadata(audio_multichannel,
	    sizeof(audio_multichannel), &audio) == USB2_OK);
	assert(audio.channels == 6 && audio.subframe_bytes == 4 &&
	    audio.resolution_bits == 24 && audio.discrete_count == 3 &&
	    audio.min_hz == 44100 && audio.max_hz == 96000);
	assert(usb2_uac_rate_advertised(&audio, 88200, &advertised) == USB2_OK && !advertised);
	assert(usb2_uac_nominal_geometry(&audio, 48000, &geometry) == USB2_OK &&
	    geometry.frame_bytes == 24 && geometry.bytes_per_second == 1152000);
	assert(usb2_uac_nominal_bounds(&audio, &bounds) == USB2_OK &&
	    bounds.frame_bytes == 24 && bounds.min_bytes_per_second == 1058400 &&
	    bounds.max_bytes_per_second == 2304000);
	assert(usb2_decode_uac_as_general(pcm_general, sizeof(pcm_general),
	    &general) == USB2_OK);
	assert(general.encoding == USB2_UAC_ENCODING_PCM && general.format_tag == 1 &&
	    general.terminal_link == 2 && general.delay_frames == 1);
	assert(usb2_decode_uac_as_general(pcm8_general, sizeof(pcm8_general),
	    &general) == USB2_OK);
	assert(general.encoding == USB2_UAC_ENCODING_PCM8 && general.format_tag == 2 &&
	    general.terminal_link == 3 && general.delay_frames == 2);
	assert(usb2_decode_uac_as_general(float_general, sizeof(float_general),
	    &general) == USB2_OK);
	assert(general.encoding == USB2_UAC_ENCODING_IEEE_FLOAT && general.format_tag == 3 &&
	    general.terminal_link == 4 && !general.delay_frames);
	assert(usb2_decode_uac_feature_metadata(stereo_feature,
	    sizeof(stereo_feature), &feature) == USB2_OK);
	assert(feature.unit_id == 2 && feature.source_id == 1 &&
	    feature.feature_string == 4 && feature.channels == 2 &&
	    feature.master_controls == (USB2_UAC_FEATURE_MUTE | USB2_UAC_FEATURE_VOLUME) &&
	    feature.channel_controls[0] == USB2_UAC_FEATURE_VOLUME &&
	    feature.channel_controls[1] == USB2_UAC_FEATURE_VOLUME &&
	    feature.channel_controls[2] == 0);
	assert(usb2_decode_uac_feature_metadata(master_feature,
	    sizeof(master_feature), &feature) == USB2_OK);
	assert(feature.unit_id == 3 && feature.source_id == 2 &&
	    feature.feature_string == 0 && feature.channels == 0 &&
	    feature.master_controls == USB2_UAC_FEATURE_MUTE &&
	    feature.channel_controls[0] == 0);
	assert(usb2_decode_uac_feature_metadata(wide_feature,
	    sizeof(wide_feature), &feature) == USB2_UNSUPPORTED &&
	    feature.unit_id == 3 && feature.channels == 0 &&
	    feature.master_controls == USB2_UAC_FEATURE_MUTE);
	puts("USB2 configuration, interface, endpoint, HID, CDC, UVC and UAC class metadata passed");
	return 0;
}
