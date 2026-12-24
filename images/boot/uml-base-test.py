#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Offline release-base preparation tests on temporary regular files."""
import concurrent.futures
import hashlib
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import tempfile
import unittest

TOOL = Path(__file__).resolve().parents[1] / "uml-base.py"
IID = "agent-box-amd64"
EPOCH = 1796083200


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


class Base(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.d = Path(d.name)
        self.base = self.d / "base.ext4"
        self.info = self.d / (IID + ".BUILDINFO.txt")
        self.archive = self.d / (IID + ".ext4.zst")
        self.man = self.d / (IID + "-artifact.json")
        self.raw = (b"release fixture\x00" + bytes(2048)) * 13
        self.info.write_text(f"image {IID}: Debian trixie at snapshot TEST, SOURCE_DATE_EPOCH {EPOCH}\n"
                             f"OCI manifest sha256:{'4' * 64}\n"
                             f"ext4 (decompressed) sha256 {sha(self.raw)}, {len(self.raw)} bytes; zstd test\n")
        self.archive.write_bytes(subprocess.check_output(["zstd", "-qc"], input=self.raw))
        self.doc = {"schema": "podos-artifact-2", "kind": "image", "target": "agent-box",
                    "arch": "amd64", "release": "test-release",
                    "ext4": {"sha256": sha(self.raw), "size": len(self.raw), "mtime": EPOCH}}
        self.sign()

    def sign(self):
        self.doc["files"] = [{"asset": f.name, "role": role, "sha256": sha(f.read_bytes()),
                              "size": f.stat().st_size}
                             for f, role in [(self.info, "buildinfo"), (self.archive, "ext4_zst")]]
        self.pin()

    def pin(self):
        self.man.write_text(json.dumps(self.doc))
        self.digest = sha(self.man.read_bytes())

    def invoke(self, mode="prepare", *flags, base=None, expected=0):
        p = subprocess.run([sys.executable, "-I", TOOL, mode, self.man, base or self.base,
                            "--manifest-sha256", self.digest, *flags], capture_output=True, text=True,
                           timeout=8)
        if expected is None:
            return p
        self.assertEqual(p.returncode, expected, p.stderr)
        if expected != 0:
            self.assertNotIn("Traceback", p.stderr)
            self.assertEqual(p.stdout, "")
            self.assertFalse(list(self.d.glob(".uml-base-*")))
            return p.stderr
        return json.loads(p.stdout)

    def test_prepare_and_verify_two_directories(self):
        data = self.d / "data.img"
        data.write_bytes(b"separate state")
        report = self.invoke("prepare", "--data-disk", data)
        self.assertEqual(report["ext4_sha256"], sha(self.raw))
        self.assertEqual(report["mtime"], EPOCH)
        self.assertEqual(report["size"], len(self.raw))
        self.assertEqual(report["data_disk"], {"size": data.stat().st_size, "slot": "ubd1"})
        self.assertEqual(self.base.read_bytes(), self.raw)
        self.assertEqual(self.base.stat().st_mtime_ns, EPOCH * 10**9)
        self.assertEqual(self.base.stat().st_mode & 0o777, 0o444)
        second = self.d / "second"
        second.mkdir()
        other = second / self.base.name
        self.assertEqual(self.invoke("prepare", "--data-disk", data, base=other), report)
        self.assertNotEqual(other.stat().st_ino, self.base.stat().st_ino)
        self.archive.unlink()
        self.assertEqual(self.invoke("verify", "--data-disk", data, base=other), report)
        self.assertEqual(data.read_bytes(), b"separate state")

    def publish(self):
        """The manifest that images/artifact.py writes for these files."""
        idx = json.dumps({"manifests": [{"digest": "sha256:" + "4" * 64}]}).encode()
        member = tarfile.TarInfo("./index.json")
        member.size = len(idx)
        with tarfile.open(self.d / (IID + ".oci.tar"), "w") as archive:
            archive.addfile(member, io.BytesIO(idx))
        sb = bytearray(1024 + 128)
        struct.pack_into("<I", sb, 1024, 0xE0F5E1E2)
        (self.d / (IID + ".erofs")).write_bytes(sb)
        (self.d / (IID + ".packages.txt")).write_text("test 1.0\n")
        return subprocess.run([sys.executable, "-I", TOOL.with_name("artifact.py"), self.d, "test-release"],
                              capture_output=True, text=True, timeout=8)

    def test_release_producer_to_prepare_cli(self):
        p = self.publish()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.digest = sha(self.man.read_bytes())
        self.assertEqual(json.loads(self.man.read_text())["ext4"],
                         {"sha256": sha(self.raw), "size": len(self.raw), "mtime": EPOCH, "label": "podos", "unpack": "zstd -d"})
        self.assertEqual(self.invoke()["ext4_sha256"], sha(self.raw))
        self.invoke("verify")

    def test_inputs_bound_to_trusted_manifest(self):
        self.man.write_bytes(self.man.read_bytes() + b" ")
        self.assertIn("trusted sha256", self.invoke(expected=1))
        self.pin()
        self.info.write_text(self.info.read_text() + "line\n")
        self.assertIn("BUILDINFO does not match", self.invoke(expected=1))
        self.sign()
        self.archive.write_bytes(b"wrong")
        self.assertIn("compressed image does not match", self.invoke(expected=1))
        self.assertFalse(self.base.exists())

    def test_bad_inner_digest_and_bad_zstd_publish_nothing(self):
        self.doc["ext4"]["sha256"] = "a" * 64
        self.pin()
        self.assertIn("decompressed", self.invoke(expected=1))
        self.archive.write_bytes(b"incomplete zstd")
        self.sign()
        self.invoke(expected=1)
        self.assertFalse(self.base.exists())

    def test_ambiguous_entries_and_wrong_profile(self):
        self.doc["files"].append(dict(self.doc["files"][0]))
        self.pin()
        self.assertIn("exactly one", self.invoke(expected=1))
        self.sign()
        self.doc["target"] = "host"
        self.pin()
        self.assertIn("architecture", self.invoke(expected=1))

    def test_invalid_ext4_of_the_manifest(self):
        good = self.doc["ext4"]
        for bad in [{"mtime": -1}, {"mtime": 1 << 32}, {"mtime": 1.0}, {"mtime": str(EPOCH)}, {"mtime": True},
                    {"size": 0}, {"sha256": "A" * 64}]:
            self.doc["ext4"] = {**good, **bad}
            self.pin()
            self.assertIn("canonical mtime", self.invoke(expected=1))
        del self.doc["ext4"]
        self.pin()
        self.assertIn("canonical mtime", self.invoke(expected=1))
        self.doc["ext4"] = {**good, "size": good["size"] + 1}
        self.pin()
        self.assertIn("the size in the manifest", self.invoke(expected=1))

    def test_publisher_refuses_a_wrong_buildinfo(self):
        text = self.info.read_text()
        for bad, why in [(text.replace(str(EPOCH), "4294967296"), "COW header"), (text.replace(str(EPOCH), "1.0"), "one image line"),
                         (text + text.splitlines()[-1] + "\n", "one ext4 line"), (text.replace(f", {len(self.raw)} bytes", ""), "one ext4 line"),
                         (text.replace(IID, "host-amd64"), "one image line")]:
            self.info.write_text(bad)
            p = self.publish()
            self.assertEqual(p.returncode, 1, bad)
            self.assertIn(why, p.stderr)

    def test_verify_never_repairs(self):
        self.invoke()
        self.base.chmod(0o644)
        self.assertIn("read-only", self.invoke("verify", expected=1))
        self.assertEqual(self.base.stat().st_mode & 0o777, 0o644)
        self.base.write_bytes(b"bad" + self.raw[3:])
        self.base.chmod(0o444)
        os.utime(self.base, ns=(0, EPOCH * 10**9 + 1))
        self.assertIn("mtime", self.invoke("verify", expected=1))
        os.utime(self.base, ns=(0, EPOCH * 10**9))
        self.assertIn("decompressed", self.invoke("verify", expected=1))
        self.assertNotEqual(self.base.read_bytes(), self.raw)

    def test_refuse_overwrite_aliases_and_nonregular_files(self):
        other = self.d / "unrelated"
        other.write_bytes(b"untouched")
        self.base.symlink_to(other)
        self.assertIn("exists", self.invoke(expected=1))
        self.assertEqual(other.read_bytes(), b"untouched")
        self.base.unlink()
        self.base.symlink_to(self.d / "absent")
        self.assertIn("exists", self.invoke(expected=1))
        self.base.unlink()
        self.invoke()
        alias = self.d / "state.img"
        for f in [self.base, self.man, self.info, self.archive]:
            os.link(f, alias)
            self.invoke("verify", "--data-disk", alias, expected=1)
            alias.unlink()
        alias.touch()
        self.invoke("verify", "--data-disk", alias, expected=1)
        alias.unlink()
        os.mkfifo(alias)
        self.invoke("verify", "--data-disk", alias, expected=1)

    def test_two_preparers_do_not_replace_each_other(self):
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            procs = list(pool.map(lambda _: self.invoke(expected=None), range(2)))
        self.assertEqual(sorted(p.returncode for p in procs), [0, 1])
        self.invoke("verify")
        self.assertFalse(list(self.d.glob(".uml-base-*")))


if __name__ == "__main__":
    unittest.main()
