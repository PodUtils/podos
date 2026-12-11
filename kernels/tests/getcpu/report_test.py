#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("getcpu_report", Path(__file__).with_name("report.py"))
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)


def console():
    lines = ["getcpu: kernel=test machine=x86_64 glibc=2.39 rseq_size=0 cpus=2,7"]
    for r in range(8):
        for m in (("libc", "syscall") if r % 4 < 2 else ("syscall", "libc")):
            lines.append(f"getcpu: sample round={r+1} cpu={(2, 7)[r%2]} method={m} calls=8192 elapsed_ns=16384")
    return "\n".join([*lines, "PODOS-GETCPU-PASS"])


class ReportTests(unittest.TestCase):
    def test_complete(self):
        self.assertEqual(report.summarize(console())[1], {"libc": 2.0, "syscall": 2.0})

    def test_incomplete_or_conflicting(self):
        log = console()
        for before, after in (
            ("cpus=2,7", "cpus=2,2"),
            ("round=2 cpu=7", "round=2 cpu=2"),
            ("calls=8192", "calls=8191"),
            ("method=syscall", "method=libc"),
            ("elapsed_ns=16384", "elapsed_ns=0"),
            ("round=8", "round=1"),
            ("PODOS-GETCPU-PASS", ""),
            ("PODOS-GETCPU-PASS", "PODOS-GETCPU-FAIL\nPODOS-GETCPU-PASS"),
        ):
            with self.subTest(before=before, after=after), self.assertRaises(ValueError):
                report.summarize(log.replace(before, after, 1))
        with self.assertRaises(ValueError):
            report.summarize("\n".join(log.splitlines()[0:-2] + ["PODOS-GETCPU-PASS"]))


if __name__ == "__main__":
    unittest.main()
