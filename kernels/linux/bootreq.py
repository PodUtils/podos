#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""boot_requirements of a kernel manifest (T-085): what the kernel needs of
its host, and what its boot check proved.

    bootreq.py --verify DIR

artifact.py calls derive(). Each value comes from the build: the .config, the
compiler flags of the tree, the boot image and the record of the boot checks
(boot/record.sh). A value that the build does not prove stops the build.
kernels/linux/boot-requirements.schema.json gives the shape, and faults() the
rules between the fields. --verify checks each kernel manifest of a release in
DIR (*-artifact.json), and against TARGET-config and the kernel asset when DIR
holds them. When one kernel manifest has the field, each one must have it.
Exit codes: 0 no fault, 1 a fault, 64 usage.
"""

import hashlib
import json
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMA = os.path.join(HERE, "boot-requirements.schema.json")
UML_MODES = ("uml-ptrace", "uml-seccomp", "uml-inproc")
# The grade is a rule for the mode, not for a target: PVM-SECURITY.md for
# pvm-guest, "Trust" in kernels/README.md for UML.
GRADES = {"host": "none", "kvm-guest": "untrusted", "tcg-guest": "untrusted", "pvm-guest": "trusted",
          "uml-ptrace": "trusted", "uml-seccomp": "trusted", "uml-inproc": "trusted"}
CMDLINE = {"uml-ptrace": ["seccomp=off"], "uml-seccomp": ["seccomp=on"]}
VM_NEEDS = {"kvm-guest": ["kvm"], "pvm-guest": ["kvm-pvm"]}
# What verify_cpu() of an x86 kernel asks of the CPU (CONFIG_X86_REQUIRED_
# FEATURE_*): each CPU of x86-64-v1 has these. Another one raises the level.
X86_V1 = {"ALWAYS", "NOPL", "CX8", "CMOV", "SYSFAST32", "CPUID", "UP", "FPU", "PAE", "PSE", "PGE", "MSR", "FXSR", "XMM",
          "XMM2", "LM"}
# wrfsbase of a 64-bit register: the entry code of arch/um/inproc has it with
# no other way, and xsave64 and xgetbv beside it (trap.c, cpu.c).
WRFSBASE = re.compile(rb"\xf3[\x48\x49]\x0f\xae[\xd0-\xd7]")


class Fault(Exception):
    pass


def isa_level(karch, conf, march):
    """The CPU level of the -march= or -mcpu= words of init/main.o."""
    flags = sorted({m.split("=", 1)[1] for m in march})
    if len(flags) > 1:
        raise Fault(f"the kernel has more than one CPU level: {' '.join(flags)}")
    flag = flags[0] if flags else ""
    if karch in ("x86", "um"):
        # UML gives no -march=: that is the x86-64 of clang and of the C library.
        level = {"x86-64": "x86-64-v1", "": "x86-64-v1" if karch == "um" else None}.get(flag)
        level = level or (flag if re.fullmatch(r"x86-64-v[234]", flag) else None)
        more = {k[len("CONFIG_X86_REQUIRED_FEATURE_"):] for k, v in conf.items()
                if k.startswith("CONFIG_X86_REQUIRED_FEATURE_") and v == "y"} - X86_V1
        if more:
            raise Fault(f"the kernel requires CPU features that x86-64-v1 does not have: {' '.join(sorted(more))}")
    elif karch == "arm64":
        level = "armv8-a" if flag in ("", "armv8-a") else None
    elif karch == "riscv":
        base = re.fullmatch(r"rv64ima(fd)?c(_zicsr)?(_zifencei)?", flag)
        level = "rv64gc" if base and conf.get("CONFIG_FPU") == "y" else None
    elif karch == "loongarch":
        level = flag if flag == "loongarch64" else None
    elif karch == "powerpc":
        level = flag if flag in ("power8", "power9", "power10") else None
    elif karch == "s390":
        level = flag if re.fullmatch(r"z\w+", flag) else None
    else:
        level = None
    if level is None:
        raise Fault(f"no CPU level for {karch} with the compiler flag {flag!r}")
    return level


def modes_of(karch, conf, packaged):
    """The modes of a kernel from its .config, the default mode first."""
    def on(*names):
        return any(conf.get("CONFIG_" + n) == "y" for n in names)
    if karch == "um":
        return ["uml-inproc"] if on("UML_INPROC") else ["uml-ptrace", "uml-seccomp"]
    modes = ["host"] if packaged else []
    if on("PVM_GUEST"):
        modes.append("pvm-guest")
    # kvm_guest.config of the tree sets KVM_GUEST on x86 and PARAVIRT on arm64.
    if on("KVM_GUEST") or (karch == "arm64" and on("PARAVIRT")):
        modes.append("kvm-guest")
    if virtio_of(conf):
        modes.append("tcg-guest")
    if not modes:
        raise Fault("the .config gives no way to run this kernel")
    return modes


def virtio_of(conf):
    names = (("pci", "VIRTIO_PCI"), ("mmio", "VIRTIO_MMIO"), ("ccw", "S390_GUEST"))
    return [n for n, opt in names if conf.get("CONFIG_" + opt) == "y"]


def not_static(path):
    """Why the ELF program PATH is not static, or None."""
    with open(path, "rb") as f:
        head = f.read(64)
        if head[:6] != b"\x7fELF\x02\x01":
            return "it is not a little-endian ELF64 program"
        off, = struct.unpack_from("<Q", head, 32)
        size, count = struct.unpack_from("<HH", head, 54)
        for i in range(count):
            f.seek(off + i * size)
            ph = f.read(56)
            kind, = struct.unpack_from("<I", ph)
            if kind == 3:
                return "it has a PT_INTERP"
            if kind == 2:
                at, _, _, length = struct.unpack_from("<QQQQ", ph, 8)
                f.seek(at)
                dyn = f.read(length)
                if any(tag == 1 for tag, _ in struct.iter_unpack("<QQ", dyn[:len(dyn) // 16 * 16])):
                    return "it has a DT_NEEDED"
    return None


def read_record(path):
    """The record of boot/record.sh: {image, boots, needs, gvisor}."""
    rec = {"image": None, "boots": {}, "tested": {}, "needs": {}, "gvisor": {}}
    with open(path, encoding="ascii") as f:
        for line in f:
            w = line.split()
            if len(w) == 2 and w[0] == "image":
                rec["image"] = w[1]
            elif len(w) == 3 and w[0] == "boot" and w[2].isdigit():
                rec["boots"].setdefault(w[1], set()).add(int(w[2]))
            elif len(w) == 4 and w[0] == "refused" and w[3] in ("ok", "fail"):
                rec["tested"].setdefault(w[1], []).append(w[2])
                if w[3] == "fail":
                    rec["needs"].setdefault(w[1], []).append(w[2])
            elif len(w) == 3 and w[0] == "gvisor" and w[2] in ("ok", "fail"):
                rec["gvisor"][w[1]] = w[2] == "ok"
            else:
                raise Fault(f"the boot record has an unknown line: {line.strip()!r}")
    return rec


def derive(man, conf, image, built, march, packaged):
    """boot_requirements of the manifest MAN. IMAGE is the boot image of the
    release, BUILT the one of the build tree, which the boot check booted;
    march is the CPU words of the compiler, packaged: it has a .deb."""
    karch, top = man["arch"], man["vcpus_max"]
    rec = read_record(built["record"])
    if rec["image"] != built["sha256"]:
        raise Fault("the boot record is not of this kernel: run the boot step again")
    modes = modes_of(karch, conf, packaged)
    unknown = (set(rec["boots"]) | set(rec["tested"]) | set(rec["gvisor"])) - set(modes)
    if unknown:
        raise Fault(f"the boot record has a mode that the .config does not have: {' '.join(sorted(unknown))}")
    if not rec["boots"]:
        raise Fault("the boot record has no boot")
    rows = []
    for mode in modes:
        uml = mode in UML_MODES
        if uml and not (rec["boots"].get(mode) and rec["tested"].get(mode)):
            raise Fault(f"the boot record has no boot or no refusal in the mode {mode}")
        rows.append({
            "mode": mode,
            "isolation_grade": GRADES[mode],
            "ncpus_max": 1 if mode == "uml-ptrace" else top,
            "ncpus_verified": sorted(rec["boots"].get(mode, ())),
            "cmdline": CMDLINE.get(mode, []),
            "needs": rec["needs"].get(mode, []) if uml else VM_NEEDS.get(mode, []),
            "cpu_flags": cpu_flags(mode, image, man.get("host_notes")),
            "gvisor": rec["gvisor"].get(mode),
            "host_tasks": {"uml-inproc": "process-cpu"}.get(mode, "process") if uml else None,
            "memory_file": {"uml-inproc": "memfd"}.get(mode, "tmpfs") if uml else None,
            "virtio": [] if uml or mode == "host" else virtio_of(conf),
        })
    if man["linking"] == "static":
        why = not_static(image)
        if why:
            raise Fault(f"{os.path.basename(image)} is not static: {why}")
    # A kernel image has no program, and build.sh checks each program of a
    # package (check-static.sh): the build is here only when all are static.
    req = {"cpu_isa_level": isa_level(karch, conf, march), "static_release_compliant": True, "modes": rows}
    req.update({k: rows[0][k] for k in ("mode", "isolation_grade", "ncpus_verified")})
    bad = faults(dict(man, boot_requirements=req))
    if bad:
        raise Fault("; ".join(bad))
    return req


def cpu_flags(mode, image, host_notes):
    if mode in UML_MODES:
        with open(image, "rb") as f:
            has = WRFSBASE.search(f.read()) is not None
        if has != (mode == "uml-inproc"):
            raise Fault(f"{mode}: the program has {'a' if has else 'no'} wrfsbase instruction: see cpu_flags()")
        return ["fsgsbase", "xsave"] if has else []
    return list((host_notes or {}).get("cpu_features", [])) if mode == "host" else []


def shape(value, schema, root, at="boot_requirements"):
    """The faults of VALUE against the parts of JSON Schema that the schema
    file uses. The tests hold this to the module jsonschema."""
    known = {"$schema", "$id", "$defs", "$ref", "title", "description", "type", "enum", "properties", "required",
             "additionalProperties", "items", "minItems", "uniqueItems", "minimum", "pattern"}
    if set(schema) - known:
        raise Fault(f"the schema uses a word that bootreq.py does not know: {sorted(set(schema) - known)}")
    out = []
    if "$ref" in schema:
        out += shape(value, root["$defs"][schema["$ref"].rsplit("/", 1)[1]], root, at)
    kind = {bool: "boolean", int: "integer", str: "string", list: "array", dict: "object", type(None): "null"}.get(type(value))
    want = schema.get("type")
    if want and kind not in (want if isinstance(want, list) else [want]):
        return out + [f"{at} is not of the type {want}"]
    if "enum" in schema and not any(value == e and type(value) is type(e) for e in schema["enum"]):
        out.append(f"{at} has the unknown value {value!r}")
    if kind == "integer" and value < schema.get("minimum", value):
        out.append(f"{at} is less than {schema['minimum']}")
    if kind == "string" and "pattern" in schema and not re.search(schema["pattern"], value):
        out.append(f"{at} has the wrong form: {value!r}")
    if kind == "object" and "properties" in schema:
        out += [f"{at} has no {k}" for k in schema.get("required", []) if k not in value]
        for k, v in value.items():
            if k in schema["properties"]:
                out += shape(v, schema["properties"][k], root, f"{at}.{k}")
            elif schema.get("additionalProperties") is False:
                out.append(f"{at} has the unknown field {k}")
    if kind == "array":
        if len(value) < schema.get("minItems", 0):
            out.append(f"{at} is empty")
        if schema.get("uniqueItems") and len({json.dumps(v, sort_keys=True) for v in value}) != len(value):
            out.append(f"{at} has a value twice")
        for i, v in enumerate(value):
            out += shape(v, schema.get("items", {}), root, f"{at}[{i}]")
    return out


def faults(man):
    """The faults of boot_requirements of the kernel manifest MAN."""
    with open(SCHEMA, encoding="utf-8") as f:
        root = json.load(f)
    req = man["boot_requirements"]
    out = shape(req, root, root)
    if out:
        return out
    if "kind" in man or "version" in man or man["arch"] == "lkl":
        return ["only the manifest of a Linux kernel target has boot_requirements"]
    level = {"x86": "x86-64-", "um": "x86-64-", "arm64": "armv8-", "riscv": "rv64", "loongarch": "loongarch",
             "powerpc": "power", "s390": "z"}.get(man["arch"])
    if level is None or not req["cpu_isa_level"].startswith(level):
        out.append(f"the level {req['cpu_isa_level']} is not one of the arch {man['arch']}")
    rows = req["modes"]
    if len({r["mode"] for r in rows}) != len(rows):
        out.append("a mode occurs twice")
    out += [f"{k} is not that of the default mode" for k in ("mode", "isolation_grade", "ncpus_verified")
            if req[k] != rows[0][k]]
    for r in rows:
        m, uml, n = r["mode"], r["mode"] in UML_MODES, r["ncpus_verified"]
        if uml != (man["arch"] == "um"):
            out.append(f"{m} is not a mode of the arch {man['arch']}")
        if r["isolation_grade"] != GRADES[m]:
            out.append(f"{m} has the grade {r['isolation_grade']}, not {GRADES[m]}")
        if r["ncpus_max"] > man["vcpus_max"] or (m == "uml-ptrace" and r["ncpus_max"] != 1):
            out.append(f"{m}: ncpus_max is too large")
        if n != sorted(n) or (n and n[-1] > r["ncpus_max"]):
            out.append(f"{m}: ncpus_verified does not rise or is above ncpus_max")
        if r["cmdline"] != CMDLINE.get(m, []):
            out.append(f"{m}: the command line does not select this mode")
        vm = {"kvm", "kvm-pvm"} & set(r["needs"])
        if (uml and vm) or (not uml and r["needs"] != VM_NEEDS.get(m, [])):
            out.append(f"{m}: needs has a facility of another mode")
        if uml and not (n and r["needs"] and r["host_tasks"] and r["memory_file"]):
            out.append(f"{m}: a UML mode has a boot, needs, host_tasks and memory_file")
        if not uml and (r["host_tasks"], r["memory_file"], r["gvisor"]) != (None, None, None):
            out.append(f"{m}: host_tasks, memory_file and gvisor are for a UML mode")
        if bool(r["virtio"]) != (not uml and m != "host"):
            out.append(f"{m}: virtio is for a VM guest, and a guest has one")
    if man["linking"] == "static" and not req["static_release_compliant"]:
        out.append("linking is static, static_release_compliant is false")
    return out


def kconfig(path):
    with open(path, encoding="utf-8") as f:
        pairs = (line.strip().split("=", 1) for line in f if line.startswith("CONFIG_") and "=" in line)
        return {k: v.strip('"') for k, v in pairs}


def against_assets(d, man):
    """The faults of the manifest against the assets of its target in D."""
    out, req = [], man["boot_requirements"]
    roles = {f["role"]: f for f in man["files"]}
    path = os.path.join(d, roles["kconfig"]["asset"]) if "kconfig" in roles else ""
    if os.path.isfile(path):
        conf = kconfig(path)
        want = modes_of(man["arch"], conf, "package" in roles)
        if [r["mode"] for r in req["modes"]] != want:
            out.append(f"the modes are not those of the .config ({' '.join(want)})")
        out += [f"{r['mode']}: virtio is not that of the .config" for r in req["modes"] if r["virtio"] and r["virtio"] != virtio_of(conf)]
    path = os.path.join(d, roles["kernel"]["asset"])
    if os.path.isfile(path) and man["linking"] == "static":
        with open(path, "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != roles["kernel"]["sha256"]:
                return out + [f"{roles['kernel']['asset']} has another SHA-256"]
        why = not_static(path)
        if why and req["static_release_compliant"]:
            out.append(f"{roles['kernel']['asset']} is not static: {why}")
        for r in req["modes"]:
            if r["cpu_flags"] != cpu_flags(r["mode"], path, None):
                out.append(f"{r['mode']}: cpu_flags are not those of the program")
    return out


def verify(d):
    """(manifests with the field, faults) of the release in D."""
    with_field, without, out = [], [], []
    for name in sorted(n for n in os.listdir(d) if n.endswith("-artifact.json")):
        with open(os.path.join(d, name), encoding="utf-8") as f:
            man = json.load(f)
        kernel = "kind" not in man and "version" not in man and man.get("arch") != "lkl"
        if "boot_requirements" not in man:
            without += [name] if kernel else []
            continue
        with_field.append(name)
        bad = faults(man)
        out += [f"{name}: {x}" for x in bad or against_assets(d, man)]
    if with_field:
        out += [f"{name}: no boot_requirements" for name in without]
    return with_field, out


def main(argv):
    if len(argv) != 3 or argv[1] != "--verify":
        print("usage: bootreq.py --verify DIR", file=sys.stderr)
        sys.exit(64)
    try:
        found, bad = verify(argv[2])
    except (OSError, ValueError, KeyError, TypeError, Fault) as e:
        print(f"bootreq.py: {type(e).__name__}: {e}", file=sys.stderr)
        sys.exit(1)
    for line in bad:
        print(f"bootreq.py: {line}", file=sys.stderr)
    print(f"bootreq.py: {len(found)} kernel manifests with boot_requirements"
          f"{'' if found else ' (a release before T-085 has none)'}, {len(bad)} faults")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main(sys.argv)
