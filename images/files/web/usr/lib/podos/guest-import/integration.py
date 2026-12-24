# SPDX-License-Identifier: 0BSD
import io
import os
import re
import shlex
import tarfile
from pathlib import Path
from archive import Fault, META, invalid
from tree import add

HERE = Path(__file__).resolve().parent
BUSY = "/run/kw-lower/bin/busybox"


def system(tree):
    # Inspect the target in the archive namespace. Never run imported code here.
    path = b"bin/sh"
    for _ in range(5):
        data = tree.read(path, 512, prefix=True)
        row = tree.lookup(path)
        if not data or not row[0].mode & 0o111:
            invalid("The image needs an executable /bin/sh.")
        if data.startswith(b"#!"):
            fields = data[2:].split(b"\n",1)[0].split()
            if not fields or not fields[0].startswith(b"/"):
                invalid("The shell script has no absolute interpreter.")
            path = fields[0][1:]
            continue
        if data[:4] != b"\x7fELF" or len(data) < 64:
            invalid("The shell is not a Linux executable.")
        if data[4:7] != b"\x02\x01\x01" or data[18:20] != b"\xb7\x00":
            raise Fault("architecture", "The image has no arm64 Linux system.")
        break
    else:
        invalid("The shell has too many script interpreters.")
    release = tree.read(b"etc/os-release", META) or tree.read(b"usr/lib/os-release", META) or b""
    fields = {}
    for line in release.decode("utf-8","replace").splitlines():
        key, sep, val = line.partition("=")
        if sep and key in ("ID","VERSION_ID","PRETTY_NAME","NAME"):
            words = shlex.split(val, comments=True)
            if len(words)==1:
                fields[key] = words[0]
    ident = re.sub("[^a-z0-9]", "", fields.get("ID","linux").lower())[:40] or "linux"
    title = fields.get("PRETTY_NAME") or fields.get("NAME") or "Imported Linux"
    version = re.sub("[^a-zA-Z0-9._-]", "-", fields.get("VERSION_ID","own"))[:64] or "own"
    return dict(id=ident, version=version, title="".join(c for c in title if c.isprintable())[:160], arch="arm64")


def accounts(tree, tar):
    passwd = tree.read(b"etc/passwd", META) or b"root:x:0:0:root:/root:/bin/sh\n"
    group = tree.read(b"etc/group", META) or b"root:x:0:\n"
    rows = [row.split(b":") for row in passwd.splitlines()]
    names = {r[0] for r in rows}
    login = b"user"
    for row in rows:
        if len(row)==7 and row[2]==b"1000":
            login = row[0]
            if not re.fullmatch(rb"[a-zA-Z_][a-zA-Z0-9_.-]*", login):
                invalid("The login account has an unsupported name.")
            return login.decode()
    if login in names:
        invalid("The user account already has a different user ID.")
    groups = [row.split(b":") for row in group.splitlines()]
    if not any(len(g)==4 and g[2]==b"1000" for g in groups):
        if any(g[0]==login for g in groups):
            invalid("The user group already has a different group ID.")
        add(tar,"etc/group",group.rstrip(b"\n")+b"\nuser:x:1000:\n")
    add(tar,"etc/passwd",passwd.rstrip(b"\n")+b"\nuser:x:1000:1000:Linux user:/home/user:"+(b"/bin/bash" if tree.lookup(b"bin/bash") or tree.lookup(b"usr/bin/bash") else b"/bin/sh")+b"\n")
    add(tar,"home/user",mode=0o750,uid=1000,gid=1000,kind=b"5")
    return "user"


def unit(tar, name, text):
    base = "etc/systemd/system/"
    add(tar,base+name,text.encode())
    add(tar,base+"multi-user.target.wants/"+name,kind=b"2",target="../"+name)


def starts(tree, line):
    # A line of /etc/inittab for a login, or for a program that the image does
    # not have: a base image names /sbin/openrc and comes without it.
    fields = line.split(b":",3)
    if line.lstrip().startswith(b"#") or len(fields) != 4:
        return True
    words = fields[3].strip().lstrip(b"-").split()
    return b"getty" not in line and not (words and words[0].startswith(b"/") and tree.lookup(words[0][1:]) is None)


def integration(tree, path, info, identity):
    with tarfile.open(path, "w") as tar:
        for directory in ("dev","proc","sys","run","tmp","data"):
            add(tar, directory, mode=0o1777 if directory=="tmp" else 0o755,kind=b"5")
        add(tar, "usr/lib/kw-distro", info["id"].encode()+b"\n")
        login = accounts(tree,tar)
        prefix = HERE.parent
        systemd = next((p for p in (b"usr/lib/systemd/systemd", b"lib/systemd/systemd")
                        if tree.lookup(p) and tree.lookup(p)[0].mode & 0o111),None)
        add(tar, "usr/lib/podos/guest", (prefix/"guest-plain").read_bytes(), 0o755)
        add(tar, "usr/lib/podos/guest-jobs", (prefix/"guest-jobs").read_bytes())
        if not (tree.read(b"etc/hostname", META) or b"").strip():
            add(tar, "etc/hostname", b"bunix\n")
        add(tar, "usr/lib/kw-layer/id-99", identity.encode()+b"\n")
        add(tar, "usr/lib/podos/import-login",
            (f"#!{BUSY} sh\nexport USER={login} LOGNAME={login}\n"
             f'HOME=$({BUSY} awk -F: \'$3 == 1000 {{ print $6; exit }}\' /etc/passwd)\n'
             'export HOME\ncd "$HOME" || cd /\n'
             'echo "Welcome to your Linux."\n'
             f"export TERM=xterm-256color\nexec {BUSY} su -l {login}\n").encode(),0o755)
        if systemd:
            add(tar,"usr/local/sbin/kw-init",f"#!{BUSY} sh\nexec /{systemd.decode()}\n".encode(),0o755)
            unit(tar,"guest-sessions.service","[Service]\nExecStart=/usr/bin/kwbox tty serve\nRestart=always\n")
            unit(tar,"guest-import-network.service","[Service]\nType=oneshot\nExecStart=/usr/lib/kw/net\n")
            unit(tar,"guest-import-console.service","[Unit]\nConflicts=serial-getty@hvc0.service\n"
                 "[Service]\nExecStart=/usr/lib/podos/import-login\nStandardInput=tty-force\n"
                 "StandardOutput=tty\nTTYPath=/dev/hvc0\nRestart=always\n")
            # The network is up before these look, and nobody of them made it.
            for wait in ("systemd-networkd-wait-online", "NetworkManager-wait-online"):
                add(tar, f"etc/systemd/system/{wait}.service", kind=b"2", target="/dev/null")
            add(tar, "etc/machine-id")
        else:
            init = tree.lookup(b"sbin/init")
            # This machine has one console, and no virtual terminals: each login on
            # one of them would write an error every second.
            table = tree.read(b"etc/inittab", META)
            if table:
                add(tar, "etc/inittab", b"".join(l for l in table.splitlines(True) if starts(tree, l)))
            script = f"#!{BUSY} sh\n{BUSY} hostname -F /etc/hostname\n/usr/lib/kw/rc\n/usr/lib/kw/net background\n"
            if init and init[0].mode & 0o111:
                script += "/usr/bin/kwbox tty serve &\n/usr/lib/podos/import-login </dev/hvc0 >/dev/hvc0 2>&1 &\nexec /sbin/init\n"
            else:
                add(tar, "etc/inittab", b"::respawn:/usr/bin/kwbox tty serve\nhvc0::respawn:/usr/lib/podos/import-login\n")
                script += f"exec {BUSY} init\n"
            add(tar, "usr/local/sbin/kw-init", script.encode(), 0o755)
