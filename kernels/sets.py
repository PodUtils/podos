#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write and check the set descriptors of a release: set-ARCH-artifact.json,
schema podos-artifact-2, kind set (kernels/README.md, "The set descriptor
of each architecture").

    sets.py DIR RELEASE      write set-amd64- and set-arm64-artifact.json
    sets.py --verify DIR     check each manifest of DIR against DIR/SHA256SUMS

DIR holds the release assets with the kernel manifests (TARGET-artifact.json,
with their TARGET-config) and the image manifests (images/artifact.py). A
tuple of a set is one (profile, rung, kernel, format) of PLAN. It is
qualified when the release holds the rung line of its check, incompatible
when the image needs an EROFS decoder that the kernel lacks, else
unqualified. The kernels table gives the EROFS decoders and the IKCONFIG
state of each kernel (asset name: target, erofs_decoders, ikconfig) from
its TARGET-config. The members of a set (files) are the kernel and image assets
of its qualified tuples; set_digest is the SHA-256 of their canonical JSON
(digest()).
Exit codes: 0 written or checked, 1 an input is missing or a check failed,
3 a tuple has a rung line but is incompatible, 64 usage.
"""

import hashlib
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PROFILES = ("agent-box", "agent-box-dev", "agent-box-browser", "agent-box-dind", "host", "web")
ARCHS = ("amd64", "arm64")
FORMATS = {"ext4.zst": "ext4_zst", "erofs": "erofs", "oci.tar": "oci_archive"}
BOOT = "root=/dev/vda rw console={c} podos.verify panic=-1"
UML_BOOT = "mem=2G ubd0=DISK root=/dev/ubda rw con0=fd:0,fd:1 con=null podos.verify panic=-1"
UML_MOUNT = "mem=512M ubd0r=IMAGE initrd=INITRAMFS con0=fd:0,fd:1 con=null panic=-1"
# The checks of release.yml (job rungs): (arch, rung, kernel target,
# format, init, console, command line, evidence, proof). The evidence is
# the release asset that the check writes: {p} is the profile. A check
# with no evidence (None) is not in the release: its tuple is unqualified.
PLAN = (
    ("amd64", "kvm", "native-x86_64", "ext4.zst", "image", "ttyS0", BOOT.format(c="ttyS0"),
     "{p}-amd64-kvm.json", "boot"),
    ("amd64", "tcg", "native-x86_64", "ext4.zst", "image", "ttyS0", BOOT.format(c="ttyS0"),
     "{p}-amd64-tcg.json", "boot"),
    ("amd64", "uml", "uml", "ext4.zst", "image", "con0", UML_BOOT, "{p}-amd64-uml.json", "boot"),
    ("amd64", "uml", "uml", "erofs", "podvm", "con0", UML_MOUNT, "{p}-amd64-erofs-uml.txt", "erofs-mount"),
    ("amd64", "uml", "uml-smp", "erofs", "podvm", "con0", UML_MOUNT, "{p}-amd64-erofs-uml-smp.txt",
     "erofs-mount"),
    ("amd64", "uml", "uml-smp-bbr3", "erofs", "podvm", "con0", UML_MOUNT,
     "{p}-amd64-erofs-uml-smp-bbr3.txt", "erofs-mount"),
    ("amd64", "pvm", "pvm-guest", "erofs", "podvm", "ttyS0", "", None, None),
    ("arm64", "tcg", "native-arm64", "ext4.zst", "image", "ttyAMA0", BOOT.format(c="ttyAMA0"),
     "{p}-arm64-tcg.json", "boot"),
    ("arm64", "kvm", "native-arm64", "ext4.zst", "image", "ttyAMA0", BOOT.format(c="ttyAMA0"),
     "{p}-arm64-kvm.json", "boot"),
)


class Fault(Exception):
    pass


class Incompatible(Fault):
    """A tuple with a rung line in the release needs a decoder that its
    kernel lacks: the record contradicts itself."""


# The EROFS decoders, in the order of the algorithm numbers of
# fs/erofs/erofs_fs.h, and the option of each. EROFS_FS_ZIP gives LZ4.
EROFS_DECODERS = (("lz4", "CONFIG_EROFS_FS_ZIP"), ("lzma", "CONFIG_EROFS_FS_ZIP_LZMA"),
                  ("deflate", "CONFIG_EROFS_FS_ZIP_DEFLATE"), ("zstd", "CONFIG_EROFS_FS_ZIP_ZSTD"))


def kconfig(path):
    conf = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line.startswith("CONFIG_") and "=" in line:
                k, v = line.split("=", 1)
                conf[k] = v.strip('"')
    return conf


def erofs_decoders(conf):
    """The EROFS decoders of a kernel with EROFS built in, else None."""
    if conf.get("CONFIG_EROFS_FS") != "y":
        return None
    return [name for name, opt in EROFS_DECODERS if conf.get(opt) == "y"]


def ikconfig(conf):
    """proc (/proc/config.gz), embedded (in the image only), module or none."""
    state = conf.get("CONFIG_IKCONFIG")
    if state == "y":
        return "proc" if conf.get("CONFIG_IKCONFIG_PROC") == "y" else "embedded"
    return "module" if state == "m" else "none"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def digest(files):
    """The set digest: the SHA-256 of the canonical JSON (sorted keys, no
    spaces, ASCII) of the list of {"asset", "sha256"} of each member,
    sorted by asset."""
    members = sorted(({"asset": f["asset"], "sha256": f["sha256"]} for f in files), key=lambda m: m["asset"])
    if len({m["asset"] for m in members}) != len(members):
        raise Fault("a set names an asset twice")
    text = json.dumps(members, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(text.encode("ascii")).hexdigest()


def read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError) as e:
        raise Fault(f"cannot read {os.path.basename(path)}: {e}") from None
    if not isinstance(doc, dict) or doc.get("schema") != "podos-artifact-2":
        raise Fault(f"{os.path.basename(path)} is not podos-artifact-2: check an old release with the tree of its tag")
    return doc


def kernel_caps(d, man):
    """The capabilities of a kernel from the kconfig asset of its manifest
    (checked against the manifest): erofs_decoders (None: no built-in
    EROFS) and ikconfig. The kernel manifests keep their old fields."""
    conf = [f for f in man["files"] if f["role"] == "kconfig"]
    if len(conf) != 1:
        raise Fault(f"the manifest of {man['target']} has not one kconfig")
    path = os.path.join(d, conf[0]["asset"])
    if sha256(path) != conf[0]["sha256"]:
        raise Fault(f"{conf[0]['asset']} does not match the manifest of {man['target']}")
    c = kconfig(path)
    return {"erofs_decoders": erofs_decoders(c), "ikconfig": ikconfig(c)}


def role_file(man, role):
    found = [f for f in man["files"] if f["role"] == role]
    if len(found) != 1:
        raise Fault(f"the manifest of {man['target']} has not one file of the role {role}")
    return found[0]


def erofs_compat(algs, decoders):
    if decoders is None:
        return {"algorithms": algs, "decoders": [], "compatible": False, "missing": ["erofs"]}
    missing = [a for a in algs if a not in decoders]
    return {"algorithms": algs, "decoders": decoders, "compatible": not missing, "missing": missing}


def tuple_of(d, plan, profile, image, kernel):
    """One tuple of a set, and its members (empty unless qualified)."""
    arch, rung, ktarget, fmt, init, console, cmdline, evidence, proof = plan
    t = {"profile": profile, "rung": rung, "kernel": ktarget, "format": fmt, "init": init, "console": console,
         "trust": image["trust"]}
    if fmt == "erofs":
        dec = kernel_caps(d, kernel)["erofs_decoders"] if kernel else None
        t["erofs"] = erofs_compat(image["erofs_algorithms"], dec) if kernel else None
    ev = evidence.format(p=profile) if evidence else None
    has_ev = ev is not None and any(f["asset"] == ev for f in image["files"])
    if t.get("erofs") and not t["erofs"]["compatible"]:
        t["status"] = "incompatible"
        t["reason"] = f"the kernel {ktarget} lacks the EROFS decoders {', '.join(t['erofs']['missing'])}"
        if has_ev:
            raise Incompatible(f"{profile} {arch} {rung} {ktarget}: the rung line {ev} is in the release, "
                        f"but {t['reason']}")
        return t, []
    if kernel is None or not has_ev:
        t["status"] = "unqualified"
        t["reason"] = (f"no kernel {ktarget} in the release" if kernel is None else
                       f"no rung line {ev} in the release" if ev else "no release check boots this pair")
        return t, []
    kfile = role_file(kernel, "kernel")
    ifile = role_file(image, FORMATS[fmt])
    t.update(status="qualified", proof=proof, evidence=ev, cmdline=cmdline,
             kernel_asset=kfile["asset"], image_asset=ifile["asset"])
    return t, [kfile, ifile]


def build(d, release, arch):
    """The set descriptor of ARCH, or None when DIR has no image of ARCH."""
    tuples, files, kernels = [], {}, {}
    images = {}
    for p in PROFILES:
        path = os.path.join(d, f"{p}-{arch}-artifact.json")
        if os.path.isfile(path):
            images[p] = read_json(path)
            if images[p].get("kind") != "image":
                raise Fault(f"{p}-{arch}-artifact.json is not of the kind image")
    if not images:
        return None
    incompatible = []
    for plan in (x for x in PLAN if x[0] == arch):
        kpath = os.path.join(d, f"{plan[2]}-artifact.json")
        kernel = read_json(kpath) if os.path.isfile(kpath) else None
        if kernel is not None:
            kfile = role_file(kernel, "kernel")
            kernels[kfile["asset"]] = dict(kernel_caps(d, kernel), target=plan[2])
        for p, image in images.items():
            t, members = tuple_of(d, plan, p, image, kernel)
            tuples.append(t)
            if t["status"] == "incompatible":
                incompatible.append(f"{p} {arch} {t['rung']} {t['kernel']}: {t['reason']}")
            for m in members:
                files[m["asset"]] = {k: m[k] for k in ("role", "asset", "size", "sha256")}
    for line in incompatible:
        print(f"sets.py: incompatible: {line}", file=sys.stderr)
    members = [files[a] for a in sorted(files)]
    if not members:
        raise Fault(f"no qualified tuple for {arch}")
    return {
        "schema": "podos-artifact-2",
        "kind": "set",
        "target": f"set-{arch}",
        "description": f"the kernel and image pairs of {arch} that the checks of the release prove",
        "release": release,
        "arch": arch,
        "linking": "none",
        "files": members,
        "set_digest": digest(members),
        "tuples": tuples,
        "kernels": kernels,
    }


def write(d, release):
    n = 0
    for arch in ARCHS:
        doc = build(d, release, arch)
        if doc is None:
            continue
        out = os.path.join(d, f"set-{arch}-artifact.json")
        with open(out + ".tmp", "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=1, sort_keys=True)
            f.write("\n")
        os.replace(out + ".tmp", out)
        print(f"set-{arch}: {doc['set_digest']} ({len(doc['files'])} members)")
        n += 1
    if n == 0:
        raise Fault(f"no image manifest in {d}")


def sums_of(d):
    sums = {}
    with open(os.path.join(d, "SHA256SUMS"), encoding="utf-8") as f:
        for line in f:
            m = re.fullmatch(r"([0-9a-f]{64})  \*?(\S+)\n?", line)
            if not m:
                raise Fault(f"SHA256SUMS: a line is not SUM  NAME: {line.strip()!r}")
            sums[m.group(2)] = m.group(1)
    return sums


def check_set(d, doc, sums):
    faults = []
    if doc.get("set_digest") != digest(doc["files"]):
        faults.append(f"the set digest {doc.get('set_digest')} does not recompute ({digest(doc['files'])})")
    members = {f["asset"]: f["sha256"] for f in doc["files"]}
    for t in doc.get("tuples", []):
        name = f"{t['profile']} {t['rung']} {t['kernel']} {t['format']}"
        e = t.get("erofs")
        if e and e["compatible"] != (not [a for a in e["algorithms"] if a not in e["decoders"]]):
            faults.append(f"{name}: the EROFS compatibility does not recompute")
        if t["status"] == "qualified" and (t["kernel_asset"] not in members or t["image_asset"] not in members):
            faults.append(f"{name}: an asset of the tuple is not a member of the set")
        if t["status"] == "qualified" and e and not e["compatible"]:
            faults.append(f"{name}: qualified, but not compatible")
        image = os.path.join(d, f"{t['profile']}-{doc['arch']}-artifact.json")
        if e and os.path.isfile(image) and read_json(image).get("erofs_algorithms") != e["algorithms"]:
            faults.append(f"{name}: the EROFS algorithms differ from the image manifest")
        caps = [k for k in doc.get("kernels", {}).values() if k.get("target") == t["kernel"]]
        if e and (len(caps) != 1 or (caps[0]["erofs_decoders"] or []) != e["decoders"]):
            faults.append(f"{name}: the EROFS decoders differ from the kernels table")
    return faults


def verify(d):
    """Each file of each manifest in SHA256SUMS has the sum of SHA256SUMS
    (and the size of the file when DIR holds it); each set recomputes."""
    sums = sums_of(d)
    faults, n, sets = [], 0, 0
    for name in sorted(s for s in sums if s.endswith("-artifact.json")):
        path = os.path.join(d, name)
        if not os.path.isfile(path):
            faults.append(f"{name}: not in {d}")
            continue
        if sha256(path) != sums[name]:
            faults.append(f"{name}: does not match SHA256SUMS")
            continue
        doc = read_json(path)
        for f in doc.get("files", []):
            if sums.get(f["asset"]) != f["sha256"]:
                faults.append(f"{name}: {f['asset']} has the sum {f['sha256']}, SHA256SUMS has {sums.get(f['asset'])}")
            local = os.path.join(d, f["asset"])
            if os.path.isfile(local) and os.path.getsize(local) != f["size"]:
                faults.append(f"{name}: {f['asset']} has {os.path.getsize(local)} bytes, not {f['size']}")
        if doc.get("kind") == "set":
            sets += 1
            faults += [f"{name}: {x}" for x in check_set(d, doc, sums)]
        n += 1
    return n, sets, faults


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == "--verify":
            n, sets, faults = verify(argv[2])
            for f in faults:
                print(f"sets.py: {f}", file=sys.stderr)
            print(f"sets.py: {n} manifests checked against SHA256SUMS, {sets} set descriptors"
                  f"{'' if sets else ' (a release before T-044 has none)'}, {len(faults)} faults")
            sys.exit(1 if faults else 0)
        if len(argv) != 3 or argv[1].startswith("-"):
            print("usage: sets.py DIR RELEASE | sets.py --verify DIR", file=sys.stderr)
            sys.exit(64)
        write(argv[1], argv[2])
    except Fault as e:
        print(f"sets.py: {e}", file=sys.stderr)
        sys.exit(3 if isinstance(e, Incompatible) else 1)
    except (OSError, KeyError, TypeError, ValueError) as e:
        print(f"sets.py: a manifest is malformed: {e!r}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv)
