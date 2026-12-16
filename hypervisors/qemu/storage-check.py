#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check whole qcow2 disks and bounded raw ranges without a block device."""
import contextlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def run(*args):
    return subprocess.check_output(args, timeout=8)


@contextlib.contextmanager
def server(*args, ready):
    with tempfile.TemporaryFile() as log:
        p = subprocess.Popen(args, stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 5
            while not ready() and p.poll() is None and time.monotonic() < deadline:
                time.sleep(0.05)
            if p.poll() is not None or not ready():
                raise RuntimeError(f"{args[0]} did not become ready")
            yield
        finally:
            if p.poll() is None:
                p.terminate()
            try:
                status = p.wait(timeout=4)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise RuntimeError(f"{args[0]} did not stop")
            log.seek(0)
            sys.stderr.buffer.write(log.read())
            if not sys.exc_info()[0] and status not in (0, -15):
                raise RuntimeError(f"{args[0]} stopped with status {status}")


def check(bindir, work):
    img, nbd, qsd = (bindir / ("qemu-" + n) for n in ("img", "nbd", "storage-daemon"))
    exports = run(qsd, "--export", "help").decode().splitlines()
    if not {"nbd", "fuse"} <= set(exports):
        raise ValueError(f"missing compiled export: {exports}")
    seed = bytes((i * 31 + i // 251) % 256 for i in range(65536))
    raw, disk, endpoint = (work / n for n in ("expected.raw", "test.qcow2", "endpoint"))
    for part in (False, True):
        start, size = (4096, 8192) if part else (0, len(seed))
        raw.write_bytes(seed)
        run(img, "convert", "-f", "raw", "-O", "qcow2", raw, disk)
        opts = ["-f", "qcow2", disk]
        if part:
            opts = ["--image-opts", f"driver=raw,offset={start},size={size},file.driver=qcow2,file.file.filename={disk}"]
        # Persistent: info and convert use two separate connections.
        with server(nbd, "--persistent", "--read-only", "-k", endpoint, *opts, ready=endpoint.is_socket):
            url = f"nbd+unix:///?socket={endpoint}"
            if json.loads(run(img, "info", "--output=json", url))["virtual-size"] != size:
                raise ValueError("NBD exported the wrong size")
            out = work / "readback.raw"
            run(img, "convert", "-f", "raw", "-O", "raw", url, out)
            if out.read_bytes() != seed[start:start + size]:
                raise ValueError("bytes from NBD differ")
        endpoint.unlink(missing_ok=True)
        print(f"storage: NBD offset={start} size={size}: byte comparison passed", flush=True)
        if not Path("/dev/fuse").exists():
            continue
        # QSD accepts the raw range as a block node, not as --image-opts.
        block = {"driver": "qcow2", "file": {"driver": "file", "filename": str(disk)}}
        if part:
            block = {"driver": "raw", "offset": start, "size": size, "file": block}
        endpoint.touch()
        with server(qsd, "--blockdev", json.dumps(dict(block, **{"node-name": "disk"})),
                    "--export", f"type=fuse,id=e,node-name=disk,mountpoint={endpoint},writable=on,allow-other=off",
                    ready=lambda: endpoint.stat().st_size == size):
            with endpoint.open("r+b", buffering=0) as f:
                if f.read() != seed[start:start + size]:
                    raise ValueError("initial FUSE data differs")
                f.seek(size - 512)
                f.write(b"Z" * 512)
                os.fsync(f.fileno())
        endpoint.unlink()
        raw.write_bytes(seed[:start + size - 512] + b"Z" * 512 + seed[start + size:])
        run(img, "compare", "-f", "raw", "-F", "qcow2", raw, disk)
        print(f"storage: FUSE offset={start} size={size}: write persisted; whole disk compared")
    if not Path("/dev/fuse").exists():
        if os.environ.get("PODOS_REQUIRE_FUSE") == "1":
            raise RuntimeError("this gate requires /dev/fuse")
        print("storage: FUSE mount not tested: no /dev/fuse (compiled export present)")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: storage-check.py BIN_DIR")
    try:
        with tempfile.TemporaryDirectory(prefix="podos-disk-", dir="/tmp") as d:
            check(Path(sys.argv[1]).resolve(), Path(d))
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as e:
        sys.exit(f"storage: {e}")
