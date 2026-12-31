/* Native x86 USB 2.0 controller attachment/reset stage. No DMA schedules. */
#ifndef MINIX_USB2_HCD_H
#define MINIX_USB2_HCD_H

#include <stddef.h>
#include <stdint.h>

enum usb2_kind { USB2_NONE, USB2_UHCI, USB2_EHCI };
enum usb2_result {
	USB2_OK, USB2_INVALID, USB2_IO, USB2_TIMEOUT, USB2_FIRMWARE,
	USB2_NO_DEVICE, USB2_PORT_BUSY, USB2_OVERCURRENT, USB2_COMPANION,
	USB2_UNSUPPORTED, USB2_PENDING, USB2_TRANSFER, USB2_NOT_FOUND
};

/* The register backend validates the BAR and every width/offset. No callback
 * has to be provided for DMA, IRQ registration, or any other device. */
struct usb2_bus {
	void *ctx;
	int (*read)(void *, unsigned, unsigned, uint32_t *);
	int (*write)(void *, unsigned, unsigned, uint32_t);
	int (*cfg_read)(void *, unsigned, unsigned, uint32_t *);
	int (*cfg_write)(void *, unsigned, unsigned, uint32_t);
	int (*delay_ms)(void *);
};

struct usb2_info {
	unsigned opbase;
	unsigned ports;
	unsigned eecp;
	unsigned power_control, companions;
	uint32_t connected;
	uint32_t enabled;
	uint32_t companion;
	int halted;
};

struct usb2_options {
	unsigned product, port;
	int reset, require_both, prepare_descriptor;
};

/* Parse explicit service arguments only, no boot monitor inheritance. */
int usb2_parse_options(int, char *const *, struct usb2_options *);

enum usb2_speed { USB2_SPEED_NONE, USB2_SPEED_LOW, USB2_SPEED_FULL,
	USB2_SPEED_HIGH };

struct usb2_port_info {
	unsigned port;	/* one-based root hub port */
	enum usb2_speed speed;
	uint32_t status;
};

/* Decode the standard 18-byte, little-endian device descriptor into
 * native scalar fields. Use only a stable post-transfer byte snapshot.
 * This is independent of the EHCI/UHCI queue and does not enumerate.
 */
#define USB2_DEVICE_DESCRIPTOR_SIZE 18U
struct usb2_device_descriptor {
	uint16_t usb_version, vendor, product, device_version;
	uint8_t device_class, device_subclass, device_protocol, max_packet0;
	uint8_t manufacturer, product_string, serial_number, configurations;
};

enum usb2_result usb2_decode_device(const volatile uint8_t *, size_t,
	enum usb2_speed, struct usb2_device_descriptor *);

/* Qualifier describes the opposite FULL/HIGH speed, not a transition
 * request. Requires the complete stable CPU-owned 10-byte response.
 */
#define USB2_DEVICE_QUALIFIER_SIZE 10U
struct usb2_device_qualifier {
	enum usb2_speed other_speed;
	uint16_t usb_version;
	uint8_t device_class, device_subclass, device_protocol, max_packet0;
	uint8_t configurations;
};

enum usb2_result usb2_decode_device_qualifier(const uint8_t *, size_t,
	enum usb2_speed, struct usb2_device_qualifier *);

/* Standard string descriptor data is CPU-owned metadata only. Descriptor
 * zero is a list of LANGIDs; a nonzero index describes UTF-16LE text.
 * Decode the complete response, excluding any transfer-buffer padding.
 * Text is represented by Unicode scalar values with an explicit count:
 * it is not NUL-terminated, rendered, logged or used as an identifier.
 */
#define USB2_STRING_MAX_UNITS 126U
struct usb2_string_languages {
	uint16_t language[USB2_STRING_MAX_UNITS];
	size_t count;
};

struct usb2_string_text {
	uint32_t codepoint[USB2_STRING_MAX_UNITS];
	size_t count;
};

enum usb2_result usb2_decode_string_languages(const uint8_t *, size_t,
	struct usb2_string_languages *);
enum usb2_result usb2_decode_string_text(const uint8_t *, size_t,
	struct usb2_string_text *);

/* Standard USB 2.0 configuration header and full descriptor-stream
 * metadata. Pass stable, CPU-owned bytes, not a live controller buffer.
 * Header decoding supports the initial nine-byte read; the summary
 * needs the complete response. Neither function selects a configuration.
 */
#define USB2_CONFIGURATION_DESCRIPTOR_SIZE 9U
struct usb2_configuration_descriptor {
	uint16_t total_length, max_power_ma;
	uint8_t interfaces, configuration_value, configuration_string, attributes;
};

struct usb2_configuration_summary {
	struct usb2_configuration_descriptor header;
	uint16_t interface_descriptors, endpoint_descriptors;
};

/* Declared USB 2.0 configuration power metadata, not current draw or
 * permission to select a configuration. Self-powered configurations
 * may still declare nonzero bus current in bMaxPower.
 */
struct usb2_configuration_power {
	uint16_t max_bus_current_ma;
	uint8_t self_powered, remote_wakeup;
};

enum usb2_result usb2_configuration_power(const uint8_t *, size_t,
	struct usb2_configuration_power *);

enum usb2_result usb2_decode_configuration_header(const uint8_t *, size_t,
	struct usb2_configuration_descriptor *);
enum usb2_result usb2_decode_configuration(const uint8_t *, size_t,
	struct usb2_configuration_summary *);
/* Other-speed configuration (type 7) uses the identical summary format,
 * but is kept distinct from the current-speed interface lookup API.
 */
enum usb2_result usb2_decode_other_speed_configuration(const uint8_t *,
	size_t, struct usb2_configuration_summary *);

/* Interface Association Descriptor (IAD) expresses a function grouping
 * over interface numbers, regardless of each alternate setting. This
 * lookup needs the complete current-speed descriptor stream, not just
 * the IAD; returned metadata is not a class binding decision.
 */
#define USB2_INTERFACE_ASSOCIATION_SIZE 8U
struct usb2_interface_association {
	uint8_t first_interface, interfaces, function_class;
	uint8_t function_subclass, function_protocol, function_string;
};

enum usb2_result usb2_find_interface_association(const uint8_t *, size_t,
	unsigned, struct usb2_interface_association *);

/* Metadata lookup for one exact interface number and alternate setting,
 * or a zero-based endpoint descriptor index within that interface.
 * Both require the complete stable configuration response and preserve
 * output on failure. Endpoint fields remain raw USB 2.0 values; no
 * speed-dependent endpoint configuration or device selection occurs.
 */
struct usb2_interface_descriptor {
	uint8_t number, alternate, endpoints, interface_class;
	uint8_t interface_subclass, interface_protocol, interface_string;
};

struct usb2_endpoint_descriptor {
	uint16_t max_packet_size;
	uint8_t address, attributes, interval;
};

enum usb2_result usb2_find_interface(const uint8_t *, size_t, unsigned,
	unsigned, struct usb2_interface_descriptor *);
enum usb2_result usb2_find_endpoint(const uint8_t *, size_t, unsigned,
	unsigned, unsigned, struct usb2_endpoint_descriptor *);

/* Narrow CDC ACM functional descriptor metadata. Only the standard
 * single data-interface union is covered. This is a description, not
 * authorization to bind a serial device or configure a line.
 */
struct usb2_cdc_acm_metadata {
	uint16_t cdc_version;
	uint8_t control_interface, data_interface, acm_capabilities;
	uint8_t call_management_present, call_capabilities, call_data_interface;
};

enum usb2_result usb2_find_cdc_acm(const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_cdc_acm_metadata *);

/* Normalized CDC line coding from a complete, CPU-owned snapshot.
 * Baud is informational, not a supported-rate or line-control decision.
 * stop_half_bits represents 1, 1.5 or 2 stop bits as 2, 3 or 4.
 */
#define USB2_CDC_LINE_CODING_SIZE 7U
enum usb2_cdc_parity {
	USB2_CDC_PARITY_NONE, USB2_CDC_PARITY_ODD, USB2_CDC_PARITY_EVEN,
	USB2_CDC_PARITY_MARK, USB2_CDC_PARITY_SPACE
};

struct usb2_cdc_line_coding {
	uint32_t baud;
	uint8_t stop_half_bits, parity, data_bits;
};

enum usb2_result usb2_decode_cdc_line_coding(const uint8_t *, size_t,
	struct usb2_cdc_line_coding *);

/* Standard CDC serial-state notification metadata from a complete,
 * CPU-owned snapshot. The expected communication interface is checked;
 * the raw status and known bits describe a report, never a line action.
 */
#define USB2_CDC_SERIAL_STATE_SIZE 10U
struct usb2_cdc_serial_state {
	uint16_t bitmap;
	uint8_t interface, dcd, dsr, break_detected, ring;
	uint8_t framing_error, parity_error, overrun;
};

enum usb2_result usb2_decode_cdc_serial_state(const uint8_t *, size_t,
	unsigned, struct usb2_cdc_serial_state *);

/* Passive Ethernet connection/speed notification metadata. A connection
 * snapshot contains the connected field; a speed snapshot contains the
 * downstream/upstream rates. No notification delivery or network I/O. */
enum usb2_cdc_network_kind {
	USB2_CDC_NETWORK_CONNECTION, USB2_CDC_NETWORK_SPEED
};
struct usb2_cdc_network_state {
	enum usb2_cdc_network_kind kind;
	uint32_t downstream_bps, upstream_bps;
	uint8_t interface, connected;
};
enum usb2_result usb2_decode_cdc_network_state(const uint8_t *, size_t,
	unsigned, struct usb2_cdc_network_state *);

/* Standard CDC Ethernet networking functional descriptor, interpreted
 * as passive metadata. The MAC string field is an index, not an address.
 * Filter fields are raw advertised capabilities, not settings.
 */
#define USB2_CDC_ETHERNET_DESCRIPTOR_SIZE 13U
struct usb2_cdc_ethernet_descriptor {
	uint32_t statistics;
	uint16_t max_segment_size, multicast_filters;
	uint8_t mac_string, power_filters;
};

enum usb2_result usb2_decode_cdc_ethernet_descriptor(const uint8_t *, size_t,
	struct usb2_cdc_ethernet_descriptor *);
enum usb2_result usb2_find_cdc_ethernet_descriptor(const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_cdc_ethernet_descriptor *);

/* A complete CDC Ethernet MAC string has twelve UTF-16LE hex digits.
 * These octets describe advertised metadata only; no address assignment. */
#define USB2_CDC_MAC_ADDRESS_SIZE 6U
struct usb2_cdc_mac_metadata {
	uint8_t octets[USB2_CDC_MAC_ADDRESS_SIZE];
};
enum usb2_result usb2_decode_cdc_mac_string(const uint8_t *, size_t,
	struct usb2_cdc_mac_metadata *);

/* Single-interface UVC 1.0/1.1 VideoControl header metadata only.
 * The class total length is advertised, not a received buffer length.
 * No interface selection, stream setup or camera activation.
 */
#define USB2_UVC_SINGLE_VC_HEADER_SIZE 13U
struct usb2_uvc_vc_header {
	uint16_t version_bcd, class_total_length;
	uint32_t clock_hz;
	uint8_t streaming_interface;
};
enum usb2_result usb2_decode_uvc_vc_header(const uint8_t *, size_t,
	struct usb2_uvc_vc_header *);

/* Conventional uncompressed and MJPEG VideoStreaming descriptor metadata.
 * These are descriptions of advertised formats, never stream parameters.
 */
enum usb2_uvc_format_kind {
	USB2_UVC_FORMAT_YUY2, USB2_UVC_FORMAT_NV12, USB2_UVC_FORMAT_MJPEG
};
struct usb2_uvc_format_metadata {
	enum usb2_uvc_format_kind kind;
	uint8_t format_index, frame_count, default_frame, bits_per_pixel;
};
struct usb2_uvc_frame_metadata {
	uint16_t width, height;
	uint8_t frame_index;
};
enum usb2_result usb2_decode_uvc_format_metadata(const uint8_t *, size_t,
	struct usb2_uvc_format_metadata *);
enum usb2_result usb2_decode_uvc_frame_metadata(const uint8_t *, size_t,
	enum usb2_uvc_format_kind, struct usb2_uvc_frame_metadata *);

/* Advertised frame intervals in 100 ns units. No stream or rate selection.
 * A nonzero discrete_count is a list summary, not a continuous range. */
struct usb2_uvc_frame_timing {
	uint32_t default_interval, min_interval, max_interval, step_interval;
	uint8_t discrete_count;
};
enum usb2_result usb2_decode_uvc_frame_timing(const uint8_t *, size_t,
	enum usb2_uvc_format_kind, struct usb2_uvc_frame_timing *);

/* Test one requested interval (100 ns ticks) against a complete,
 * already supplied frame descriptor. Exact discrete membership or
 * continuous min-relative step membership; no streaming negotiation. */
enum usb2_result usb2_uvc_interval_advertised(const uint8_t *, size_t,
    enum usb2_uvc_format_kind, uint32_t, int *);

/* Descriptive UAC 1.0 Type I format metadata. Continuous ranges and
 * small discrete lists report advertised frequencies only.
 */
#define USB2_UAC_MAX_DISCRETE_RATES 8U
struct usb2_uac_type1_metadata {
	uint8_t channels, subframe_bytes, resolution_bits, discrete_count;
	uint32_t min_hz, max_hz;
	uint32_t discrete_hz[USB2_UAC_MAX_DISCRETE_RATES];
};
enum usb2_result usb2_decode_uac_type1_metadata(const uint8_t *, size_t,
	struct usb2_uac_type1_metadata *);
/* Query only an advertised sample rate from decoded Type I metadata.
 * A discrete list is not a continuous range; this does not select a mode.
 */
enum usb2_result usb2_uac_rate_advertised(const struct usb2_uac_type1_metadata *,
	uint32_t, int *);
/* Descriptor-only geometry for an advertised nominal cadence; excludes
 * transport framing and does not choose a device mode.
 */
struct usb2_uac_nominal_geometry {
	uint32_t frame_bytes;
	uint64_t bytes_per_second;
};
enum usb2_result usb2_uac_nominal_geometry(const struct usb2_uac_type1_metadata *,
	uint32_t, struct usb2_uac_nominal_geometry *);
/* Nominal payload extremes of decoded advertised frequencies; an interval
 * does not establish membership at intervening discrete rates.
 */
struct usb2_uac_payload_bounds {
	uint32_t frame_bytes;
	uint64_t min_bytes_per_second, max_bytes_per_second;
};
enum usb2_result usb2_uac_nominal_bounds(const struct usb2_uac_type1_metadata *,
	struct usb2_uac_payload_bounds *);


/* UAC 1.0 AudioStreaming General descriptor, ordinary Type I encodings.
 * Format tag and terminal link are advertised only; no topology binding.
 */
#define USB2_UAC_AS_GENERAL_SIZE 7U
enum usb2_uac_encoding {
	USB2_UAC_ENCODING_PCM, USB2_UAC_ENCODING_PCM8, USB2_UAC_ENCODING_IEEE_FLOAT
};
struct usb2_uac_as_general {
	enum usb2_uac_encoding encoding;
	uint16_t format_tag;
	uint8_t terminal_link, delay_frames;
};
enum usb2_result usb2_decode_uac_as_general(const uint8_t *, size_t,
	struct usb2_uac_as_general *);

/* Descriptive UAC 1.0 Feature Unit, one-byte control bitmap.
 * The master and each logical channel have separate advertised bits.
 * This reports no live control state or topology binding.
 */
#define USB2_UAC_FEATURE_MAX_CHANNELS 8U
#define USB2_UAC_FEATURE_MUTE 1U
#define USB2_UAC_FEATURE_VOLUME 2U
struct usb2_uac_feature_metadata {
	uint8_t unit_id, source_id, feature_string, channels, master_controls;
	uint8_t channel_controls[USB2_UAC_FEATURE_MAX_CHANNELS];
};
enum usb2_result usb2_decode_uac_feature_metadata(const uint8_t *, size_t,
	struct usb2_uac_feature_metadata *);





/* Narrow ECM function group metadata for a single control/data Union,
 * idle data alternate zero and one explicit nonzero data alternate.
 * Endpoint descriptors are raw advertised fields, not transfer setup.
 */
struct usb2_cdc_ecm_group {
	struct usb2_cdc_ethernet_descriptor ethernet;
	struct usb2_interface_descriptor control, data;
	struct usb2_endpoint_descriptor notification, bulk_input, bulk_output;
};

enum usb2_result usb2_find_cdc_ecm_group(const uint8_t *, size_t,
	unsigned, unsigned, unsigned, struct usb2_cdc_ecm_group *);

/* Narrow fixed-format HID boot-protocol support, independent of the
 * transport. A candidate is metadata only; boot protocol must actually
 * be established before decoding input. No input event delivery.
 */
#define USB2_HID_BOOT_KEYBOARD_SIZE 8U
#define USB2_HID_BOOT_MOUSE_SIZE 3U
#define USB2_HID_BOOT_KEY_SLOTS 6U
enum usb2_hid_boot_kind {
	USB2_HID_BOOT_NONE, USB2_HID_BOOT_KEYBOARD, USB2_HID_BOOT_MOUSE
};

struct usb2_hid_boot_candidate {
	enum usb2_hid_boot_kind kind;
	struct usb2_interface_descriptor interface;
	struct usb2_endpoint_descriptor input;
};

struct usb2_hid_boot_keyboard {
	uint8_t modifiers;
	uint8_t usages[USB2_HID_BOOT_KEY_SLOTS];
};

/* Normalized metadata for one boot keyboard snapshot. Empty slots are
 * omitted, duplicate usages coalesced, and remaining usage values
 * sorted. Modifier bitmap is separate. No previous state or input events.
 */
struct usb2_hid_boot_key_set {
	uint8_t modifiers, count;
	uint8_t usages[USB2_HID_BOOT_KEY_SLOTS];
};

enum usb2_result usb2_hid_decode_boot_key_set(const uint8_t *, size_t,
	struct usb2_hid_boot_key_set *);

/* Descriptive difference between two supplied complete snapshots.
 * Not input events; the caller must establish transport continuity. */
struct usb2_hid_boot_key_difference {
    uint8_t modifiers_added, modifiers_removed, added_count, removed_count;
    uint8_t added[USB2_HID_BOOT_KEY_SLOTS], removed[USB2_HID_BOOT_KEY_SLOTS];
};
enum usb2_result usb2_hid_compare_boot_key_sets(const uint8_t *, size_t,
    const uint8_t *, size_t, struct usb2_hid_boot_key_difference *);

/* Stateful CPU-only report continuity. Initialize with reset, and reset
 * on disconnect, transfer failure or protocol changes. A malformed
 * report invalidates the baseline without publishing a transition.
 * The first subsequent valid report supplies a full snapshot only;
 * callers must resynchronize rather than synthesize missing events.
 * No event injection or hardware interaction is performed here. */
struct usb2_hid_boot_key_tracker {
    uint8_t synchronized;
    uint8_t report[USB2_HID_BOOT_KEYBOARD_SIZE];
};
struct usb2_hid_boot_key_update {
    uint8_t baseline_only;
    struct usb2_hid_boot_key_set current;
    struct usb2_hid_boot_key_difference difference;
};
void usb2_hid_boot_key_tracker_reset(struct usb2_hid_boot_key_tracker *);
enum usb2_result usb2_hid_boot_key_tracker_update(
    struct usb2_hid_boot_key_tracker *, const uint8_t *, size_t,
    struct usb2_hid_boot_key_update *);

struct usb2_hid_boot_mouse {
	uint8_t buttons;
	int16_t dx, dy;
};

/* Normalized metadata for one boot mouse snapshot. Motion axes indicate
 * nonzero relative displacement in this report only. Button count
 * describes the advertised three-button state, not transitions/events.
 */
#define USB2_HID_MOUSE_AXIS_X 1U
#define USB2_HID_MOUSE_AXIS_Y 2U
struct usb2_hid_boot_mouse_metadata {
	int16_t dx, dy;
	uint8_t buttons, buttons_down, motion_axes;
};

enum usb2_result usb2_hid_decode_boot_mouse_metadata(const uint8_t *, size_t,
	struct usb2_hid_boot_mouse_metadata *);

enum usb2_result usb2_hid_boot_candidate(const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_hid_boot_candidate *);
enum usb2_result usb2_hid_decode_boot_keyboard(const uint8_t *, size_t,
	struct usb2_hid_boot_keyboard *);
enum usb2_result usb2_hid_decode_boot_mouse(const uint8_t *, size_t,
	struct usb2_hid_boot_mouse *);

/* CPU-only boot-class transport profile for a selected descriptor span.
 * Validate single-transaction interrupt endpoints at the supplied speed.
 * Periods are requested cadence in 125-us units, not scheduled bus time.
 * Setup fields describe class requests only; no control transfer, device
 * configuration, DMA, interrupt polling, or input event is performed.
 * SET_IDLE is the explicit keyboard policy of zero duration/report ID zero;
 * SET_REPORT is a one-byte keyboard output request via the control pipe.
 * An optional interrupt OUT endpoint is described separately, not selected.
 */
#define USB2_HID_BOOT_SETUP_SIZE 8U
#define USB2_HID_BOOT_LED_MASK 0x1fU
struct usb2_hid_boot_profile {
    enum usb2_speed speed;
    struct usb2_hid_boot_candidate candidate;
    struct usb2_endpoint_descriptor output;
    uint32_t input_period_uframes, output_period_uframes;
    uint16_t report_descriptor_length;
    uint8_t input_report_length, output_present;
    uint8_t keyboard_requests;
    uint8_t set_protocol[USB2_HID_BOOT_SETUP_SIZE];
    uint8_t set_idle[USB2_HID_BOOT_SETUP_SIZE];
    uint8_t set_report[USB2_HID_BOOT_SETUP_SIZE];
};
enum usb2_result usb2_hid_boot_profile(const uint8_t *, size_t,
    unsigned, unsigned, enum usb2_speed, struct usb2_hid_boot_profile *);

/* CPU-only, single-endpoint periodic schedule plan. LOW/FULL assumes a
 * direct UHCI port, not an EHCI transaction translator behind a hub.
 * No list pointer, DMA ownership, transfer or device activation is set.
 * frame_stride and frame_phase index a 1024-entry periodic frame list.
 * For EHCI, start_mask denotes the selected high-speed microframes.
 */
#define USB2_HID_PERIODIC_FRAMES 1024U
struct usb2_hid_periodic_plan {
    enum usb2_kind controller;
    uint32_t requested_uframes, scheduled_uframes;
    uint16_t frame_stride, frame_phase;
    uint8_t start_mask, report_length, endpoint_address;
};
enum usb2_result usb2_hid_boot_poll_plan(
    const struct usb2_hid_boot_profile *, uint32_t,
    struct usb2_hid_periodic_plan *);
/* CPU-only 1024-frame membership map. UHCI slots contain 0/1; EHCI
 * slots contain an S-mask (0 means not scheduled). No DMA/link pointers. */
struct usb2_hid_poll_map {
    struct usb2_hid_periodic_plan plan;
    uint8_t frames[USB2_HID_PERIODIC_FRAMES];
};
enum usb2_result usb2_hid_boot_poll_map(
    const struct usb2_hid_boot_profile *, uint32_t,
    struct usb2_hid_poll_map *);
/* Raw standard HID boot keyboard LED bitmap: bits 0..4 Num, Caps,
 * Scroll, Compose and Kana. Reject reserved bits rather than guessing.
 * This is a report byte, not native input-driver LED-state mapping. */
enum usb2_result usb2_hid_boot_led_report(unsigned, uint8_t *);

/* Stateful mouse button continuity. Relative displacement belongs to
 * this report alone and is never accumulated across a missing report.
 * First valid report after reset or failure is a baseline-only snapshot,
 * with no inferred button additions/removals. No events are delivered.
 */
struct usb2_hid_boot_mouse_tracker {
    uint8_t synchronized, buttons;
};
struct usb2_hid_boot_mouse_update {
    struct usb2_hid_boot_mouse_metadata current;
    uint8_t baseline_only, buttons_added, buttons_removed;
};
void usb2_hid_boot_mouse_tracker_reset(struct usb2_hid_boot_mouse_tracker *);
enum usb2_result usb2_hid_boot_mouse_tracker_update(
    struct usb2_hid_boot_mouse_tracker *, const uint8_t *, size_t,
    struct usb2_hid_boot_mouse_update *);

/* Narrow SCSI transparent Bulk-Only Transport metadata. Inputs are
 * stable CPU-owned bytes, not live controller buffers. The candidate
 * cannot authorize a transfer, device registration or storage access.
 */
#define USB2_MASS_CSW_SIZE 13U
#define USB2_MASS_CAPACITY10_SIZE 8U
struct usb2_mass_storage_candidate {
	struct usb2_interface_descriptor interface;
	struct usb2_endpoint_descriptor input, output;
};

enum usb2_bot_status {
	USB2_BOT_COMMAND_PASSED, USB2_BOT_COMMAND_FAILED, USB2_BOT_PHASE_ERROR
};

struct usb2_bot_completion {
	uint32_t tag, residue;
	enum usb2_bot_status status;
};

struct usb2_mass_capacity {
	uint32_t last_lba, block_size;
	uint64_t bytes;
};

enum usb2_result usb2_mass_storage_candidate(const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_mass_storage_candidate *);
/* USB2_OK means the wrapper was decoded, not that the command passed.
 * Consumers must inspect status and independently qualify data transfer.
 */
enum usb2_result usb2_mass_decode_csw(const uint8_t *, size_t, uint32_t,
	uint32_t, struct usb2_bot_completion *);
enum usb2_result usb2_mass_decode_capacity10(const uint8_t *, size_t,
	struct usb2_mass_capacity *);

/* Passive SCSI READ CAPACITY(16) response geometry. Reported logical
 * and physical block sizes and provisioning flags do not imply that
 * the existing storage transport supports those geometries or operations.
 */
#define USB2_MASS_CAPACITY16_SIZE 32U
struct usb2_mass_capacity16_metadata {
	uint64_t last_lba, blocks, bytes, physical_block_size;
	uint32_t logical_block_size;
	uint16_t lowest_aligned_lba;
	uint8_t logical_per_physical_exp, provisioning_enabled;
	uint8_t deallocated_reads_zero;
};

enum usb2_result usb2_mass_decode_capacity16(const uint8_t *, size_t,
	struct usb2_mass_capacity16_metadata *);

/* Normalized logical geometry metadata from either complete RC10 or
 * RC16 reply. The format is explicit; RC10's sentinel has no geometry.
 * This is independent of the existing restricted storage I/O policy.
 */
enum usb2_mass_capacity_format {
	USB2_MASS_GEOMETRY_RC10, USB2_MASS_GEOMETRY_RC16
};

struct usb2_mass_logical_geometry {
	uint64_t last_lba, blocks, bytes;
	uint32_t logical_block_size;
};

enum usb2_result usb2_mass_decode_logical_geometry(
	enum usb2_mass_capacity_format, const uint8_t *, size_t,
	struct usb2_mass_logical_geometry *);

/* Narrow, read-only SCSI metadata request bytes and standard INQUIRY
 * response. Serialization fills CPU-owned memory only; no submission.
 * The future transport must independently qualify the transfer and CSW.
 */
#define USB2_MASS_CBW_SIZE 31U
#define USB2_MASS_INQUIRY_SIZE 36U
enum usb2_mass_metadata_command {
	USB2_MASS_STANDARD_INQUIRY, USB2_MASS_READ_CAPACITY10
};

struct usb2_mass_metadata_request {
	uint8_t bytes[USB2_MASS_CBW_SIZE];
	uint32_t expected_bytes;
};

struct usb2_mass_inquiry {
	uint8_t peripheral_qualifier, peripheral_type, removable;
	uint8_t version, response_format;
	char vendor[9], product[17], revision[5];
};

enum usb2_result usb2_mass_build_metadata_request(
	enum usb2_mass_metadata_command, uint32_t, unsigned,
	struct usb2_mass_metadata_request *);
enum usb2_result usb2_mass_decode_inquiry(const uint8_t *, size_t,
	struct usb2_mass_inquiry *);

/* Standard VPD supported page list (page 0x00) from a complete,
 * CPU-owned reply. Membership describes advertised pages only and is
 * not authorization to retrieve a page or issue a command.
 */
#define USB2_MASS_VPD_PAGE_BITMAP_BYTES 32U
struct usb2_mass_vpd_pages {
	uint16_t count;
	uint8_t peripheral_qualifier, peripheral_type;
	uint8_t bitmap[USB2_MASS_VPD_PAGE_BITMAP_BYTES];
};

enum usb2_result usb2_mass_decode_vpd_pages(const uint8_t *, size_t,
	struct usb2_mass_vpd_pages *);
enum usb2_result usb2_mass_vpd_page_supported(const struct usb2_mass_vpd_pages *,
	unsigned, int *);

/* Common direct-access block limits VPD page (0xb0) fields. Values
 * are advertised logical block counts, not a local transfer policy;
 * zero maximum means no reported bound, not an unlimited capability.
 */
struct usb2_mass_vpd_block_limits {
	uint16_t optimal_granularity;
	uint32_t maximum_length, optimal_length;
};

enum usb2_result usb2_mass_decode_vpd_block_limits(const uint8_t *, size_t,
	struct usb2_mass_vpd_block_limits *);

/* Narrow VPD unit-serial (page 0x80) textual metadata from a complete,
 * CPU-owned reply. Explicit lengths exclude the four-byte page header.
 * This is display metadata, not a unique identifier or a device request.
 */
#define USB2_MASS_VPD_SERIAL_MAX 251U
struct usb2_mass_vpd_serial {
	uint16_t advertised_length, text_length;
	uint8_t peripheral_qualifier, peripheral_type;
	char serial[USB2_MASS_VPD_SERIAL_MAX + 1U];
};

enum usb2_result usb2_mass_decode_vpd_serial(const uint8_t *, size_t,
	struct usb2_mass_vpd_serial *);

/* SCSI sense metadata from a complete, stable response snapshot. The
 * fixed-format information field is exposed only when marked valid.
 * Descriptor-format extensions remain opaque. This is diagnostic data,
 * not authorization to retry, reset a device or issue a command.
 */
#define USB2_MASS_FIXED_SENSE_SIZE 18U
enum usb2_mass_sense_format {
	USB2_MASS_SENSE_FIXED, USB2_MASS_SENSE_DESCRIPTOR
};
struct usb2_mass_sense {
	enum usb2_mass_sense_format format;
	uint8_t deferred, key, asc, ascq, information_valid;
	uint32_t information;
};

enum usb2_result usb2_mass_decode_sense(const uint8_t *, size_t,
	struct usb2_mass_sense *);

/* External USB 2.0 hub class metadata, independent of the controller.
 * Parse complete, stable CPU-owned responses only. No port selection,
 * power changes, class requests or downstream enumeration.
 */
#define USB2_HUB_BITMAP_BYTES 32U
#define USB2_HUB_STATUS_SIZE 4U
struct usb2_hub_descriptor {
	uint16_t characteristics, power_on_delay_ms;
	uint8_t ports, controller_current_ma, bitmap_bytes;
	uint8_t device_removable[USB2_HUB_BITMAP_BYTES];
	uint8_t power_control_mask[USB2_HUB_BITMAP_BYTES];
};

struct usb2_hub_port_status {
	uint16_t status, change;
	enum usb2_speed speed;
	uint8_t connected, enabled, suspended, overcurrent, resetting, powered;
};

enum usb2_result usb2_decode_hub_descriptor(const uint8_t *, size_t,
	struct usb2_hub_descriptor *);
enum usb2_result usb2_hub_port_removable(const struct usb2_hub_descriptor *,
	unsigned, int *);
/* Declared port classification, not connected device counts or power policy. */
struct usb2_hub_port_inventory {
	uint8_t ports, removable_ports, nonremovable_ports;
};
enum usb2_result usb2_hub_port_inventory(const struct usb2_hub_descriptor *,
	struct usb2_hub_port_inventory *);
/* Passive aggregation of already decoded snapshots, one per declared port.
 * Unavailable observations do not imply detached or unpowered ports.
 */
struct usb2_hub_port_observation {
	uint8_t available;
	struct usb2_hub_port_status status;
};
struct usb2_hub_status_inventory {
	uint8_t ports, observed, unavailable, connected, enabled, powered;
	uint8_t suspended, resetting, overcurrent, low_speed, full_speed, high_speed;
};
enum usb2_result usb2_hub_status_inventory(const struct usb2_hub_descriptor *,
	const struct usb2_hub_port_observation *, size_t,
	struct usb2_hub_status_inventory *);
/* Declared characteristics only; never use these to set port power. */
enum usb2_hub_power_switching {
	USB2_HUB_POWER_GANGED, USB2_HUB_POWER_INDIVIDUAL, USB2_HUB_POWER_NONE
};
enum usb2_hub_overcurrent_mode {
	USB2_HUB_OVERCURRENT_GLOBAL, USB2_HUB_OVERCURRENT_INDIVIDUAL,
	USB2_HUB_OVERCURRENT_NONE
};
struct usb2_hub_capabilities {
	enum usb2_hub_power_switching power_switching;
	enum usb2_hub_overcurrent_mode overcurrent_mode;
	uint8_t compound_device, port_indicators;
};
enum usb2_result usb2_hub_capabilities(const struct usb2_hub_descriptor *,
	struct usb2_hub_capabilities *);
enum usb2_result usb2_decode_hub_port_status(const uint8_t *, size_t,
	struct usb2_hub_port_status *);

/* External hub status-notification endpoint candidate and bitmap
 * interpretation. Bytes are stable CPU-owned snapshots, never a live
 * interrupt buffer. No request or interrupt/endpoint activation.
 */
struct usb2_hub_candidate {
	struct usb2_interface_descriptor interface;
	struct usb2_endpoint_descriptor input;
	uint8_t device_protocol, notification_bytes;
};

struct usb2_hub_changes {
	uint16_t pending_ports;
	uint8_t ports, hub_pending;
	uint8_t changed[USB2_HUB_BITMAP_BYTES];
};

enum usb2_result usb2_hub_candidate(const struct usb2_device_descriptor *,
	const struct usb2_hub_descriptor *, const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_hub_candidate *);
enum usb2_result usb2_decode_hub_changes(const struct usb2_hub_descriptor *,
	const uint8_t *, size_t, struct usb2_hub_changes *);
enum usb2_result usb2_hub_port_pending(const struct usb2_hub_changes *,
	unsigned, int *);

/* Narrow HID class descriptor (not the HID report descriptor body).
 * Locate the 0x21 descriptor only within one selected HID interface's
 * validated configuration span. The reported byte length is metadata,
 * not authorization to allocate, fetch, parse or deliver input.
 */
struct usb2_hid_class_descriptor {
	uint16_t hid_version, report_length;
	uint8_t country_code, subordinate_count, physical_count;
};

enum usb2_result usb2_decode_hid_class_descriptor(const uint8_t *, size_t,
	struct usb2_hid_class_descriptor *);
enum usb2_result usb2_find_hid_class_descriptor(const uint8_t *, size_t,
	unsigned, unsigned, struct usb2_hid_class_descriptor *);

enum usb2_result usb2_port_reset(const struct usb2_bus *, enum usb2_kind,
	uint32_t, unsigned, struct usb2_port_info *);

enum usb2_kind usb2_match(uint16_t, uint16_t, uint32_t);
int usb2_valid_bar(enum usb2_kind, uint32_t, uint32_t, int);
enum usb2_result usb2_inspect(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);
enum usb2_result usb2_reset(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);

/* EHCI high-speed endpoint-zero requests. The page is physically
 * contiguous, 4KiB aligned, and never shared with other DMA data. */
#define USB2_EHCI_PAGE_SIZE 4096U
#define USB2_EHCI_SETUP_QTD 0x80U
#define USB2_EHCI_DATA_QTD 0xc0U
#define USB2_EHCI_STATUS_QTD 0x100U
#define USB2_EHCI_SETUP_BUF 0x180U
#define USB2_EHCI_DATA_BUF 0x200U
#define USB2_EHCI_TOKEN 8U
enum usb2_ehci_request { USB2_GET_DESCRIPTOR, USB2_SET_ADDRESS };
struct usb2_ehci_page {
	uint32_t word[USB2_EHCI_PAGE_SIZE / sizeof(uint32_t)];
};
enum usb2_result usb2_ehci_build(struct usb2_ehci_page *, uint32_t,
	enum usb2_ehci_request, unsigned, unsigned);
/* Inspect only after DMA quiescence. Never treat a completed token alone
 * as proof of a valid descriptor or successful address assignment. Supply
 * the original lease physical address and exact submitted request arguments. */
enum usb2_result usb2_ehci_complete(const volatile struct usb2_ehci_page *,
	uint32_t, enum usb2_ehci_request, unsigned, unsigned);
enum usb2_result usb2_ehci_prepare(const struct usb2_bus *, uint32_t,
	unsigned, struct usb2_ehci_page *, uint32_t);

#endif
