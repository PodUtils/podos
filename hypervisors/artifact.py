#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write the manifest of each hypervisor build in a directory of release
assets (hypervisors/release-assets.sh OUT): NAME-ARCH-artifact.json, schema
podos-artifact-2 (kernels/README.md), for NAME qemu, qemu-VARIANT,
cloud-hypervisor, firecracker, r64m and arm64emu-user and ARCH the host
architecture.

    artifact.py DIR RELEASE

Roles of a file: binary (an archive of executables; "members" lists them),
data (the firmware archive of QEMU), components and linked (the inputs of
the link, qemu/linked.py), buildinfo, source (a source archive, its
signature, or a patch of a variant). A source asset has no architecture:
each manifest of its NAME lists it.
A user-mode emulator built from an upstream repository (r64m,
arm64emu-user) has also "upstream" (the repository), "commit" (from its
pin.env) and "build_flags" (the "build-flags:" line of its BUILDINFO).
Exit codes: 0 written, 1 an input is missing or wrong, 64 usage.
"""

import glob
import hashlib
import json
import os
import re
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
ARCHS = ("amd64", "arm64")
DESC = {
    "qemu": "QEMU: system and user-mode emulators, qemu-img, firmware",
    "cloud-hypervisor": "Cloud Hypervisor: cloud-hypervisor and ch-remote",
    "firecracker": "Firecracker: firecracker and jailer",
    "r64m": "r64m: a user-mode emulator of x86-64 programs for arm64 hosts",
    "arm64emu-user": "arm64emu-user: arm64chroot, a user-mode emulator of arm64 programs",
}
# NAME -> (directory, prefix of the pins) of the builds from an upstream
# repository.
UPSTREAM = {"r64m": ("r64m", "R64M"), "arm64emu-user": ("arm64emu-user", "A64")}


def die(msg, code=1):
    print(f"artifact.py: {msg}", file=sys.stderr)
    sys.exit(code)


def pins(path):
    """KEY=VALUE lines of a pin file (no shell expansion is needed here)."""
    env = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^([A-Z0-9_]+)=(.*)$", line.strip())
            if m:
                env[m.group(1)] = m.group(2).strip("\"'")
    return env


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def members(path):
    with tarfile.open(path, "r:gz") as t:
        return sorted(m.name for m in t.getmembers() if m.isfile())


def products():
    """NAME -> (version, source asset names) from the pins of hypervisors/."""
    q = pins(os.path.join(HERE, "qemu", "pin.env"))
    v = q["PKG_VERSION"]
    qsrc = [f"qemu-{v}.tar.xz", f"qemu-{v}.tar.xz.sig", f"qemu-{v}-subprojects.tar.xz",
            f"libslirp-{q['DEP_LIBSLIRP_VERSION']}.tar.xz", f"glib-{q['DEP_GLIB_VERSION']}.tar.xz",
            f"libaio-{q['DEP_LIBAIO_VERSION']}.tar.xz"]
    # The patches of each build (PKG_BASE_PATCHES) are source assets too.
    qsrc += [os.path.basename(p) for p in q.get("PKG_BASE_PATCHES", "").split(",") if p]
    out = {"qemu": (v, qsrc + [q["DEP_LIBFUSE_ASSET"]])}
    for env in sorted(glob.glob(os.path.join(HERE, "qemu", "variants", "*.env"))):
        name = pins(env)["PKG_NAME"]
        variant = os.path.basename(env)[:-4]
        patches = sorted(os.path.basename(p) for p in glob.glob(os.path.join(HERE, "qemu", "variants", variant, "*.patch")))
        out[name] = (v, qsrc + patches)
    ch = pins(os.path.join(HERE, "cloud-hypervisor", "pin.env"))["CH_VERSION"]
    fc = pins(os.path.join(HERE, "firecracker", "pin.env"))["FC_VERSION"]
    out["cloud-hypervisor"] = (ch, [f"cloud-hypervisor-{ch}.tar.xz"])
    out["firecracker"] = (fc, [f"firecracker-{fc}.tar.xz"])
    for name, (sub, key) in UPSTREAM.items():
        v = pins(os.path.join(HERE, sub, "pin.env"))[f"{key}_VERSION"]
        out[name] = (v, [f"{name}-{v}.tar.xz"])
    return out


def upstream(d, name, arch):
    """The fields of a build from an upstream repository, or {}."""
    if name not in UPSTREAM:
        return {}
    sub, key = UPSTREAM[name]
    pin = pins(os.path.join(HERE, sub, "pin.env"))
    info = os.path.join(d, f"{name}-{arch}-BUILDINFO.txt")
    if not os.path.isfile(info):
        die(f"{name}: no {os.path.basename(info)} in {d}")
    with open(info, encoding="utf-8") as f:
        flags = [line[len("build-flags: "):].rstrip("\n") for line in f if line.startswith("build-flags: ")]
    if len(flags) != 1:
        die(f"{name}: {os.path.basename(info)} has not one build-flags line")
    repo = pin[f"{key}_REPO"]
    return {"upstream": repo[:-4] if repo.endswith(".git") else repo,
            "commit": pin[f"{key}_COMMIT"], "build_flags": flags[0]}


def entry(d, name, role):
    path = os.path.join(d, name)
    e = {"role": role, "asset": name, "size": os.path.getsize(path), "sha256": sha256(path)}
    if role == "binary":
        e["members"] = members(path)
    return e


def manifest(d, release, name, version, sources, arch):
    """The manifest of NAME for host ARCH, or None when DIR has no build of it."""
    # The longest names first, so that qemu does not take qemu-pcache-*.
    others = [n for n in products() if n != name and n.startswith(name + "-")]
    # A QEMU rebuild has an asset version VERSION.N. Do not mix two builds.
    revision = r"(?:\.[1-9][0-9]*)?" if name == "qemu" or name.startswith("qemu-") else ""
    pat = re.compile(rf"^{re.escape(name)}-(?:(.+)-)?({re.escape(version)}{revision})-linux-{arch}\.tar\.gz$")
    versions = set()
    files = []
    for f in sorted(os.listdir(d)):
        m = pat.match(f)
        if not m or any(f.startswith(o + "-") for o in others):
            continue
        versions.add(m.group(2))
        files.append(entry(d, f, "data" if m.group(1) == "data" else "binary"))
    if not files:
        return None
    if len(versions) != 1:
        die(f"{name}: mixed archive versions for {arch}: {sorted(versions)}")
    asset_version = versions.pop()
    for suffix, role in (("components.txt", "components"), ("linked.txt", "linked")):
        f = f"{name}-{asset_version}-linux-{arch}.{suffix}"
        if os.path.isfile(os.path.join(d, f)):
            files.append(entry(d, f, role))
    f = f"{name}-{arch}-BUILDINFO.txt"
    if os.path.isfile(os.path.join(d, f)):
        files.append(entry(d, f, "buildinfo"))
    for f in sources:
        if not os.path.isfile(os.path.join(d, f)):
            die(f"{name}: no source asset {f} in {d}")
        files.append(entry(d, f, "source"))
    base = name.split("-")[0] if name.startswith("qemu-") else name
    desc = DESC[base] + (f" (the variant {name})" if base != name else "")
    doc = {
        "schema": "podos-artifact-2",
        "kind": "build",
        "target": name,
        "description": desc,
        "release": release,
        "version": version,
        "arch": arch,
        "linking": "static",
        "files": files,
    }
    doc.update(upstream(d, name, arch))
    return doc


def main(argv):
    if len(argv) != 3:
        die("usage: artifact.py DIR RELEASE", 64)
    d, release = argv[1], argv[2]
    if not os.path.isdir(d):
        die(f"no directory {d}")
    n = 0
    for name, (version, sources) in products().items():
        for arch in ARCHS:
            doc = manifest(d, release, name, version, sources, arch)
            if doc is None:
                continue
            out = os.path.join(d, f"{name}-{arch}-artifact.json")
            with open(out + ".tmp", "w", encoding="utf-8") as f:
                json.dump(doc, f, indent=1, sort_keys=True)
                f.write("\n")
            os.replace(out + ".tmp", out)
            n += 1
    if n == 0:
        die(f"no hypervisor build in {d}")
    print(f"hypervisor manifests: {n} in {d}")


if __name__ == "__main__":
    main(sys.argv)
