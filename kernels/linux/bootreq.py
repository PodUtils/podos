#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The rules of a kernel manifest (podos-artifact-2) and its
boot_requirements (T-085): what the kernel needs of its host, and what its
boot check proved.

    bootreq.py --verify DIR
    bootreq.py --boot DIR MODE CONSOLE

artifact.py calls derive(). Each value comes from the build: the .config, the
compiler flags of the tree, the boot image and the record of the boot checks
(boot/record.sh). A value that the build does not prove stops the build.
kernels/linux/kernel-manifest.schema.json gives the shape, and faults() the
rules between the fields. --verify checks each manifest of a release in DIR
(*-artifact.json): its schema and kind, and for a kernel also TARGET-config
and the kernel asset when DIR holds them.
--boot adds a boot that another job did after the build: pvm-nested.sh boots
pvm-guest under pvm-host. DIR is the output of build.sh for the target, and
CONSOLE holds the SHA-256 of the kernel that booted (the line "guest-image"),
its line with the number of CPUs and PODOS-BOOT-OK (T-159).
Exit codes: 0 no fault, 1 a fault, 64 usage.
"""

import hashlib
import json
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMA = os.path.join(HERE, "kernel-manifest.schema.json")
UML_MODES = ("uml-ptrace", "uml-seccomp", "uml-inproc")
# The grade is a rule for the mode, not for a target: PVM-SECURITY.md for
# pvm-guest, "Trust" in kernels/README.md for UML.
GRADES = {"host": "none", "kvm-guest": "untrusted", "tcg-guest": "untrusted", "pvm-guest": "trusted",
          "uml-ptrace": "trusted", "uml-seccomp": "trusted", "uml-inproc": "trusted"}
CMDLINE = {"uml-ptrace": ["seccomp=off"], "uml-seccomp": ["seccomp=on"]}
VM_NEEDS = {"kvm-guest": ["kvm"], "pvm-guest": ["kvm-pvm"]}
# The line of the kernel log that names the mode (patch linux-7.4/0005).
LOG_LINES = {"uml-ptrace": "UML userspace mode: ptrace, ncpus {ncpus}",
             "uml-seccomp": "UML userspace mode: seccomp, ncpus {ncpus}",
             "uml-inproc": "UML userspace mode: in the kernel's process, ncpus {ncpus}"}
TRUST_NOTES = {
    "uml-ptrace": "Run it inside an outer sandbox when the image or its code is not trusted.",
    "uml-seccomp": (
        "seccomp=on requires one trust domain: trust the image and all code and users in the guest. "
        "Each guest user must be trusted as guest root. Do not share the guest between tenants. "
        "For untrusted code use the one-CPU uml target in ptrace mode inside an outer sandbox, or use a VM."),
    "uml-inproc": (
        "Guest programs and the guest kernel share one address space: each program in the guest can read and "
        "write the guest kernel and each other program. It acts with the rights of the host user that runs the "
        "kernel. One trust domain: one person, one agent or one job. Run it as a user with no other rights. "
        "The guest has no address space randomization."),
}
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
    flags = sorted({m.split("=", 1)[1].strip('\\"') for m in march})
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
        # The targets with SMP carry the patches of seccomp mode. uml accepts
        # seccomp=on too, but loses a stub at a SIGBUS (T-160): no mode of it.
        return ["uml-inproc"] if on("UML_INPROC") else ["uml-ptrace"] + ["uml-seccomp"] * on("SMP")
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


def vcpus(conf):
    return int(conf.get("CONFIG_NR_CPUS", "1")) if conf.get("CONFIG_SMP") == "y" else 1


def derive(man, conf, image, built, march):
    """boot_requirements of the manifest MAN. IMAGE is the boot image of the
    release, BUILT the one of the build tree, which the boot check booted;
    march is the CPU words of the compiler."""
    karch = man["arch"]
    rec = read_record(built["record"])
    if rec["image"] != built["sha256"]:
        raise Fault("the boot record is not of this kernel: run the boot step again")
    modes = modes_of(karch, conf, any(f["role"] == "package" for f in man["files"]))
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
            "trust_note": TRUST_NOTES.get(mode),
            "ncpus_max": 1 if mode == "uml-ptrace" else vcpus(conf),
            "ncpus_verified": sorted(rec["boots"].get(mode, ())),
            "cmdline": CMDLINE.get(mode, []),
            "log_line": LOG_LINES.get(mode),
            "needs": rec["needs"].get(mode, []) if uml else VM_NEEDS.get(mode, []),
            "cpu_flags": built["host_flags"] if mode == "host" else cpu_flags(mode, image),
            "gvisor": rec["gvisor"].get(mode),
            "host_tasks": {"uml-inproc": "process-cpu"}.get(mode, "process") if uml else None,
            "memory_file": "memfd" if uml else None,
            "virtio": [] if uml or mode == "host" else virtio_of(conf),
        })
    if man["linking"] == "static":
        why = not_static(image)
        if why:
            raise Fault(f"{os.path.basename(image)} is not static: {why}")
    # A kernel image has no program, and build.sh checks each program of a
    # package (check-static.sh): the build is here only when all are static.
    return {"cpu_isa_level": isa_level(karch, conf, march), "static_release_compliant": True, "modes": rows}


def cpu_flags(mode, image):
    if mode not in UML_MODES:
        return []
    with open(image, "rb") as f:
        has = WRFSBASE.search(f.read()) is not None
    if has != (mode == "uml-inproc"):
        raise Fault(f"{mode}: the program has {'a' if has else 'no'} wrfsbase instruction: see cpu_flags()")
    return ["fsgsbase", "xsave"] if has else []


def shape(value, schema, root, at="the manifest"):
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
    """The faults of the manifest MAN of a kernel or a library."""
    with open(SCHEMA, encoding="utf-8") as f:
        root = json.load(f)
    out = shape(man, root, root)
    if out:
        return out
    if len({f["asset"] for f in man["files"]}) != len(man["files"]):
        out.append("a file occurs twice")
    kernel = man["kind"] == "kernel"
    if kernel != ("boot_requirements" in man) or kernel != (man["arch"] != "lkl"):
        return out + ["a kernel has boot_requirements, a library (LKL) has none"]
    roles = [f["role"] for f in man["files"]]
    if roles.count("kernel" if kernel else "library") != 1:
        out.append("the manifest has not one kernel or library file")
    if not kernel:
        return out
    if man["linking"] != ("static" if man["arch"] == "um" else "none"):
        out.append("a UML kernel is a static program, another kernel is an image")
    req = man["boot_requirements"]
    level = {"x86": "x86-64-", "um": "x86-64-", "arm64": "armv8-", "riscv": "rv64", "loongarch": "loongarch",
             "powerpc": "power", "s390": "z"}[man["arch"]]
    if not req["cpu_isa_level"].startswith(level):
        out.append(f"the level {req['cpu_isa_level']} is not one of the arch {man['arch']}")
    rows = req["modes"]
    if len({r["mode"] for r in rows}) != len(rows):
        out.append("a mode occurs twice")
    if len({r["ncpus_max"] for r in rows if r["mode"] != "uml-ptrace"}) > 1:
        out.append("ncpus_max differs between the modes")
    for r in rows:
        m, uml, n = r["mode"], r["mode"] in UML_MODES, r["ncpus_verified"]
        if uml != (man["arch"] == "um"):
            out.append(f"{m} is not a mode of the arch {man['arch']}")
        for key, table in (("isolation_grade", GRADES), ("trust_note", TRUST_NOTES), ("log_line", LOG_LINES)):
            if r[key] != table.get(m):
                out.append(f"{m} has another {key}")
        if m == "uml-ptrace" and r["ncpus_max"] != 1:
            out.append(f"{m}: ncpus_max is not 1")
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
    if not req["static_release_compliant"]:
        out.append("static_release_compliant is false: podos ships static programs only")
    return out


def kconfig(path):
    with open(path, encoding="utf-8") as f:
        pairs = (line.strip().split("=", 1) for line in f if line.startswith("CONFIG_") and "=" in line)
        return {k: v.strip('"') for k, v in pairs}


def against_assets(d, man):
    """The faults of the manifest against the assets of its target in D."""
    if man["kind"] != "kernel":
        return []
    out, rows = [], man["boot_requirements"]["modes"]
    roles = {f["role"]: f for f in man["files"]}
    path = os.path.join(d, roles["kconfig"]["asset"]) if "kconfig" in roles else ""
    if os.path.isfile(path):
        conf = kconfig(path)
        want = modes_of(man["arch"], conf, "package" in roles)
        if [r["mode"] for r in rows] != want:
            out.append(f"the modes are not those of the .config ({' '.join(want)})")
        for r in rows:
            if r["virtio"] and r["virtio"] != virtio_of(conf):
                out.append(f"{r['mode']}: virtio is not that of the .config")
            if r["mode"] != "uml-ptrace" and r["ncpus_max"] != vcpus(conf):
                out.append(f"{r['mode']}: ncpus_max is not that of the .config")
    path = os.path.join(d, roles["kernel"]["asset"])
    if os.path.isfile(path) and man["linking"] == "static":
        with open(path, "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != roles["kernel"]["sha256"]:
                return out + [f"{roles['kernel']['asset']} has another SHA-256"]
        why = not_static(path)
        if why:
            out.append(f"{roles['kernel']['asset']} is not static: {why}")
        out += [f"{r['mode']}: cpu_flags are not those of the program" for r in rows if r["cpu_flags"] != cpu_flags(r["mode"], path)]
    return out


def verify(d):
    """(manifests of a kernel or a library, faults) of the release in D."""
    found, out = [], []
    for name in sorted(n for n in os.listdir(d) if n.endswith("-artifact.json")):
        with open(os.path.join(d, name), encoding="utf-8") as f:
            man = json.load(f)
        if man.get("schema") != "podos-artifact-2":
            out.append(f"{name}: the schema is {man.get('schema')}, not podos-artifact-2: check an old release with the tree of its tag")
        elif man.get("kind") in ("kernel", "library"):
            found.append(name)
            out += [f"{name}: {x}" for x in faults(man) or against_assets(d, man)]
        elif "kind" not in man:
            out.append(f"{name}: no kind")
    return found, out


def add_boot(d, mode, console):
    """Add the boot in MODE that CONSOLE shows to DIR/artifact.json and to its
    line of DIR/SHA256SUMS. Returns the number of CPUs."""
    path = os.path.join(d, "artifact.json")
    with open(path, encoding="utf-8") as f:
        man = json.load(f)
    with open(console, encoding="utf-8", errors="replace") as f:
        log = f.read()
    # The host has such lines before it names the guest.
    m = re.search(r"guest-image ([0-9a-f]{64})\s(.*)", log, re.S)
    if not m or m[1] != {f["role"]: f["sha256"] for f in man["files"]}["kernel"]:
        raise Fault(f"{console} is not of the kernel of {path}")
    cpus = re.search(r"smp: Brought up \d+ nodes?, (\d+) CPUs?\s", m[2])
    if not cpus or "PODOS-BOOT-OK" not in m[2]:
        raise Fault(f"{console} shows no boot that passed")
    row = [r for r in man["boot_requirements"]["modes"] if r["mode"] == mode]
    if not row:
        raise Fault(f"{path} has no mode {mode}")
    row[0]["ncpus_verified"] = sorted({*row[0]["ncpus_verified"], int(cpus[1])})
    bad = faults(man)
    if bad:
        raise Fault("; ".join(bad))
    text = json.dumps(man, indent=1, sort_keys=True) + "\n"
    sums = os.path.join(d, "SHA256SUMS")
    with open(sums, encoding="ascii") as f:
        lines = [x for x in f.read().splitlines() if x.split(None, 1)[1].lstrip("*") != "artifact.json"]
    lines.append(f"{hashlib.sha256(text.encode()).hexdigest()}  artifact.json")
    for name, data in ((path, text), (sums, "\n".join(sorted(lines, key=lambda x: x.split(None, 1)[1])) + "\n")):
        with open(name + ".tmp", "w", encoding="utf-8", newline="\n") as f:
            f.write(data)
        os.replace(name + ".tmp", name)
    return int(cpus[1])


def main(argv):
    if not (len(argv) == 3 and argv[1] == "--verify") and not (len(argv) == 5 and argv[1] == "--boot"):
        print("usage: bootreq.py --verify DIR | --boot DIR MODE CONSOLE", file=sys.stderr)
        sys.exit(64)
    try:
        if argv[1] == "--boot":
            print(f"bootreq.py: boot {argv[3]} {add_boot(*argv[2:])}")
            return
        found, bad = verify(argv[2])
    except (OSError, ValueError, KeyError, TypeError, Fault) as e:
        print(f"bootreq.py: {type(e).__name__}: {e}", file=sys.stderr)
        sys.exit(1)
    for line in bad:
        print(f"bootreq.py: {line}", file=sys.stderr)
    print(f"bootreq.py: {len(found)} manifests of a kernel or a library, {len(bad)} faults")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main(sys.argv)
