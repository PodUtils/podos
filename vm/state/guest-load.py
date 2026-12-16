#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The load in the guest of vm/state/check.sh, and the look at it afterwards.

guest-load.py run    a database and files change without end. /run/ack has
                     the number of the last transfer that is done.
guest-load.py look N after a restore: each transfer up to N is there, the sum
                     of the accounts is right, and each file has the contents
                     that its name says.
"""
import hashlib
import os
import random
import sqlite3
import sys
import threading

DB, FILES = "/var/lib/load/db", "/var/lib/load/files"


def ledger():
    db = sqlite3.connect(DB, isolation_level=None)
    db.execute("pragma journal_mode=wal")
    db.execute("pragma synchronous=full")
    db.execute("create table if not exists account (id integer primary key, sum integer)")
    db.execute("create table if not exists done (n integer primary key, pad blob)")
    db.executemany("insert or ignore into account values (?, 0)", [(i,) for i in range(1, 101)])
    n = db.execute("select coalesce(max(n), 0) from done").fetchone()[0]
    while True:
        n += 1
        a, b, k = random.randint(1, 100), random.randint(1, 100), random.randint(1, 1000)
        db.execute("begin immediate")
        db.execute("update account set sum = sum - ? where id = ?", (k, a))
        db.execute("update account set sum = sum + ? where id = ?", (k, b))
        db.execute("insert into done values (?, ?)", (n, os.urandom(random.randint(10, 3000))))
        db.execute("commit")
        with open("/run/ack.new", "w") as f:
            f.write(str(n))
        os.rename("/run/ack.new", "/run/ack")


def files():
    d = os.open(FILES, os.O_RDONLY)
    while True:
        b = os.urandom(random.randint(1, 400_000))
        name = hashlib.sha256(b).hexdigest()
        with open(f"{FILES}/new", "wb") as f:
            f.write(b)
            f.flush()
            os.fsync(f.fileno())
        os.rename(f"{FILES}/new", f"{FILES}/{name}")
        os.fsync(d)
        have = [x for x in os.listdir(FILES) if x != "new"]
        for x in random.sample(have, max(0, len(have) - 200)):
            os.unlink(f"{FILES}/{x}")


def look(n):
    db = sqlite3.connect(DB)
    assert db.execute("pragma integrity_check").fetchone()[0] == "ok", "the database is damaged"
    count, last = db.execute("select count(*), max(n) from done").fetchone()
    assert count == last, f"{last - count} transfers are missing in the middle"
    assert last >= n, f"the last transfer is {last}, but {n} was done before the save"
    assert db.execute("select sum(sum), count(*) from account").fetchone() == (0, 100), "the sum of the accounts is wrong"
    have = [x for x in os.listdir(FILES) if x != "new"]
    for x in have:
        with open(f"{FILES}/{x}", "rb") as f:
            assert hashlib.sha256(f.read()).hexdigest() == x, f"{x} has other contents"
    assert have, "there are no files"
    print(f"{last} transfers ({n} before the save), {len(have)} files: right")


os.makedirs(FILES, exist_ok=True)
if sys.argv[1] == "look":
    look(int(sys.argv[2]))
else:
    threading.Thread(target=files, daemon=True).start()
    ledger()
