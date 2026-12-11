# Measure CPU ID lookup in UML

This is an opt-in development check for item 3 of PodOS issue #41. It
does not change the UML kernel, the default boot check, or a release.
Compare kernels with this check before and after a change to rseq or
vDSO getcpu. The result is for CPU lookup, not a complete rseq test.

Use an x86-64 Linux host with two allowed CPUs, GCC, static glibc 2.35
or later, Bash, GNU cpio and Python 3.9 or later. Supply a trusted local
`uml-smp-linux`. The host must permit a two-CPU UML boot in seccomp mode.
No network device, disk image, sudo, or tailnet is needed. Set TMPDIR
to an executable filesystem with enough space for UML's memory file.
The output directory must not already exist.

```sh
bash kernels/tests/getcpu/run.sh /path/to/uml-smp-linux results-baseline
bash kernels/tests/getcpu/run.sh /path/to/candidate-linux results-candidate
```

The same static test executable runs natively and as the guest's init.
The SHA-256 lines of `kernel-and-probe.sha256` identify the kernel and
test executable in that order. Compare runs with the same test digest
and the same host CPU allowance and load.

In each of eight rounds the probe pins itself to one of the first two
allowed CPUs. It alternates CPU IDs after each round and checks the
CPU ID on every call. It checks glibc's registered rseq CPU separately
when registration succeeded. It times 8,192 calls each to
`sched_getcpu()` and the raw `getcpu` system call. The two methods trade
order on each return to the same CPU. The report gives the median of
eight batch means in ns/call. The values include the loop and the ID
check. They are not a pass threshold or a test of the code path that
glibc chose. A nonzero `rseq_size` is the registered area size, in bytes;
zero means glibc did not register an area.

Two negative controls must fail for the expected reasons. A native libc
test double that returns the first CPU forever must fail after migration.
A real one-CPU guest must refuse to report a two-CPU measurement. In the
two-CPU guest, missing or duplicate samples, a wrong ID, an absent pass
marker or a missing power-off fails the check. Inspect the logs in the
output directory, including on failure.
