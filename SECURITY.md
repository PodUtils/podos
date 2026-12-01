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

## Supported versions

Only the latest release and `main` get fixes. This repository currently holds
only the skeleton design and work record (T-001).

## Dependencies and pins

* After M0 bootstrap (T-001), CI checks the SHA-256 digests and pinned
  revisions of every kernel source, base image, and static tool on each
  push and each release build.
* A security advisory in a kernel target or base layer stops a release.
  Update the pinned source or apply a tracked patch in this repository.
