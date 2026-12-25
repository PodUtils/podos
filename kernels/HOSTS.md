# The hosts of a UML kernel

`uml-smp` and `uml-inproc` are programs of a host, and most hosts refuse
something. This page lists what they refuse, what a kernel does then, how it
ends, and how a launcher asks before the start.

## Ask before the start

```sh
KERNEL --check-host      # starts no guest, and needs less than a second
```

```text
host cpus 2 (affinity 8, quota 1.50)
host processes 480 (pids.max of the cgroup: 500)
host memory 11872 MiB
host mappings 65530 (vm.max_map_count)
need processes ok
need wx-memory ok
need ptrace refused: ptrace() of a child: Operation not permitted; allow it (...)
...
mode inproc ok
mode seccomp ok
mode ptrace refused: ptrace
```

* `host` lines: the limits. `cpus` is what a guest gets with no `ncpus=`.
  `processes` is the room that is left, or `no limit is known`. `memory` is the
  least of `MemAvailable` and the room in the cgroup.
* `need` lines: one test for each thing that a mode of UML needs.
* `mode` lines: `inproc` is `uml-inproc`, `seccomp` is `uml-smp` with
  `seccomp=on`, `ptrace` is `uml-smp` with
  `seccomp=off`; `seccomp=never` needs `seccomp-filter` too.
  Each kernel tests all three, so one program is enough to choose.
* The exit code is 0 when this kernel runs in one of its modes, else 14 or 15.

A limit that a host does not show is not found (Codex-like containers end at about
32,000 processes and say `pids.max` is `max`). At a limit of processes `fork()` fails
in the guest, one line in the kernel log says so, and the guest goes on. The threads
of a program do not count: they need no process of the host each. In
`uml-inproc` a program with threads needs one host thread for each guest CPU that runs
it. When the host refuses one, the guest CPUs take turns in that program (`inproc/0151`):
it goes on, but slower. An `exec` fails with ENOMEM when the host has refused each new process for a
second and none is left in stock (`inproc/0152`).

Each test runs in a child, so a seccomp profile that ends a program for a call gives a
`refused` line too.

## The end of a kernel

One list for `uml-smp` and `uml-inproc` (`exit_codes.h`, patch
`linux-7.4/0130`):

| Exit code | What | What a launcher does |
| --- | --- | --- |
| 0 | the guest powered off. A number that the guest wrote to `/proc/exitcode` wins over 0 and 10 | nothing |
| 1 | a wrong command line, or a power-off for a host signal that took more than 30 s | read the last line of stderr |
| 10 | the guest wants a reboot: `uml-inproc`, and the others with `noreboot` | start it again |
| 11 | the guest panicked | start it again, later each time |
| 12, 13 | `uml-inproc`: a host process was lost; a guest CPU stood still | keep the `um:` lines, start it again |
| 14 | the host refuses what this mode needs | take another mode or kernel, or change the host. A second try ends the same way |
| 15 | the host has too little: processes (`uml-smp` needs 4, and 3 in ptrace mode, `uml-inproc` 8 to boot), or room for the memory file. `uml-inproc` also later: its CPUs stood still because the host refused a process or a thread | raise the limit, give less with `mem=`, or wait |
| 134 | a panic, where the limit of core files is not 0: there is a core as large as `mem=`. Not as the first process of a container: there it is 11 | as 11. Use `ulimit -c 0` |
| other, such as 137 | a signal of the host ended the kernel (often its OOM killer) | start it again, later each time |

With 14 and 15 the last line on stderr is always this one, and the only one of its
form:

```text
um: host: NEED: what is refused; what to do
```

`NEED` is `processes`, `cpu`, `wx-memory`, `memory-file`, `memfd`,
`syscall-user-dispatch`, `waitid`, `seccomp-filter`, `ptrace`, `execveat` or
`close-range`.

## The defaults follow the host

| What | Default |
| --- | --- |
| CPUs, with no `ncpus=` | the CPUs of the affinity mask, at most the CPU quota rounded up (1.5 gives 2), at most those of the kernel, and one for each 32 MB of `mem=` after the first. One in ptrace mode, and one when fewer than 256 processes are left. With `ncpus=`, a number for which `mem=` is too small gets smaller, with one line |
| the memory file | `TMPDIR`, `/dev/shm` or `/tmp`, when it is a tmpfs without `noexec`, with room for `mem=` (exactly `mem=` is enough), and a file can be made there; else a memfd; else a file in `TMPDIR` or `/tmp` |

## What the hosts refuse

| Host | Limit | Source |
| --- | --- | --- |
| Colab and similar notebooks (runtime of 2026-12-22) | `unshare()`, `setns()`, `clone()` with a namespace, `sethostname()`: EPERM. Each mount but tmpfs and FUSE: EACCES. `open_tree()`, `fsopen()`, `clone3()`, Landlock: ENOSYS. A seccomp listener: EBUSY. `userfaultfd()`, `io_uring_setup()`, `bpf()`, `personality()`: EPERM. `vm.max_map_count` 65530, 2 hyperthreads of one core, `/dev/shm` with `noexec`, the cgroup read-only | PodUtils/podvm#801 and its comments |
| Docker, default profile | what is not in the list: EPERM; `clone3()`: ENOSYS. `personality()` only with 0, 8, 0x20000, 0x20008 and 0xffffffff: random addresses stay on. Allowed: `ptrace()` (Linux 4.8 and later), one more filter, `memfd_create()`, `execveat()`, `close_range()`, `sched_setaffinity()`. `/dev/shm` of 64 MB with `noexec`, no core limit | `seccomp/default.json` of `moby/profiles` |
| Podman, default profile | the same calls allowed; ENOSYS for the others; `unshare()` and `clone3()` allowed. Not booted: it refuses less than the profile of Docker | `pkg/seccomp/seccomp.json` of `containers/common` |
| Kubernetes, level "restricted" | no root, all capabilities dropped (so no `CAP_SYS_NICE`), `no_new_privs`, the profile of the runtime; often `readOnlyRootFilesystem` and a limit of processes for each pod | the Pod Security Standards |
| Containers of coding agents | about 32,000 processes that nothing shows, a first process that collects no orphans, a TLS proxy, `cpu.max` below the CPUs that `nproc` shows | measured on such a host, 2026-12-24 |
| A CPU quota (`docker --cpus`, `limits.cpu`) | `nproc` shows all CPUs of the machine; `cpu.max` stops the process for the rest of each period | `cgroup-v2.rst` of Linux |
| A limit of processes (`docker --pids-limit`, `TasksMax=`, `ulimit -u`) | `clone()`: EAGAIN | `cgroup-v2.rst`, `setrlimit(2)` |
| Yama, `kernel.yama.ptrace_scope` | 1: a parent can trace its child, which is all that ptrace mode needs. 2: only with `CAP_SYS_PTRACE`. 3: nobody | `Yama.rst` of Linux, `yama_ptrace_traceme()` |
| systemd `MemoryDenyWriteExecute=`, SELinux without `execmem` | no memory that is writable and executable | `PR_SET_MDWE` in `prctl(2)` |
| WSL2 | nothing of this list: seccomp, memfd, Yama, tmpfs and the CPU bandwidth controller are in its kernel. Not booted | `config-wsl` of `microsoft/WSL2-Linux-Kernel` (6.18) |
| gVisor | `linux/boot/gvisor.sh` | |

## The check

`linux/boot/hostrows.sh TARGET IMAGE WORKDIR ZIG [NAME...]` boots a kernel on each
host of `linux/boot/hostrows.txt`: a container of Docker with the limits of the
line, and a seccomp filter of `linux/boot/hostneeds.c` for what Docker cannot
refuse. A line says for each mode what must come out: the guest runs its checks
(`linux/boot/hosts-init.c`) and ends with the right code, or the kernel ends
with one line and 14 or 15. A hang, a crash, a panic or a second line is a fault.
Add a line for each new kind of host. With `HOSTROWS_OLD=IMAGE` a released kernel
(`linux/boot/hostrows-old.env`) runs in each line too. Where it ran, the new one must
run, with nine tenths of its processes and threads at least.
`linux/boot/hostrows-gvisor.txt` has the lines for gVisor (`HOSTROWS_RUNTIME=runsc`).

The network program needs nothing of this: all 23 cases of `vm/passt/check.py` pass
under `hostneeds` with the refusals of a Colab runtime, with no `close_range()`,
`memfd_create()`, `ptrace()` or `personality()`, and with no memory that is
writable and executable (2026-12-24). Without `seccomp()` it runs with a warning.

The job `hosts` of `kernels.yml` runs it for each UML target of a run. With the
input `hosts=RUN:TARGET` it takes the kernels of earlier runs and builds nothing.
