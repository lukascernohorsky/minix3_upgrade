#!/usr/bin/env python3
"""Ordinary synthetic CI plans/results, not guest execution."""
import copy
import json
import unittest
from ci_acceptance import LANES, evaluate


class Acceptance(unittest.TestCase):
    def setUp(self):
        self.plan = dict.fromkeys(LANES, "true")
        self.plan["publish"] = "true"
        self.plan["virtio_network"] = "false"
        self.plan["virtio_devices"] = "false"
        self.plan["virtio_matrix"] = json.dumps([
            {"transport": transport, "scope": "network"}
            for transport in ("legacy", "modern")])
        self.jobs = {"build": {"outputs": self.plan, "result": "success"}}
        for names in LANES.values():
            for name in names:
                self.jobs[name] = {"result": "success"}

    def test_full_success(self):
        self.assertFalse(evaluate(self.jobs, "true")[1])

    def test_full_never_trusts_false_plan(self):
        for key in LANES:
            with self.subTest(key=key):
                jobs = copy.deepcopy(self.jobs)
                jobs["build"]["outputs"][key] = "false"
                for name in LANES[key]:
                    jobs[name]["result"] = "skipped"
                self.assertTrue(evaluate(jobs, "true")[1])

    def test_full_packaging_mandatory(self):
        self.plan["publish"] = "false"
        self.assertTrue(evaluate(self.jobs, "true")[1])

    def test_required_failure(self):
        for result in ("skipped", "cancelled", "failure"):
            with self.subTest(result=result):
                self.jobs["usb-install"]["result"] = result
                self.assertTrue(evaluate(self.jobs, "true")[1])

    def test_every_boot_job_is_required_in_full_and_targeted_boot(self):
        names = {"boot", "uefi-primary-install", "uefi-primary-followup"}
        self.assertEqual(set(LANES["boot"]), names)
        for full in ("true", "false"):
            for name in sorted(names):
                for result in ("skipped", "cancelled", "failure", "missing"):
                    with self.subTest(full=full, name=name, result=result):
                        jobs = copy.deepcopy(self.jobs)
                        if full == "false":
                            jobs["build"]["outputs"].update(dict.fromkeys(LANES, "false"))
                            jobs["build"]["outputs"]["boot"] = "true"
                            jobs["build"]["outputs"]["publish"] = "false"
                            for key, lane in LANES.items():
                                if key != "boot":
                                    for other in lane:
                                        jobs[other]["result"] = "skipped"
                        self.assertFalse(evaluate(jobs, full)[1])
                        if result == "missing":
                            del jobs[name]
                        else:
                            jobs[name]["result"] = result
                        self.assertIn("Required job did not succeed: " + name,
                                      evaluate(jobs, full)[1])

    def test_targeted_usb(self):
        self.plan.update(dict.fromkeys(LANES, "false"))
        self.plan["usb"] = "true"
        self.plan["publish"] = "false"
        for key, names in LANES.items():
            if key != "usb":
                for name in names:
                    self.jobs[name]["result"] = "skipped"
        self.assertFalse(evaluate(self.jobs, "false")[1])
        self.jobs["sata-display"]["result"] = "skipped"
        self.assertTrue(evaluate(self.jobs, "false")[1])

    def test_network_requested_requires_both_transports_and_matching_plan(self):
        self.plan["virtio_network"] = "true"
        for full in ("true", "false"):
            self.assertFalse(evaluate(self.jobs, full, "true")[1])
            for status in ("failure", "skipped", "cancelled"):
                jobs = copy.deepcopy(self.jobs)
                jobs["virtio-runtime"]["result"] = status
                self.assertIn("Required job did not succeed: virtio-runtime",
                              evaluate(jobs, full, "true")[1])
            jobs = copy.deepcopy(self.jobs)
            jobs["build"]["outputs"]["virtio_runtime"] = "false"
            self.assertIn("Network qualification requires both VirtIO transports",
                          evaluate(jobs, full, "true")[1])
            self.assertTrue(evaluate(self.jobs, full, "false")[1])

    def test_network_cannot_be_omitted_or_implied(self):
        self.assertTrue(evaluate(self.jobs, "true", "true")[1])
        self.assertTrue(evaluate(self.jobs, "true", "invalid")[1])
        del self.plan["virtio_network"]
        self.assertTrue(evaluate(self.jobs, "true", "false")[1])

    def test_device_request_cannot_be_omitted_or_hidden_by_network(self):
        self.plan["virtio_devices"] = "true"
        matrix = [{"transport": transport, "scope": scope}
                  for scope in ("network", "devices")
                  for transport in ("legacy", "modern")]
        self.plan["virtio_matrix"] = json.dumps(matrix)
        for full in ("true", "false"):
            self.assertFalse(evaluate(self.jobs, full, "false", "true")[1])
            for status in ("failure", "skipped", "cancelled"):
                jobs = copy.deepcopy(self.jobs)
                jobs["virtio-runtime"]["result"] = status
                self.assertIn("Required job did not succeed: virtio-runtime",
                              evaluate(jobs, full, "false", "true")[1])
            for bad in (matrix[:-1], matrix[1:], matrix + matrix[:1], [], None):
                jobs = copy.deepcopy(self.jobs)
                jobs["build"]["outputs"]["virtio_matrix"] = json.dumps(bad)
                self.assertIn("VirtIO qualification matrix differs from required scopes/transports",
                              evaluate(jobs, full, "false", "true")[1])
            jobs = copy.deepcopy(self.jobs)
            jobs["build"]["outputs"]["virtio_devices"] = "false"
            self.assertTrue(evaluate(jobs, full, "false", "true")[1])
            jobs = copy.deepcopy(self.jobs)
            jobs["build"]["outputs"]["virtio_runtime"] = "false"
            self.assertTrue(evaluate(jobs, full, "false", "true")[1])
        self.assertTrue(evaluate(self.jobs, "false", "false", "invalid")[1])
        self.assertTrue(evaluate(self.jobs, "false", "false", "false")[1])

    def test_no_lanes_and_bad_request(self):
        self.plan.update(dict.fromkeys(LANES, "false"))
        self.assertTrue(evaluate(self.jobs, "false")[1])
        self.assertTrue(evaluate(self.jobs, "")[1])


if __name__ == "__main__":
    unittest.main()
