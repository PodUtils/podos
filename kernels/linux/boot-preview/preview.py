#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Probe a final, pinned UML dist; verify a private receipt; never change dist."""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import selectors
import signal
import stat
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
STATIC = HERE.parents[2] / "scripts/check-static.sh"
TARGET_MODES = {"uml": ("ptrace",), "uml-smp": ("ptrace", "seccomp"), "uml-smp-bbr3": ("ptrace", "seccomp")}
NAMES = {"kernel": "linux", "kconfig": "config", "buildinfo": "BUILDINFO.txt", "bench": "bench.txt"}
MAX_LOG = 2 << 20


def need(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def blob(path, limit):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        st = os.fstat(f.fileno())
        need(stat.S_ISREG(st.st_mode) and st.st_size <= limit, f"not a bounded regular file: {path.name}")
        data = f.read(limit + 1)
    need(len(data) <= limit, "file grew while reading")
    return data


def obj(pairs):
    doc = dict(pairs)
    need(len(doc) == len(pairs), "duplicate JSON field")
    return doc


def same(left, right):
    return json.dumps(left, sort_keys=True) == json.dumps(right, sort_keys=True)


def read_doc(data):
    return json.loads(data, object_pairs_hook=obj)


def dist(path, pin, mode, ncpus):
    raw = blob(path / "artifact.json", 1 << 20)
    need(re.fullmatch("[0-9a-f]{64}", pin) and sha(raw) == pin, "original manifest pin mismatch")
    man = read_doc(raw)
    target = man["target"]
    need(
        target in TARGET_MODES
        and man["arch"] == "um"
        and man["linking"] == "static"
        and man["schema"] == "podos-artifact-1"
        and "kind" not in man
        and "boot_requirements" not in man,
        "not an unchanged bootable UML manifest",
    )
    need(
        man["uml"]["modes"] in (["ptrace"], ["ptrace", "seccomp"])
        and mode in TARGET_MODES[target]
        and mode in man["uml"]["modes"]
        and man["uml"]["default_mode"] == "ptrace",
        "unsupported UML mode",
    )
    need(
        type(man["vcpus_max"]) is int and 1 <= ncpus <= min(64, man["vcpus_max"]),
        "CPU request exceeds target",
    )
    need(mode != "ptrace" or ncpus == 1, "ptrace requires one CPU")
    files = {}
    for f in man["files"]:
        role = f["role"]
        need(
            role in NAMES and role not in files and f["asset"] == target + "-" + NAMES[role],
            "unexpected or duplicate UML payload",
        )
        data = blob(path / NAMES[role], (128 << 20) if role == "kernel" else (2 << 20))
        need(
            f["sha256"] == sha(data) and type(f["size"]) is int and f["size"] == len(data),
            f"bad {role} digest or size",
        )
        if role != "kernel":
            data.decode("utf-8")
            need(b"\0" not in data, "expected text metadata")
        files[role] = data
    need({"kernel", "kconfig", "buildinfo"} <= files.keys(), "missing UML payload")
    allowed = {"artifact.json", "SHA256SUMS"} | {NAMES[r] for r in files}
    need(all(p.name in allowed for p in path.iterdir()), "unmanifested file in dist")
    return man, files["kernel"]


def locations(distdir, root, run):
    distdir, root = distdir.resolve(strict=True), root.resolve(strict=True)
    # The workflow uploads each kernel directory, then the packager flattens it.
    # Refuse the entire sibling-output tree, not just this target's directory.
    need(
        not root.is_relative_to(distdir.parent) and not distdir.is_relative_to(root),
        "state and the dist parent must be disjoint directories",
    )
    s = root.stat()
    need(
        stat.S_ISDIR(s.st_mode) and s.st_uid == os.geteuid() and s.st_mode & 0o077 == 0,
        "state must already be an owner-only directory",
    )
    need(re.fullmatch("[0-9a-f]{32}", run), "run must be a fresh 32-hex ID")
    return root / run


def archive(init, challenge):
    # Small uncompressed newc records; Linux accepts this format as an initramfs.
    out = bytearray()
    entries = [
        ("dev", 0o040755, b""),
        ("sys", 0o040755, b""),
        ("dev/console", 0o020600, b""),
        ("init", 0o100755, init),
        ("challenge", 0o100400, (challenge + "\n").encode()),
        ("TRAILER!!!", 0, b""),
    ]
    for i, (name, mode, data) in enumerate(entries, 1):
        fields = (
            i,
            mode,
            0,
            0,
            1,
            0,
            len(data),
            0,
            0,
            5 if name == "dev/console" else 0,
            1 if name == "dev/console" else 0,
            len(name) + 1,
            0,
        )
        out.extend(("070701" + "".join(f"{v:08x}" for v in fields) + name + "\0").encode())
        out.extend(b"\0" * (-len(out) % 4))
        out.extend(data)
        out.extend(b"\0" * (-len(out) % 4))
    return gzip.compress(bytes(out), mtime=0)


def boot(args, cwd):
    env = {"HOME": str(cwd), "TMPDIR": str(cwd), "PATH": os.defpath, "LC_ALL": "C"}
    p = subprocess.Popen(
        args,
        cwd=cwd,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    buf = bytearray()
    end = time.monotonic() + 60
    try:
        with selectors.DefaultSelector() as io:
            io.register(p.stdout, selectors.EVENT_READ)
            while True:
                left = end - time.monotonic()
                need(left > 0 and io.select(left), "boot timed out")
                part = os.read(p.stdout.fileno(), 65536)
                if not part:
                    break
                buf.extend(part)
                need(len(buf) <= MAX_LOG, "boot log too large")
        need(
            p.wait(timeout=max(0, end - time.monotonic())) == 0,
            "UML did not power off cleanly: " + bytes(buf[-400:]).decode(errors="replace"),
        )
        return bytes(buf)
    finally:
        # Only kill while we still own the child PID. After wait() reaps it
        # the number can refer to another process group on a busy host.
        if p.returncode is None:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            p.wait()
        p.stdout.close()


def observed(log, ctx):
    lines = log.replace(b"\r", b"").splitlines()
    mode, n = ctx["mode"], ctx["cpus"]
    mode_lines = [s for s in lines if re.match(rb"^(?:\[\s*[\d.]+\]\s*)?UML userspace mode:", s)]
    expect = f"UML userspace mode: {mode}, ncpus {n}".encode()
    need(
        len(mode_lines) == 1 and mode_lines[0].endswith(expect), "wrong or ambiguous observed UML mode/count"
    )
    proof = [s for s in lines if s.startswith(b"PODOS-PREVIEW-")]
    prefix = ("PODOS-PREVIEW-OK " + ctx["challenge"] + " online=").encode()
    need(len(proof) == 1 and proof[0].startswith(prefix), "missing, stale or conflicting guest observation")
    cpus = []
    for span in proof[0][len(prefix) :].split(b","):
        match = re.fullmatch(rb"(0|[1-9][0-9]{0,2})(?:-(0|[1-9][0-9]{0,2}))?", span)
        need(match, "invalid guest online mask")
        a = int(match[1])
        b = int(match[2] or match[1])
        need(a <= b < ctx["max"] and b - a < 64, "online CPU ID out of range")
        cpus.extend(range(a, b + 1))
    need(cpus == sorted(set(cpus)) and len(cpus) == n, "guest online mask disagrees with requested count")
    power = [s for s in lines if re.fullmatch(rb"(?:\[\s*[\d.]+\]\s*)?reboot: Power down", s)]
    need(
        len(power) == 1 and lines.index(mode_lines[0]) < lines.index(proof[0]) < lines.index(power[0]),
        "no ordered mode, guest observation and power-off",
    )
    return len(cpus)


def jsonout(path, data):
    with path.open("x", encoding="utf-8") as f:
        json.dump(data, f, sort_keys=True)
        f.write("\n")


def execute(a):
    location = locations(a.dist, a.state, a.run)
    man, kernel = dist(a.dist, a.pin, a.mode, a.cpus)
    ctx = {
        "format": 1,
        "run": a.run,
        "pin": a.pin,
        "target": man["target"],
        "kernel_sha256": sha(kernel),
        "mode": a.mode,
        "cpus": a.cpus,
        "max": man["vcpus_max"],
    }
    if a.command == "probe":
        location.mkdir(mode=0o700)  # never reuse a failed or successful run ID
        ctx["challenge"] = secrets.token_hex(16)
        jsonout(location / "request.json", ctx)
        with tempfile.TemporaryDirectory(dir=location) as td:
            work = Path(td)
            image = work / "linux"
            init = work / "init"
            ram = work / "probe.cpio.gz"
            image.write_bytes(kernel)
            image.chmod(0o500)
            subprocess.run(
                [a.cc, "-static", "-Os", "-Wall", "-Wextra", "-Werror", "-o", init, HERE / "probe-init.c"],
                check=True,
            )
            for elf in (image, init):
                with elf.open("rb") as f:
                    hdr = f.read(20)
                need(hdr[:6] == b"\x7fELF\x02\x01" and hdr[18:20] == b"\x3e\x00", "not an x86_64 ELF")
                # Also require a successful ELF decoder; a failed decoder is not a static result.
                subprocess.run(["readelf", "-lWd", elf], check=True, stdout=subprocess.DEVNULL)
            subprocess.run(
                [STATIC, image, init], check=True, stdout=sys.stderr, env={"PATH": os.defpath, "LC_ALL": "C"}
            )
            ram.write_bytes(archive(init.read_bytes(), ctx["challenge"]))
            log = boot(
                [
                    image,
                    "mem=256M",
                    f"ncpus={a.cpus}",
                    "seccomp=" + ("on" if a.mode == "seccomp" else "off"),
                    f"initrd={ram}",
                    "rdinit=/init",
                    "con0=fd:0,fd:1",
                    "con=null",
                    "panic=-1",
                ],
                work,
            )
        (location / "console.log").write_bytes(log)
        n = observed(log, ctx)
        jsonout(location / "passed.json", {"context": ctx, "log_sha256": sha(log), "online_count": n})
        return

    need(location.is_dir() and not location.is_symlink(), "missing private run")
    request = read_doc(blob(location / "request.json", 8192))
    challenge = request.pop("challenge")
    need(same(request, ctx) and re.fullmatch("[0-9a-f]{32}", challenge), "run context mismatch")
    ctx["challenge"] = challenge
    log = blob(location / "console.log", MAX_LOG)
    n = observed(log, ctx)
    passed = read_doc(blob(location / "passed.json", 8192))
    need(same(passed, {"context": ctx, "log_sha256": sha(log), "online_count": n}), "receipt mismatch")
    rows = [
        {"mode": "uml-" + m, "isolation_grade": "trusted", "ncpus_verified": [n] if m == a.mode else []}
        for m in TARGET_MODES[man["target"]]
        if m in man["uml"]["modes"]
    ]
    # A successful run on one workstation does not establish a minimum CPU ISA.
    man["boot_requirements"] = dict(
        rows[0], modes=rows, cpu_isa_level="unknown", static_release_compliant=True
    )
    runpy.run_path(str(HERE / "contract.py"))["validate"](man)
    print(json.dumps(man, sort_keys=True, indent=1))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("command", choices=("probe", "verify"))
    p.add_argument("--dist", type=Path, required=True)
    p.add_argument("--pin", required=True, help="independent SHA-256 of the original artifact.json")
    p.add_argument("--state", type=Path, required=True)
    p.add_argument("--run", required=True)
    p.add_argument("--mode", choices=("ptrace", "seccomp"), required=True)
    p.add_argument("--cpus", type=int, required=True)
    p.add_argument("--cc", default="cc", help="host C compiler for the private static probe init")
    try:
        execute(p.parse_args())
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as e:
        print(f"boot-preview: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
