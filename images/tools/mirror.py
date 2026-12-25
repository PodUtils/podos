#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The dated package archives on a port of this machine, for the apt of a build.

    mirror.py --parent PID --dir DIR [--kept URL SHA256] [--record DIR]

/archive/... is snapshot.debian.org, or its second host with the same bytes when the
first one fails. /ubuntu/... is snapshot.ubuntu.com, which has no second host: the tar
of --kept (images/tools/kept-debs.sh) has the files of one image. A host that
stands still or gives an error is left out for five minutes. Nothing here checks a
file: apt checks each one with the signature of the index, from any source. apt gives a
package list the time that the server names, and an image keeps it: so does this.
--record keeps each file that was asked for, under its path. DIR/port has the port, and
stderr one line for each change of the source. The server ends with the process PID.
PODOS_KEPT_ONLY=1: the tar alone. PODOS_MIRROR_HOSTS: other hosts, for the test, as
"PREFIX=URL[,URL...] ...".
Exit codes: 0 the parent is gone, 64 usage.
"""
import argparse
import base64
import email.utils
import hashlib
import http.client
import http.server
import os
import shutil
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
import urllib.request

HOSTS = "archive=https://snapshot.debian.org,https://snapshot-cloudflare.debian.org ubuntu=https://snapshot.ubuntu.com"
STALL = float(os.environ.get("PODOS_FETCH_STALL", "60"))
WAITS = [0, 5, 20, 60, 120] if "PODOS_FETCH_WAIT" not in os.environ else [0, 0, 0]
LIMIT = 600  # Seconds for one file.
bad, said, local, lock = {}, set(), threading.local(), threading.Lock()


def log(text):
    print(f"mirror: {text}", file=sys.stderr, flush=True)


class Kept:
    """The files of the tar, which is downloaded when the first of them is needed."""

    def __init__(self, url, want, folder):
        self.url, self.want, self.path, self.tar, self.names = url, want, os.path.join(folder, "kept.tar"), None, {}

    def open(self):
        if self.tar or not self.url:
            return
        log(f"the copy of podos: {self.url}")
        with urllib.request.urlopen(self.url, timeout=STALL) as r, open(self.path, "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        with open(self.path, "rb") as f:
            got = hashlib.file_digest(f, "sha256").hexdigest()
        if got != self.want:
            log(f"the copy has the SHA-256 {got}, not {self.want}: it is not used")
            self.url = None
            return
        self.tar = tarfile.open(self.path)
        self.names = {m.name.removeprefix("./"): m for m in self.tar if m.isfile()}

    def take(self, path, out):
        with lock:
            try:
                self.open()
            except OSError as e:
                log(f"the copy of podos: {e}")
            # apt writes + and ~ as %2b and %7e; the tar has the real names.
            member = self.names.get(urllib.parse.unquote(path).lstrip("/"))
            if member is None:
                return False
            out.seek(0)
            out.truncate()
            shutil.copyfileobj(self.tar.extractfile(member), out)
            out.when = int(member.mtime)
            return True


def connect(u):
    """A connection to the host of the URL u, through the proxy of the environment."""
    kind = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    proxy = urllib.request.getproxies().get("https")
    if u.scheme != "https" or not proxy or urllib.request.proxy_bypass(u.hostname):
        return kind(u.netloc, timeout=STALL)
    p = urllib.parse.urlsplit(proxy if "://" in proxy else f"http://{proxy}")
    c = kind(p.hostname, p.port or 3128, timeout=STALL)
    word = f"{urllib.parse.unquote(p.username)}:{urllib.parse.unquote(p.password or '')}" if p.username else ""
    c.set_tunnel(u.hostname, u.port or 443, {"Proxy-Authorization": "Basic " + base64.b64encode(word.encode()).decode()} if word else {})
    return c


def download(base, path, out):
    """The HTTP status, after redirects; the body of a 200 is in out, whole."""
    url, began = base + path, time.monotonic()
    for _ in range(6):
        u = urllib.parse.urlsplit(url)
        pool = local.__dict__.setdefault("pool", {})
        for fresh in (False, True):
            key = (u.scheme, u.netloc)
            c = None if fresh else pool.get(key)
            if c is None:
                c, fresh = connect(u), True
            try:
                c.request("GET", u.path + (f"?{u.query}" if u.query else ""), headers={"User-Agent": "podos-mirror"})
                r = c.getresponse()
                break
            except (OSError, http.client.HTTPException):
                c.close()
                pool.pop(key, None)
                if fresh:
                    raise
        pool[key] = c
        try:
            out.seek(0)
            out.truncate()
            while block := r.read(1 << 18):
                out.write(block)
                if time.monotonic() - began > LIMIT:
                    raise OSError("too slow")
            if r.length:  # read() says nothing when the server cuts a body.
                raise OSError("a cut transfer")
        except (OSError, http.client.HTTPException):
            c.close()
            pool.pop(key, None)
            raise
        if r.status in (301, 302, 303, 307, 308):
            url = urllib.parse.urljoin(url, r.headers["Location"])
            continue
        when = r.headers["Last-Modified"]
        out.when = int(email.utils.parsedate_to_datetime(when).timestamp()) if when else 0
        return r.status
    raise OSError("too many redirects")


def find(path, hosts, kept, out):
    """True: out has the file. False: no source has it. None: no source answers."""
    for turn, wait in enumerate(WAITS):
        time.sleep(wait)
        missing = 0
        for base in hosts:
            if turn == 0 and bad.get(base, 0) > time.monotonic():
                continue
            try:
                status = download(base, path, out)
            except (OSError, http.client.HTTPException) as e:
                status = e
            if status == 200:
                bad.pop(base, None)
                return True
            if status in (404, 410):
                missing += 1
                continue
            bad[base] = time.monotonic() + 300
            log(f"{base} fails: {status} ({path})")
        if kept.take(path, out):
            return True
        if missing == len(hosts):
            return False
    return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--parent", type=int, required=True)
    p.add_argument("--dir", required=True)
    p.add_argument("--kept", nargs=2, default=(None, None))
    p.add_argument("--record")
    a = p.parse_args()
    table = {k: v.split(",") for k, v in (x.split("=", 1) for x in os.environ.get("PODOS_MIRROR_HOSTS", HOSTS).split())}
    only = os.environ.get("PODOS_KEPT_ONLY") == "1"
    kept = Kept(*a.kept, a.dir)

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def do_GET(self):
            path = self.path
            prefix = path.split("/")[1]
            clean = urllib.parse.unquote(path)
            if prefix not in table or ".." in clean.split("/"):
                return self.send_error(404)
            with tempfile.NamedTemporaryFile(dir=a.dir) as out:
                got = find(path, [] if only else table[prefix], kept, out)
                if not got:
                    log(f"{'no source has' if got is False else 'no source answers for'} {path}")
                    return self.send_error(404 if got is False else 503)
                size = out.seek(0, 2)
                if a.record:
                    to = os.path.join(a.record, clean.lstrip("/"))
                    os.makedirs(os.path.dirname(to), exist_ok=True)
                    out.seek(0)
                    with open(f"{to}.{threading.get_ident()}", "wb") as f:
                        shutil.copyfileobj(out, f)
                    os.utime(f.name, (out.when, out.when))
                    os.replace(f.name, to)
                out.seek(0)
                self.send_response(200)
                self.send_header("Content-Length", str(size))
                if out.when:
                    self.send_header("Last-Modified", email.utils.formatdate(out.when, usegmt=True))
                self.end_headers()
                shutil.copyfileobj(out, self.wfile, 1 << 18)

    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    s.daemon_threads = True
    threading.Thread(target=s.serve_forever, daemon=True).start()
    with open(os.path.join(a.dir, "port.new"), "w") as f:
        f.write(f"{s.server_port}\n")
    os.replace(f.name, os.path.join(a.dir, "port"))
    while True:
        time.sleep(1)
        try:
            os.kill(a.parent, 0)
        except ProcessLookupError:
            break
        except PermissionError:
            pass
    shutil.rmtree(a.dir, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
