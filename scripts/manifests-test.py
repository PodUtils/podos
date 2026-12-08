#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Table tests of the release manifests: images/artifact.py (image
manifests) and kernels/sets.py (EROFS decoders, IKCONFIG, set
descriptors, set digest, --verify). No third-party
module; scripts/check.sh runs it (check manifests).

    python3 -I scripts/manifests-test.py

Exit codes: 0 each case passed, 1 a case failed.
"""

import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import struct
import sys
import tarfile
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(name, rel):
    spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


IMG = load("iart", "images/artifact.py")
SETS = load("sets", "kernels/sets.py")
KCONF = {name: opt for name, opt in SETS.EROFS_DECODERS}
failed = []


def case(name, got, want):
    if got != want:
        failed.append(name)
        print(f"FAIL {name}: got {got!r}, want {want!r}")


def raises(name, exc, fn, *args):
    try:
        fn(*args)
    except exc:
        return
    failed.append(name)
    print(f"FAIL {name}: no {exc.__name__}")


def superblock(incompat, algs, magic=0xE0F5E1E2):
    sb = bytearray(1024 + 128)
    struct.pack_into("<I", sb, 1024, magic)
    struct.pack_into("<I", sb, 1024 + 80, incompat)
    struct.pack_into("<H", sb, 1024 + 84, algs)
    return bytes(sb)


def test_erofs():
    # (incompat, available_compr_algs or lz4_max_distance, algorithms)
    table = [(0x0, 0x0, []), (0x1, 0xFFFF, ["lz4"]), (0x3, 0x1, ["lz4"]), (0x3, 0x2, ["lzma"]),
             (0x3, 0x4, ["deflate"]), (0x3, 0x8, ["zstd"]), (0x3, 0x9, ["lz4", "zstd"]), (0x7B, 0x8, ["zstd"])]
    for inc, algs, want in table:
        case(f"erofs incompat=0x{inc:x} algs=0x{algs:x}", IMG.erofs_algorithms(superblock(inc, algs)), want)
    raises("erofs bad magic", IMG.Fault, IMG.erofs_algorithms, superblock(0, 0, magic=0x12345678))
    raises("erofs short", IMG.Fault, IMG.erofs_algorithms, b"\0" * 1100)
    raises("erofs unknown algorithm", IMG.Fault, IMG.erofs_algorithms, superblock(0x3, 0x10))


def test_kconfig():
    y = "y"
    table = [({}, None), ({"CONFIG_EROFS_FS": "m", "CONFIG_EROFS_FS_ZIP": y}, None),
             ({"CONFIG_EROFS_FS": y}, []),
             ({"CONFIG_EROFS_FS": y, "CONFIG_EROFS_FS_ZIP": y}, ["lz4"]),
             ({"CONFIG_EROFS_FS": y, "CONFIG_EROFS_FS_ZIP": y, "CONFIG_EROFS_FS_ZIP_LZMA": y}, ["lz4", "lzma"]),
             ({"CONFIG_EROFS_FS": y, "CONFIG_EROFS_FS_ZIP": y, "CONFIG_EROFS_FS_ZIP_LZMA": y,
               "CONFIG_EROFS_FS_ZIP_ZSTD": y, "CONFIG_EROFS_FS_ZIP_DEFLATE": y}, ["lz4", "lzma", "deflate", "zstd"])]
    for conf, want in table:
        case(f"decoders {sorted(conf.items())}", SETS.erofs_decoders(conf), want)
    for conf, want in [({}, "none"), ({"CONFIG_IKCONFIG": "m"}, "module"), ({"CONFIG_IKCONFIG": y}, "embedded"),
                       ({"CONFIG_IKCONFIG": y, "CONFIG_IKCONFIG_PROC": y}, "proc")]:
        case(f"ikconfig {conf}", SETS.ikconfig(conf), want)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def put(d, name, data):
    with open(os.path.join(d, name), "wb") as f:
        f.write(data)


def oci_tar(digest):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as t:
        for n, data in (("./oci-layout", b'{"imageLayoutVersion":"1.0.0"}'),
                        ("./index.json", json.dumps({"manifests": [{"digest": digest}]}).encode())):
            info = tarfile.TarInfo(n)
            info.size = len(data)
            t.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def image_dir(d, image, arch, alg_sb, rungs, mounts=()):
    iid = f"{image}-{arch}"
    dg = "sha256:" + sha(iid.encode())
    put(d, f"{iid}.oci.tar", oci_tar(dg))
    put(d, f"{iid}.erofs", alg_sb + b"rest")
    put(d, f"{iid}.ext4.zst", b"ext4 " + iid.encode())
    put(d, f"{iid}.packages.txt", b"bash 5.2\n")
    put(d, f"{iid}.BUILDINFO.txt", f"image {iid}\nOCI manifest {dg}\n".encode())
    for r in rungs:
        put(d, f"{iid}-{r}.json", b'{"rung":"%s"}\n' % r.encode())
    for k in mounts:
        put(d, f"{iid}-erofs-{k}.txt", b"erofs check: pass\n")


def kernel(d, target, decoders, boot="bzImage"):
    """A kernel manifest in the old format, with a TARGET-config asset."""
    data = f"kernel {target}".encode()
    put(d, f"{target}-{boot}", data)
    opts = dict(KCONF)
    conf = "CONFIG_IKCONFIG=y\nCONFIG_IKCONFIG_PROC=y\n"
    if decoders is not None:
        conf += "CONFIG_EROFS_FS=y\n" + "".join(f"{opts[x]}=y\n" for x in decoders)
    put(d, f"{target}-config", conf.encode())
    doc = {"schema": "podos-artifact-1", "target": target, "release": "7.3.7-podos", "arch": "x86",
           "linking": "none", "vcpus_max": 8,
           "files": [{"role": "kernel", "asset": f"{target}-{boot}", "size": len(data), "sha256": sha(data)},
                     {"role": "kconfig", "asset": f"{target}-config", "size": len(conf), "sha256": sha(conf.encode())}]}
    put(d, f"{target}-artifact.json", json.dumps(doc).encode())


def sums(d):
    lines = [f"{sha(open(os.path.join(d, n), 'rb').read())}  {n}\n" for n in sorted(os.listdir(d)) if n != "SHA256SUMS"]
    put(d, "SHA256SUMS", "".join(lines).encode())


def fixture(d, alg_sb, mounts=("uml", "uml-smp", "uml-smp-bbr3"), uml_decoders=("lz4", "lzma")):
    image_dir(d, "agent-box", "amd64", alg_sb, ["container", "tcg", "uml"], mounts)
    image_dir(d, "host", "amd64", alg_sb, ["container", "kvm", "tcg", "uml"])
    for t in ("native-x86_64", "pvm-guest"):
        kernel(d, t, ["lz4", "lzma", "zstd"])
    for t in ("uml", "uml-smp", "uml-smp-bbr3"):
        kernel(d, t, list(uml_decoders), boot="linux")
    IMG.run(d, "podos-test", "ghcr.io/podutils/podos")


def statuses(doc):
    return sorted((t["profile"], t["rung"], t["kernel"], t["format"], t["status"]) for t in doc["tuples"])


def test_image_and_sets():
    lz4 = superblock(0x1, 0xFFFF)
    with tempfile.TemporaryDirectory() as d:
        fixture(d, lz4)
        man = json.load(open(os.path.join(d, "agent-box-amd64-artifact.json")))
        case("image trust", man["trust"], "untrusted_sandbox")
        case("image rungs", man["rungs"], ["container", "tcg", "uml", "erofs-uml", "erofs-uml-smp", "erofs-uml-smp-bbr3"])
        case("image oci", man["oci"], {"manifest_digest": "sha256:" + sha(b"agent-box-amd64"),
                                       "reference": "ghcr.io/podutils/podos/agent-box:debian13-amd64"})
        case("image roles", [f["role"] for f in man["files"]][:5],
             ["oci_archive", "erofs", "ext4_zst", "packages", "buildinfo"])
        case("host trust", json.load(open(os.path.join(d, "host-amd64-artifact.json")))["trust"], "trusted_host")
        doc = SETS.build(d, "podos-test", "amd64")
        got = statuses(doc)
        want = sorted([
            ("agent-box", "kvm", "native-x86_64", "ext4.zst", "unqualified"),
            ("agent-box", "tcg", "native-x86_64", "ext4.zst", "qualified"),
            ("agent-box", "uml", "uml", "ext4.zst", "qualified"),
            ("agent-box", "uml", "uml", "erofs", "qualified"),
            ("agent-box", "uml", "uml-smp", "erofs", "qualified"),
            ("agent-box", "uml", "uml-smp-bbr3", "erofs", "qualified"),
            ("agent-box", "pvm", "pvm-guest", "erofs", "unqualified"),
            ("host", "kvm", "native-x86_64", "ext4.zst", "qualified"),
            ("host", "tcg", "native-x86_64", "ext4.zst", "qualified"),
            ("host", "uml", "uml", "ext4.zst", "qualified"),
            ("host", "uml", "uml", "erofs", "unqualified"),
            ("host", "uml", "uml-smp", "erofs", "unqualified"),
            ("host", "uml", "uml-smp-bbr3", "erofs", "unqualified"),
            ("host", "pvm", "pvm-guest", "erofs", "unqualified")])
        case("set tuples", got, want)
        case("set members", [f["asset"] for f in doc["files"]],
             ["agent-box-amd64.erofs", "agent-box-amd64.ext4.zst", "host-amd64.ext4.zst", "native-x86_64-bzImage",
              "uml-linux", "uml-smp-bbr3-linux", "uml-smp-linux"])
        case("kernels table", doc["kernels"]["uml-smp-linux"],
             {"target": "uml-smp", "erofs_decoders": ["lz4", "lzma"], "ikconfig": "proc"})
        case("kernel manifests keep the old fields",
             sorted(json.load(open(os.path.join(d, "uml-artifact.json")))),
             ["arch", "files", "linking", "release", "schema", "target", "vcpus_max"])
        case("set none for arm64", SETS.build(d, "podos-test", "arm64"), None)
        case("set digest is stable", SETS.build(d, "podos-test", "amd64")["set_digest"], doc["set_digest"])
        # Each change of a member changes the digest; the order does not.
        base = doc["files"]
        variants = {
            "one sum": [dict(f, sha256="0" * 64) if i == 0 else f for i, f in enumerate(base)],
            "one asset name": [dict(f, asset="x-" + f["asset"]) if i == 0 else f for i, f in enumerate(base)],
            "one member less": base[1:],
            "a format (ext4.zst for erofs)": [dict(f, asset=f["asset"].replace(".erofs", ".oci.tar")) for f in base],
        }
        for name, files in variants.items():
            case(f"digest changes: {name}", SETS.digest(files) != doc["set_digest"], True)
        case("digest ignores order and size", SETS.digest([dict(f, size=0) for f in reversed(base)]), doc["set_digest"])
        case("digest vector", SETS.digest([{"asset": "a", "sha256": "1" * 64}]),
             sha(b'[{"asset":"a","sha256":"' + b"1" * 64 + b'"}]'))
        raises("digest twice", SETS.Fault, SETS.digest, base + base[:1])
        # A missing rung line makes the tuple unqualified and the digest new.
        os.remove(os.path.join(d, "agent-box-amd64-tcg.json"))
        IMG.run(d, "podos-test", "")
        doc2 = SETS.build(d, "podos-test", "amd64")
        case("rung gone: unqualified", ("agent-box", "tcg", "native-x86_64", "ext4.zst", "unqualified") in statuses(doc2),
             True)
        case("rung gone: no ghcr reference", "reference" in json.load(open(os.path.join(d, "host-amd64-artifact.json")))["oci"],
             False)
        SETS.write(d, "podos-test")
        sums(d)
        n, sets, faults = SETS.verify(d)
        case("verify passes", (sets, faults), (1, []))
        test_verify_faults(d)
    test_incompatible(lz4)


def test_verify_faults(d):
    with open(os.path.join(d, "SHA256SUMS"), encoding="utf-8") as f:
        good = f.read()
    # A changed sum in SHA256SUMS of a member of a manifest.
    put(d, "SHA256SUMS", good.replace(sha(b"ext4 agent-box-amd64"), "f" * 64).encode())
    case("verify: a changed sum fails", len(SETS.verify(d)[2]) > 0, True)
    # A set whose digest does not recompute (SHA256SUMS made again).
    p = os.path.join(d, "set-amd64-artifact.json")
    doc = json.load(open(p))
    bad = copy.deepcopy(doc)
    bad["set_digest"] = "0" * 64
    put(d, "set-amd64-artifact.json", json.dumps(bad).encode())
    sums(d)
    case("verify: a wrong set digest fails", any("set digest" in x for x in SETS.verify(d)[2]), True)
    bad = copy.deepcopy(doc)
    bad["kernels"]["uml-linux"]["erofs_decoders"] = ["lz4", "lzma", "zstd"]
    put(d, "set-amd64-artifact.json", json.dumps(bad).encode())
    sums(d)
    case("verify: a changed kernels table fails", any("kernels table" in x for x in SETS.verify(d)[2]), True)
    put(d, "set-amd64-artifact.json", json.dumps(doc).encode())
    put(d, "SHA256SUMS", good.encode())


def test_incompatible(lz4):
    zstd = superblock(0x3, 0x8)
    with tempfile.TemporaryDirectory() as d:
        # A Zstd image, kernels without the Zstd decoder, no erofs rung line.
        fixture(d, zstd, mounts=())
        doc = SETS.build(d, "podos-test", "amd64")
        t = [x for x in doc["tuples"] if x["profile"] == "agent-box" and x["kernel"] == "uml" and x["format"] == "erofs"][0]
        case("incompatible status", (t["status"], t["erofs"]["missing"]), ("incompatible", ["zstd"]))
        p = [x for x in doc["tuples"] if x["kernel"] == "pvm-guest"][0]
        case("pvm-guest decodes zstd", (p["status"], p["erofs"]["compatible"]), ("unqualified", True))
        case("incompatible not a member", "agent-box-amd64.erofs" in [f["asset"] for f in doc["files"]], False)
    with tempfile.TemporaryDirectory() as d:
        # The same pair with its rung line: the record contradicts itself.
        fixture(d, zstd)
        with contextlib.redirect_stderr(io.StringIO()):
            raises("incompatible with a rung line", SETS.Incompatible, SETS.build, d, "podos-test", "amd64")
    with tempfile.TemporaryDirectory() as d:
        fixture(d, lz4, mounts=(), uml_decoders=())
        doc = SETS.build(d, "podos-test", "amd64")
        t = [x for x in doc["tuples"] if x["kernel"] == "uml-smp" and x["profile"] == "host"][0]
        case("no LZ4 decoder", (t["status"], t["erofs"]["missing"]), ("incompatible", ["lz4"]))


def main():
    test_erofs()
    test_kconfig()
    with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()) as out:
        test_image_and_sets()
    print("".join(x for x in out.getvalue().splitlines(True) if x.startswith("FAIL")), end="")
    if failed:
        print(f"manifests-test: {len(failed)} cases failed")
        sys.exit(1)
    print("manifests-test: pass")


if __name__ == "__main__":
    main()
