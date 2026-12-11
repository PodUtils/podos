# Private boot evidence for a final UML kernel

`preview.py` boots the final `linux` **after** dist stripped it, checks the
guest's online CPUs, and lets a reader inspect a candidate manifest on
stdout. No build or release workflow calls it. It never writes to dist.
It is not a sandbox for untrusted kernels: run only a kernel you already
trust, with a manifest SHA-256 obtained independently (for a release, from
signature-verified SHA256SUMS).

## Run and verify

On Linux x86_64, prepare a normal `kernels/linux/build.sh TARGET dist`
directory. For a release, reconstruct that layout in an empty directory:
verify the signed assets first; copy `TARGET-linux` to `linux`,
`TARGET-artifact.json` to `artifact.json`, and the declared config, build
record and optional bench to their unprefixed names. Never rebuild or
re-strip the kernel. This command accepts only the three UML targets.

```sh
# Bash; DIST is the one target's final output, PIN is the independent manifest pin.
STATE=$(mktemp -d)  # outside DIST and its parent (the packaging tree)
RUN=$(python3 -c 'import secrets; print(secrets.token_hex(16))')
PREVIEW=kernels/linux/boot-preview/preview.py
args=(--dist "$DIST" --pin "$PIN" --state "$STATE" --run "$RUN" --mode seccomp --cpus 2)
python3 -I "$PREVIEW" probe "${args[@]}"
python3 -I "$PREVIEW" verify "${args[@]}"    # private candidate on stdout
```

For the plain `uml` target use `--mode ptrace --cpus 1`; for SMP a ptrace
boot also requires one CPU. `cc -static` builds only the private x86_64
test init. Use `--cc /path/to/cc` if needed; GNU readelf
must be available. No test init or initramfs is ever published. Static
checks run on both the init and the final kernel copy.

The probe requires a new run ID, reads the final manifest and every
declared payload's size/hash, and refuses unexpected files. It boots a
private copy, not a writable image in the build tree. A fresh random
challenge goes in the private initramfs, **not** the kernel command line.
A passing receipt needs the matching kernel mode/count line, a reply from
guest PID 1 with the actual online CPU mask, and orderly power-off with a
zero exit. Failure or a blocked host check creates no passing receipt.
Runs have a 60 s deadline and 2 MiB console cap. Inspect `console.log`
on a completed boot. Failed run IDs are not reusable.

Keep the exact run identifier from the trusted caller. Verification checks
its request, completed result, log hash and challenge against the same
manifest pin, final image digest, mode and requested CPU count. It repeats
the artifact checks and parses the guest observation again. Keep the state
directory mode 0700. Local evidence is trusted only within that account;
it is not a remote attestation, nor does it withstand a writer who owns
the directory. An eventual release step must bind the expected workflow
run/attempt and lane to this unique ID at launch, import only a trusted
job's result, and cover its evidence with the release signature.

`verify` prints the original manifest plus `boot_requirements`; it never
adds a field to `artifact.json`. Do not redirect its output into the
packaging tree: even unreferenced files there become release assets.
Only the observed mode gets a count. The default stays `uml-ptrace`;
an SMP seccomp pass does not prove a ptrace pass. `cpu_isa_level` is
`unknown`: booting once proves no minimum ISA. Both UML modes are
trusted-workload-only for this bare launch. There is no promise about an
external sandbox. This proves only a CPU/mode smoke boot, not a full
release check, workload isolation or throughput.

For a saved preview, run `python3 -I kernels/linux/boot-preview/contract.py PREVIEW.json`
to check the wire contract independently. This does not establish a host fit or trust.

The [schema and cross-field checks](../tests/boot-requirements/README.md)
are part of `scripts/check.sh manifests`. Release adoption is a separate
change and requires a compatible strict reader in podcrates and its
pinned consumer in podvm.
