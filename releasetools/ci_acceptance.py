#!/usr/bin/env python3
"""Evaluate required CI lane results; never infer a full run from its outputs."""
import json
import os
import sys

LANES = {
    "boot": ["boot", "uefi-primary-install", "uefi-primary-followup"], "mbr": ["mbr-reinstall"],
    "gpt_r": ["gpt-reinstall-r"], "gpt_f": ["gpt-reinstall-f"],
    "usb": ["usb-install", "sata-runtime", "usb-display", "sata-display"],
    "extended": ["extended-runtime"], "bios_usb": ["bios-usb-install"],
    "virtio_runtime": ["virtio-runtime"],
}


def evaluate(jobs, full, network_requested="false", devices_requested="false"):
    required = {"build"}
    errors = []
    plan = jobs.get("build", {}).get("outputs", {})
    if network_requested not in ("true", "false"):
        errors.append("Invalid network qualification request")
    if plan.get("virtio_network") != network_requested:
        errors.append("Network qualification selection differs from request")
    if network_requested == "true":
        required.update(LANES["virtio_runtime"])
        if plan.get("virtio_runtime") != "true":
            errors.append("Network qualification requires both VirtIO transports")
    if devices_requested not in ("true", "false"):
        errors.append("Invalid VirtIO device qualification request")
    if plan.get("virtio_devices") != devices_requested:
        errors.append("VirtIO device qualification selection differs from request")
    expected = [{"transport": transport, "scope": scope}
                for scope in (("network", "devices") if devices_requested == "true"
                              else ("network",))
                for transport in ("legacy", "modern")]
    try:
        matrix = json.loads(plan.get("virtio_matrix", ""))
    except (TypeError, ValueError):
        matrix = None
    if matrix != expected:
        errors.append("VirtIO qualification matrix differs from required scopes/transports")
    if devices_requested == "true":
        required.update(LANES["virtio_runtime"])
        if plan.get("virtio_runtime") != "true":
            errors.append("VirtIO device qualification requires both independent transports")
    if full not in ("true", "false"):
        errors.append("Invalid full-run request")
    for key, names in LANES.items():
        value = plan.get(key)
        if value not in ("true", "false"):
            errors.append("Missing or invalid lane selection: " + key)
        if full == "true" or value == "true":
            required.update(names)
        if full == "true" and value != "true":
            errors.append("Full run did not select lane: " + key)
    if full == "true" and plan.get("publish") != "true":
        errors.append("Full run did not select image packaging")
    if len(required) == 1:
        errors.append("No runtime lane selected")
    for name in sorted(required):
        if jobs.get(name, {}).get("result") != "success":
            errors.append("Required job did not succeed: " + name)
    return required, errors


def main():
    jobs = json.loads(os.environ["RESULTS"])
    required, errors = evaluate(jobs, os.environ["FULL_CI"],
                                os.environ["VIRTIO_NETWORK_REQUEST"],
                                os.environ["VIRTIO_DEVICE_REQUEST"])
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print("### MINIX acceptance lanes", file=summary)
        for error in errors:
            print("- " + error, file=summary)
        for job, info in jobs.items():
            print(f"- {job}: {info['result']}"
                  + (" (required)" if job in required else ""), file=summary)
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
