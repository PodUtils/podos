# Security

## Report a vulnerability

Do not open a public issue for a vulnerability. Use the private report of
GitHub: open <https://github.com/PodUtils/podos/security/advisories/new>
and write these items:

* the component and its version (or the commit);
* the host environment and configuration that show the fault;
* the steps that reproduce the fault;
* the effect of the fault and what access it needs first.

The maintainer replies in the report. A fix comes in a new version of
podos. The maintainer notifies each sibling repository that depends on podos.

## UML guest isolation

With `seccomp=on`, use one guest for one trust domain. Trust the image and
all code and users in the guest as guest root. A trusted base image does not
make untrusted workloads safe to mix. Do not use a shared `uml-smp` or
`uml-smp-bbr3` guest for separate tenants. A more restrictive stub filter
does not change this rule.

For untrusted code, use ptrace mode (`uml-smp` with `seccomp=never`, one CPU)
inside an outer sandbox, or use a VM. `seccomp=never` ends the kernel when another
word asks for seccomp mode. Check the kernel log at boot: `UML untrusted code: yes,
inside an outer sandbox`. A target name alone does not prove which mode started.

`uml-inproc` has one trust domain for each guest. Guest programs and the
guest kernel are in one process, and `seccomp=on` has no effect there.
`uml-smp`, `uml-smp-bbr3` and `uml-inproc` require one guest for one trust
domain. Run the kernel as a user on the host that can reach only what the
guest may have, or in a container that holds only that.

## Devices of the host in a UML guest

`hostdev=` of `uml-smp` and `uml-smp-bbr3` is off by default, and made for NVIDIA
GPUs only. With it, any code in the guest can reach the driver in the kernel of
the host: the guest is one trust domain, and the node in `/dev` is no boundary in
it. A fault in the driver can give the guest the host. No fault is needed to hang
the GPU for all its users, or to start a call that a signal cannot end (T-155).
Memory that a device writes to can belong to another program of the guest when
the driver keeps it in a way that this kernel does not know. Use it only for a
guest that may have the same device in a container, and run the kernel as a user
who can open no other device (`kernels/README.md`, "`hostdev=`").

## Released UML kernels

Release `podos-20261216-ad0aa94` and earlier for `uml`, `uml-smp` and
`uml-smp-bbr3`, and `vm-20261218-b1258e1` and earlier for `uml-inproc`,
predate the current page-table and share-handling updates. Use one guest for
one trust domain on these releases, and run the kernel as a user on the host
or in a container that can reach only what the guest may have.

`main` has the page-table update in `747dc03` (`linux-7.4/0100` to `0103`)
and the hostfs share handling in `linux-7.4/0083` to `0085`
(`kernels/linux/boot/hostfs.sh`). A kernel with the share handling names
`hostfs.<name>=` in `KERNEL --help`. `uml-inproc` of `main` has it too.

### Released UML kernels: a guest leaves the shared directory (hostfs)

The released UML kernels have this fault: `uml`, `uml-smp` and `uml-smp-bbr3` up to
`podos-20261216-ad0aa94`, and `uml-inproc` up to `vm-20261218-b1258e1`. Root in the guest reads and writes each file of the host
that the user of the kernel can read and write. `hostfs=DIR` does not stop him,
and without `hostfs=` he needs no trick at all.

* He mounts a link that he made in the shared directory, or puts a link in place
  of a directory while a second mount still knows it.
* In `uml` and `uml-smp` he mounts `/../..`.
* He can open `/dev/mem` for writing, and so change the memory of the kernel.

The kernels of Linux 7.4 with the patch `linux-7.4/0084` do not have
it (GitHub #77, `kernels/linux/boot/hostfs.sh`). There the host names each shared
directory. The `uml-inproc` of `main` has the patch too. `KERNEL --help` of a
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
* A known fault in a kernel target or base layer stops a release.
  Update the pinned source or apply a tracked patch in this repository.
* The `pvm-host` kernel package has open review items: read
  `kernels/linux/PVM-SECURITY.md`.
