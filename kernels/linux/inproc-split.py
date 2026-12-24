#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Cut the tree of uml-inproc into the patches of
kernels/linux/patches/linux-7.3.7/inproc/ (kernels/README.md, "uml-inproc").

    inproc-split.py TREE BASE HEAD OUT

TREE is a git tree of Linux 7.3.7, BASE the commit with the patches of
uml-smp, HEAD the finished tree. The table below is the cut: each changed
file belongs to one patch. The series compiles as a whole only: the new
files of arch/um/inproc use each other. The tool writes OUT/NNNN-*.patch,
applies them to BASE and compares the result with HEAD.
Exit codes: 0 written, 1 a file has no patch or the trees differ, 64 usage.
"""

import fnmatch
import os
import re
import subprocess
import sys
import tempfile

# (subject, message, files). The order is that of the series.
SERIES = [
    ("um: ubd: host threads for a disk with no COW file",
     """One helper thread and a pipe served each request of each disk. A disk with
no COW file now has six host threads that take whole requests from one
queue, and the guest CPU does a small request itself. A finished request
goes back to the CPU that made it. An fdatasync() of the host delays no
other request. With no room on the host a write waits and tries again: an
I/O error would end the journal of the guest. A discard covers up to 1 GiB.""",
     ["arch/um/drivers/ubd_kern.c"]),
    ("mm: hooks for private memory that the host manages",
     """With CONFIG_UML_INPROC the private memory of a program is memory of its host
process, and the guest has no page table entry for it. Generic code tells
the architecture about each new, moved, removed or protected range, gives
it the advice of madvise(), and does not take an empty entry for a page of
zeros: no collapse into a huge page, a real page for the first touch by
the kernel, the real contents in a core dump.""",
     ["mm/*", "fs/exec.c", "fs/coredump.c", "include/linux/mm.h", "include/linux/huge_mm.h"]),
    ("fs: proc: the private memory of programs in ps, free and meminfo",
     """The numbers of /proc must hold the memory that the host has for the guest,
else each program shows an RSS near zero.""",
     ["fs/proc/*"]),
    ("fs: a pointer from an inode to its program image",
     """The copy of a program file that the host maps belongs to the inode and goes
with it.""",
     ["fs/inode.c", "include/linux/fs.h"]),
    ("sched: um: ask where a forked or woken task goes",
     """A wake-up of another CPU costs the host an interrupt. The hook lets
arch/um/inproc/sched.c keep a task on the CPU of its parent or waker.""",
     ["kernel/sched/fair.c"]),
    ("time: um: a time namespace drops the mapped vDSO data",
     """The data pages of the vDSO stay mapped from one program to the next. A task
that enters a time namespace needs another page.""",
     ["kernel/time/namespace_vdso.c"]),
    ("zram: no device until somebody asks for one",
     """The driver is built in. A machine shows no zram0 that nobody has made.""",
     ["drivers/block/zram/zram_drv.c"]),
    ("um: hostfs: keep the vector registers of the program in a directory listing",
     """The string functions of the C library use vector registers. In the process of
the guest they hold values of the program.""",
     ["fs/hostfs/*"]),
    ("um: CONFIG_UML_INPROC: the option, the headers and the shared code",
     """The guest kernel runs in the host process of its guest. Kernel image and
guest memory are one shared file, mapped at the same address in each host
process. Guest programs and the guest kernel are not protected from each
other: for guests that are trusted as much as the user who starts them.
This patch has the Kconfig option and what the files outside
arch/um/inproc must do differently.""",
     ["arch/um/Kbuild", "arch/um/Kconfig", "arch/um/Makefile", "arch/um/include/*", "arch/um/kernel/*", "arch/um/os-Linux/*",
      "arch/x86/um/*"]),
    ("um: inproc: host processes, guest CPUs, traps and faults",
     """A guest address space is a host process. A guest CPU is the host thread that
runs its context: a switch of the MM wakes a parked thread of the other
process, which goes on with the same kernel stack. Interrupts are host
signals. A system call is a jump from a rewritten instruction, or a SIGSYS.

A host process has a count of its users: the MM, and each guest CPU that is
in it. At zero one of its threads empties it for the next program or ends
it, so the count never rises from zero (um_hp_hold() refuses that, with a
stack trace). There is no way into a process by a bare pointer:
um_switch_mm() and um_mm_lost(), for the program that runs next, and
um_tlb_flush_now(), um_in_mm() and um_unmap_vdso(), for a visit, get a
reference from um_hp_tryget() of mm.c, under the lock of the MM.
um_hp_enter_first() and um_run_home() go to the first process, which stays.
A new process from um_hp_new() has the count 1, for its MM.
The guard of memory.c and sched.c read numbers of a process and never
enter it.
A process ends only when each of its other threads is parked: one of them
can be about to wake a guest CPU.

A host thread of the first process reads the exit status of each other one
(um_reaper_thread()). That alone tells an end from outside from a
retirement: a probe of a pid does not, and the block of a thread can have
a new owner. After an end from outside the guest CPU goes on and the
program ends. In the middle of the kernel the guest ends, with the exit
code 12. After a panic the code is 11. The blocks of a process go back only
after its exit status is read and when no guest CPU points to them. The
first process can be the init of a PID namespace: orphans are its children
then, and SIGKILL from a child has no effect on it.

The host ends a process with SIGSEGV when a signal frame does not fit on
the signal stack, or when a signal of a fault is blocked. A frame has the
whole vector state, 3.2 KB with AVX-512, and a host that gives the machine
little time puts one frame on the other before a handler runs. So SIGUSR1
and SIGUSR2 hold up each other, and nothing blocks the signals of faults.
/proc/inproc says how much of the signal stack was in use at most. The
reaper shows the signal stacks of a process that such a signal has ended.""",
     ["arch/um/inproc/entry.S", "arch/um/inproc/host.c", "arch/um/inproc/hostcall.h", "arch/um/inproc/trap.c",
      "arch/um/inproc/fault.c", "arch/um/inproc/cpu.c", "arch/um/inproc/user.c", "arch/um/inproc/user.h",
      "arch/um/inproc/Makefile"]),
    ("um: inproc: address spaces",
     """Private memory belongs to the host. Page cache, shared memory and each page
that the guest kernel pins are guest pages with a page table entry, and
um_tlb_sync() brings the host mappings up to date before a guest page is
freed.

A CPU that takes a page from another program (writeback, reclaim,
compaction, truncate) holds locks that keep the VMA, not the MM. The
program can end at the same time, and exit_mmap() gives its host process
up first. So such a CPU takes a reference with mm->context.hp_lock
(um_hp_tryget()), under which the MM gives up its own. That lock is the
innermost one: callers hold page table locks, the locks of rmap or a
runqueue, and nothing is taken under it.
A dying MM needs no visit. No task has it any more, so no CPU runs its
program and the kernel does not use its addresses. Its host process ends,
or loses its guest pages before the next program can get it. So the page
can be freed.""",
     ["arch/um/inproc/mm.c", "arch/um/inproc/futex.c"]),
    ("um: inproc: program files are mapped from a copy in one host file",
     """Each segment of a program is one private mapping of the host. The copies are
counted, and the kernel gives back those that nobody maps.""",
     ["arch/um/inproc/image.c", "arch/um/inproc/image.h"]),
    ("um: inproc: keep the mappings of a program for its next run",
     """The host process of an ended program serves the next exec of the same file,
with its mappings and page tables. Its private pages get their first
contents back.""",
     ["arch/um/inproc/keep.c"]),
    ("um: inproc: rewrite system call instructions into jumps",
     """The first run of a syscall instruction raises SIGSYS. The kernel then puts a
jump to a stub into the copy of the program file, when it can prove that
nothing else uses the bytes. All other instructions keep their trap.""",
     ["arch/um/inproc/patch.c"]),
    ("um: inproc: memory limits, true numbers and the OOM killer",
     """The host has the private memory of the programs, so the guest counts it. A
program that starts below a memory limit gets guest pages. The sum of
programs, guest pages and program copies must fit into mem=: the page cache
goes first, then the OOM killer of the guest ends a program.

When the host is short, the least of MemAvailable and of what the memory
limits of the cgroup leave counts. Page cache goes back, then the program that
has grown is ended. The file memory beside the others of the umid tells the
host how it is.""",
     ["arch/um/inproc/memory.c"]),
    ("um: inproc: keep a task near its parent or waker",
     """A shell that forks and waits is faster on one CPU. Whether a task sleeps soon
after a fork or a wake-up is measured for each task.""",
     ["arch/um/inproc/sched.c"]),
    ("um: inproc: traces and self-checks",
     """um.checks=1 checks that a host thread runs the CPU that it names and that no
task runs twice. um.trace=1 records events for /proc/inproc_trace. Both are
off by default.""",
     ["arch/um/inproc/trace.c"]),
]


def git(tree, *args, data=None):
    r = subprocess.run(["git", "-C", tree, *args], input=data, capture_output=True, check=False)
    if r.returncode:
        sys.exit(f"inproc-split: git {' '.join(args[:3])}: {r.stderr.decode()[:400]}")
    return r.stdout


def main(argv):
    if len(argv) != 5:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    tree, base, head, out = argv[1:]
    changed = git(tree, "diff", "--name-only", "--no-renames", base, head).decode().split()
    owner = {}
    for f in changed:
        hit = [i for i, (_, _, pats) in enumerate(SERIES) if any(fnmatch.fnmatch(f, p) for p in pats)]
        if len(hit) != 1:
            print(f"inproc-split: {f}: {len(hit)} patches want it, not 1", file=sys.stderr)
            return 1
        owner[f] = hit[0]
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        if re.fullmatch(r"\d{4}-.*\.patch", f):
            os.unlink(os.path.join(out, f))
    names = []
    for i, (subject, body, _) in enumerate(SERIES):
        files = sorted(f for f, n in owner.items() if n == i)
        if not files:
            print(f"inproc-split: no change for: {subject}", file=sys.stderr)
            continue
        diff = git(tree, "diff", "--no-renames", "--no-color", "--full-index", base, head, "--", *files)
        stat = git(tree, "diff", "--no-renames", "--stat=76", base, head, "--", *files)
        name = f"{101 + i:04d}-{re.sub(r'[^A-Za-z0-9]+', '-', subject).strip('-')[:60].rstrip('-')}.patch"
        with open(os.path.join(out, name), "wb") as f:
            f.write(f"Subject: [PATCH] {subject}\n\n{body}\n---\n".encode() + stat + b"\n" + diff)
        names.append(name)
    with tempfile.TemporaryDirectory() as tmp:
        env = {"GIT_INDEX_FILE": os.path.join(tmp, "index"), **os.environ}
        run = lambda *a: subprocess.run(["git", "-C", tree, *a], env=env, capture_output=True, check=True).stdout
        run("read-tree", base)
        for n in names:
            run("apply", "--cached", os.path.abspath(os.path.join(out, n)))
        made = run("write-tree").decode().strip()
    want = git(tree, "rev-parse", f"{head}^{{tree}}").decode().strip()
    if made != want:
        print(f"inproc-split: the patches give the tree {made}, not {want}", file=sys.stderr)
        return 1
    print(f"inproc-split: {len(names)} patches, {len(changed)} files, the tree {want}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
