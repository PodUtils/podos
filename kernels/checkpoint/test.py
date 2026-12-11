#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Fast fault tests. check.sh tests the real filesystem and the supplied kernel."""
import argparse
import errno
import hashlib
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("capture", Path(__file__).with_name("capture.py"))
cap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cap)


class CaptureTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.dir = Path(d.name)
        self.args = argparse.Namespace(instance=self.dir, cow=self.dir/"cow", base=self.dir/"base",
                                       output=self.dir/"copy", base_sha256=hashlib.sha256(b"B").hexdigest(),
                                       mconsole="uml_mconsole", timeout=4.0)
        self.args.cow.write_bytes(bytes.fromhex("4f4f4f4d00000003") + bytes(256))
        self.args.base.write_bytes(b"B")
        self.args.base.chmod(0o444)
        self.console = cap.Instance.__new__(cap.Instance)
        self.console.dir = self.dir
        self.console.pid = os.getpid()
        self.console.proc = Path("/proc/self")
        self.console.sock = self.dir/"mconsole"
        self.console.sock.touch()
        self.console.socket_id = cap.identity(self.console.sock.stat())
        (self.dir/"pid").write_text(str(os.getpid()))
        self.console.client = str(self.dir/"client")
        self.console.timeout = .2
        def reply(*cmd):
            if cmd == ("version",):
                return "Linux fixture"
            self.assertEqual(cmd, ("config", "ubd0"))
            return f"{self.args.cow},{self.args.base}"
        self.reply = reply

    def invoke(self, ioctl, reply=None):
        with patch.object(cap, "Instance", return_value=self.console), \
                patch.object(self.console, "ask", side_effect=reply or self.reply), \
                patch.object(cap.fcntl, "ioctl", side_effect=ioctl):
            cap.capture(self.args)

    def test_timed_out_client(self):
        Path(self.console.client).write_text("#!/bin/sh\nexec sleep 30\n")
        os.chmod(self.console.client, 0o700)
        with self.assertRaisesRegex(ValueError, "timed out.*network namespace"):
            self.console.ask("version")

    def test_refuse_changed_pid(self):
        (self.dir/"pid").write_text("1")
        with self.assertRaisesRegex(ValueError, "process changed"):
            self.invoke(None)

    def test_network_namespace(self):
        with patch.object(cap.os.path, "samefile", return_value=False):
            with self.assertRaisesRegex(ValueError, "network namespace"):
                self.invoke(None)

    def test_refuse_writable_base(self):
        self.args.base.chmod(0o600)
        with self.assertRaisesRegex(ValueError, "read-only backing"):
            self.invoke(None)

    def test_no_published_or_partial_copy_on_error(self):
        def no_clone(*unused):
            raise OSError(errno.EOPNOTSUPP, "operation not supported")
        with self.assertRaisesRegex(ValueError, "no byte-copy fallback"):
            self.invoke(no_clone)
        self.assertFalse(self.args.output.exists())
        self.assertEqual(list(self.dir.glob(".uml-copy-*")), [])

    def test_late_output_collision(self):
        def collision(out, request, source):
            self.assertEqual(request, cap.FICLONE)
            os.write(out, os.pread(source, 512, 0))
            self.args.output.write_bytes(b"other producer")
        with self.assertRaises(FileExistsError):
            self.invoke(collision)
        self.assertEqual(self.args.output.read_bytes(), b"other producer")
        self.assertEqual(list(self.dir.glob(".uml-copy-*")), [])

    def test_source_rebound(self):
        def change(out, unused, source):
            os.write(out, os.pread(source, 512, 0))
            self.args.cow.rename(self.dir/"old")
            self.args.cow.write_bytes(b"replacement")
        with self.assertRaisesRegex(ValueError, "does not use the supplied"):
            self.invoke(change)
        self.assertFalse(self.args.output.exists())

    def test_bad_header(self):
        def bad(out, unused, source):
            os.write(out, b"no COW here")
        with self.assertRaisesRegex(ValueError, "version-3 COW"):
            self.invoke(bad)
        self.assertFalse(self.args.output.exists())


if __name__ == "__main__":
    unittest.main()
