#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
import runpy
import unittest
from pathlib import Path

bench = runpy.run_path(str(Path(__file__).with_name("pin-spread.py")))
sample = bench["sample"]
guest_sample = bench["guest_sample"]
good = ("UML userspace mode: seccomp, ncpus 1\n"
        "UML CPU pinning: on, UML CPU 0 on host CPU 1, its stubs on host CPU 8\n"
        "podos-pin: getppid 2001 ns\nreboot: Power down\n")


class Samples(unittest.TestCase):
    def test_proven_modes(self):
        self.assertEqual(guest_sample(good, 1, [1, 8]), 2001)
        off = good.replace("on, UML CPU 0 on host CPU 1, its stubs on host CPU 8", "off (uml_pin=0)")
        self.assertEqual(guest_sample(off, 0, [4]), 2001)

    def test_reject_bad_controls(self):
        for log in ("", "podos-pin: getppid 0 ns", "podos-pin: getppid -2 ns",
                    "podos-pin: getppid 5 us", good + "podos-pin: getppid 2001 ns\n"):
            with self.subTest(log=log), self.assertRaises(ValueError):
                sample(log)

    def test_reject_incomplete_or_wrong_guest(self):
        for log in (good.replace("seccomp", "ptrace"), good.replace("ncpus 1", "ncpus 2"),
                    good.replace("stubs on host CPU 8", "stubs on host CPU 9"),
                    good.replace("reboot: Power down", "timeout")):
            with self.subTest(log=log), self.assertRaises(ValueError):
                guest_sample(log, 1, [1, 8])
        with self.assertRaises(ValueError):
            guest_sample(good, 0, [1, 8])


if __name__ == "__main__":
    unittest.main()
