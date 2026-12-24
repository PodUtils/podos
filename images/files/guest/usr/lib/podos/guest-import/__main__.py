# SPDX-License-Identifier: 0BSD
import errno
import fcntl
import hashlib
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from archive import Fault, copy
from integration import integration, system
from sources import Registry, layers
from tree import Tree, add


def progress(line):
    print(line, file=sys.stderr, flush=True)


def erofs(path, label, aufs, work):
    dest = work / (label+".erofs")
    with path.open("rb") as src:
        signature = hashlib.file_digest(src, "sha256").hexdigest()
    args = ["mkfs.erofs","--quiet","--workers=1","--tar=f","--mkfs-time","-T0","-zlz4",
            "-U",str(uuid.UUID(signature[:32])), "-L",label]
    if aufs:
        args.append("--aufs")
    rc = subprocess.run([*args,dest,path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if rc.returncode:
        raise Fault("erofs","Cannot build the EROFS volume. Check disk space and the EROFS tools.")
    path.unlink()
    return dest


def send(path):
    out = sys.stdout.buffer
    size = path.stat().st_size
    out.write(f"{size}\n".encode())
    with path.open("rb") as src:
        sha = copy(src,out,size)
    out.flush()
    path.unlink()
    return dict(bytes=size,sha256=sha)


def make(ref, work):
    progress("Read the Linux source.")
    if ref == "-":
        source = work / "stdin"
        with source.open("wb") as f:
            copy(sys.stdin.buffer, f)
    elif os.path.isabs(ref):
        source = Path(ref)
        if not source.is_file() and not source.is_dir():
            raise Fault("source","Select a regular archive or an OCI layout directory.")
    else:
        source = Registry(ref)
    db = sqlite3.connect(work/"index")
    db.execute("pragma temp_store=FILE")
    db.execute("pragma cache_size=-4096")
    try:
        parts = layers(source, work, db)
        tree = Tree(db)
        images = []
        aggregate = hashlib.sha256()
        # The SDK accepts 16 disks. Root, data and integration use three.
        cut = max(0, len(parts) - 13)
        for index,(part,oci) in enumerate(parts):
            progress(f"Read layer {index+1} of {len(parts)}.")
            with part.open("rb") as src:
                aggregate.update(hashlib.file_digest(src,"sha256").digest())
            tree.layer(part,oci)
            if index < cut:
                continue
            label = f"{len(images)+1:02}"
            tar = work/"layer.tar"
            tree.write(tar, index==cut, "usr/lib/kw-layer/id-"+label,aggregate.hexdigest())
            images.append(erofs(tar,"kwlayer-"+label,oci,work))
        info = system(tree)
        # Include all lower volumes in the identity the data disk records.
        top = work/"top.tar"
        integration(tree,top,info,aggregate.hexdigest())
        top = erofs(top,"kwlayer-99",False,work)
        base = work/"base.tar"
        with tarfile.open(base,"w") as t:
            add(t,"usr/lib/kw-distro",info["id"].encode()+b"\n")
            add(t,"usr/lib/kw-image",aggregate.hexdigest().encode()+b"\n")
        base = erofs(base,"kwroot",False,work)
        progress("Send the verified volumes.")
        return dict(ok=True,**info,layers=[send(p) for p in [base,*images,top]])
    finally:
        db.close()


def run(ref, root):
    root.mkdir(mode=0o700,exist_ok=True)
    with (root/"lock").open("a") as lock:
        try:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            raise Fault("busy","Another import is in progress.") from None
        # A killed maker can leave its private staging directory on the data disk.
        work = root/"pending"
        if work.exists():
            shutil.rmtree(work)
        work.mkdir(mode=0o700)
        os.environ["TMPDIR"] = str(work)
        try:
            return make(ref,work)
        finally:
            shutil.rmtree(work)


def main():
    try:
        if len(sys.argv)!=2:
            raise Fault("usage","Use guest import SOURCE.")
        result = run(sys.argv[1],Path("/data/podos-import"))
    except Fault as e:
        result = dict(ok=False,code=e.code,detail=str(e))
    except FileNotFoundError:
        result = dict(ok=False,code="missing",detail="A required source file or image tool is missing.")
    except (OSError,sqlite3.Error) as e:
        full = getattr(e,"errno",0)==errno.ENOSPC or getattr(e,"sqlite_errorcode",0)==sqlite3.SQLITE_FULL
        result = dict(ok=False,code="space" if full else "io",
                      detail="The data disk is full." if full else "Cannot read or write the import data.")
    except (KeyError,ValueError,TypeError,AttributeError,IndexError,tarfile.TarError,RecursionError,OverflowError):
        result = dict(ok=False,code="archive",detail="The archive or image metadata is invalid.")
    progress(json.dumps(result,separators=(",",":")))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
