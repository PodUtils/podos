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

Only the latest release and `main` get fixes. The latest release is
`podos-20261204-30d303b`.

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
