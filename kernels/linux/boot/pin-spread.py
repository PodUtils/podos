#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Print the syscall cost across fresh UML boots to the release bench asset."""
import gzip
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import tempfile


def sample(log):
    values = re.findall(r"^podos-pin: getppid ([1-9][0-9]*) ns$", log, re.M)
    if len(values) != 1:
        raise ValueError("expected one positive getppid sample")
    return int(values[0])


def guest_sample(log, pin, cpus):
    if ("UML userspace mode: seccomp, ncpus 1" not in log
            or not re.search(r"^reboot: Power down$", log, re.M)):
        raise ValueError("wrong UML mode or no clean power-off")
    want = (f"on, UML CPU 0 on host CPU {cpus[0]}, its stubs on host CPU {cpus[1]}"
            if pin else "off (uml_pin=0)")
    if not re.search(r"UML CPU pinning: " + re.escape(want) + r"$", log, re.M):
        raise ValueError("no kernel confirmation of pin state: " + want)
    return sample(log)


def summary(label, values):
    return (f"pin-spread {label} samples={len(values)} min_ns={min(values)} "
            f"median_ns={statistics.median(values):g} max_ns={max(values)}")


def run(image, probe, out):
    image, probe, out = (Path(p).resolve() for p in (image, probe, out))
    cpus = sorted(os.sched_getaffinity(0))[:2]
    mask = ",".join(map(str, cpus))
    # This process and its children only. Never change host CPU settings.
    os.sched_setaffinity(0, cpus)
    out.mkdir()
    root = out / "root"
    root.mkdir()
    shutil.copyfile(probe, root / "init")
    (root / "init").chmod(0o755)
    os.utime(root / "init", (0, 0))
    archive = subprocess.run(["cpio", "-o", "-H", "newc", "--quiet",
                              "--reproducible", "-R", "0:0"],
                             cwd=root, input=b"init\n", stdout=subprocess.PIPE, check=True)
    initrd = out / "init.cpio.gz"
    initrd.write_bytes(gzip.compress(archive.stdout, mtime=0))
    values = {"native": [], "pin_off": [], "pin_on": []}
    print(f"pin-spread ncpus=1 host_affinity={mask} ns_per_getppid", flush=True)
    if len(cpus) < 2:
        print("pin-spread pin_on unavailable: only one allowed host CPU")
    # Alternate which mode starts a pair. Measure native once per pair.
    for pair in range(1, 6):
        native = subprocess.run([probe, "--native"], text=True, capture_output=True,
                                check=True, timeout=15)
        control = sample(native.stdout)
        values["native"].append(control)
        print(f"pin-spread pair={pair} native={control}", flush=True)
        for pin in ((0, 1) if pair % 2 else (1, 0)):
            if pin and len(cpus) < 2:
                continue
            with tempfile.TemporaryDirectory(prefix="uml-", dir=out) as work:
                log = out / f"pair-{pair}-pin-{pin}.log"
                with log.open("wb") as sink:
                    rc = subprocess.run(["timeout", "-k", "5", "45", image, "mem=256M",
                                         "ncpus=1", "seccomp=on", f"uml_pin={pin}",
                                         f"initrd={initrd}", "rdinit=/init", "con0=fd:0,fd:1",
                                         "con=null", f"uml_dir={work}", "umid=bench", "panic=-1"],
                                        stdin=subprocess.DEVNULL, stdout=sink,
                                        stderr=subprocess.STDOUT, cwd=work,
                                        env={**os.environ, "TMPDIR": work}).returncode
                if rc:
                    raise ValueError(f"UML exit {rc}: {log}")
                try:
                    cost = guest_sample(log.read_text(errors="replace"), pin, cpus)
                except ValueError as e:
                    raise ValueError(f"{e}: {log}") from e
                label = "pin_on" if pin else "pin_off"
                values[label].append(cost)
                print(f"pin-spread pair={pair} {label}={cost} guest_minus_native_ns={cost-control}", flush=True)
    for label, vals in values.items():
        if vals:
            print(summary(label, vals))
            if label != "native":
                print(summary(label + "_minus_native", [a-b for a, b in zip(vals, values["native"])]))


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(f"usage: {sys.argv[0]} KERNEL STATIC_PIN_INIT NEW_DIR")
    try:
        run(*sys.argv[1:])
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        sys.exit(f"pin-spread: {e}")
