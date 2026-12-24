# Security

## Report a vulnerability

Do not open a public issue for a vulnerability. Use the private report of
GitHub: open <https://github.com/PodUtils/podos/security/advisories/new>
and write these items:

* the component and its version (or the commit);
* the host environment and configuration that show the fault;
* the steps that reproduce the fault;
* what an attacker can do, and what the attacker must have first.

The maintainer replies in the report. A fix comes in a new version of
podos, and the report becomes a public advisory after the release. The
maintainer notifies each sibling repository that depends on podos.

## UML guest isolation

With `seccomp=on`, use one guest for one trust domain. Trust the image
and all code and users in the guest as guest root. A trusted base image
does not make untrusted workloads safe to mix. Do not use a shared
`uml-smp` or `uml-smp-bbr3` guest for separate tenants. A more
restrictive stub filter does not change this rule.

For untrusted code, use the one-CPU `uml` target in ptrace mode inside
an outer sandbox, or use a VM. Read the two faults of the released kernels below
first. Check the kernel mode line at boot. A target name alone does not prove
which runtime mode started.

`uml-inproc` has one trust domain for each guest too. Guest programs and the
guest kernel are in one process, and `seccomp=on` has no effect there.

In a `uml-smp`, `uml-smp-bbr3` or `uml-inproc` guest, each program can write to
the memory of the guest kernel. It can then do on the host what the user of the
kernel can do. The directories that the host shares (`hostfs=`,
`hostfs.NAME=`) are no limit there. Give the kernel its own user on the host, or
a container that holds only what the guest may have. In `uml` the shares hold as
long as the guest does not break into its own kernel (`kernels/README.md`,
"hostfs").

### Released UML kernels: programs of one guest are not separate

In `uml`, `uml-smp` and `uml-smp-bbr3` up to `podos-20261216-ad0aa94`, and in
`uml-inproc` up to `vm-20261218-b1258e1`, a program can keep access to memory
that it gave back. It can then read and change the memory of another program of
the same guest, also of another user. That step is shown on `uml-smp`; on `uml`
the kept access is shown and the step to another program is not. No option avoids
it. In `uml-inproc` the setting on the release page closes the case of shared
memory only.

Use one guest for one trust domain, also with `uml`. `main` has the fix of
T-169 since `747dc03` (patches `linux-7.4/0100` to `0103`). The released
kernels keep the fault until the next release. We know of no way from this
fault alone to the host.

### Released UML kernels: a guest leaves the shared directory (hostfs)

The released UML kernels have this fault: `uml`, `uml-smp` and `uml-smp-bbr3` up to
`podos-20261216-ad0aa94`, and `uml-inproc` up to `vm-20261218-b1258e1`. Root in the guest reads and writes each file of the host
that the user of the kernel can read and write. `hostfs=DIR` does not stop him,
and without `hostfs=` he needs no trick at all.

* He mounts a link that he made in the shared directory, or puts a link in place
  of a directory while a second mount still knows it.
* In `uml` and `uml-smp` he mounts `/../..`.
* He can open `/dev/mem` for writing, and so change the memory of the kernel.

The kernels of Linux 7.4 with the patches `linux-7.4/0084` to `0086` do not have
it (GitHub #77, `kernels/linux/boot/hostfs.sh`). There the host names each shared
directory. `uml-inproc` gets the fix with its move to 7.4. `KERNEL --help` of a
kernel with the fix names `hostfs.<name>=`.

No word of the command line helps an older kernel. Run it as a user, or in a
container, that can reach only what the guest may have.

## Supported versions

Only `main` and the newest release of each series get fixes: `podos-DATE-SHORT`
and `vm-DATE-SHORT` on <https://github.com/PodUtils/podos/releases>.

## Dependencies and pins

* CI checks on each push that each pin of the kernel targets still
  answers (`scripts/check-pins.sh`). Each build checks the SHA-256 digest or
  the commit of each input that it fetches.
* `scripts/verify-release.sh TAG` checks `SHA256SUMS`, its keyless cosign
  signature `SHA256SUMS.sigstore.json`, and each asset of a published
  release.
* A security advisory in a kernel target or base layer stops a release.
  Update the pinned source or apply a tracked patch in this repository.
* The `pvm-host` kernel is not fit for hostile guests: read
  `kernels/linux/PVM-SECURITY.md`.
