# T-085: proposed wire fixture, not release metadata

This directory proposes a reader contract for PodOS #44, Podcrates #327 and
Podvm #814. Nothing imports it at build, dist or publish time. The example
CPU counts, isolation policy and static checks are synthetic; do not use
them to qualify a real kernel. No tag implements this contract.

## Shape and scope

Add an object `boot_requirements` only to bootable Linux target manifests
that contain the `kernel` role, not to LKL (a library that uses the same
writer), hypervisor/tool builds, images, unkernel bundles or set descriptors.
Existing fields, roles, host notes and asset names do not change. In
particular, use the target plus `kernel` for each PVM image, and the
`linux-image-` or `linux-headers-` file with role `package` for L1.
There is no new PVM role. The three UML targets retain `bench`.

| Field | Wire meaning |
| --- | --- |
| `cpu_isa_level` | String. Minimum ISA of the processor executing the kernel, not the CPU of the machine running the build. This fixture covers only today's baseline x86 (`x86-64-v1`, including `arch=um`) and AArch64 (`armv8-a`) candidates. Keep kernel `arch` values unchanged. |
| `mode` | String. The default declared launch mode; never replace it with the mode used by a convenient smoke test. |
| `modes` | Nonempty array, each mode once: `{mode, isolation_grade, ncpus_verified}`. The closed labels are `host`, `kvm-guest`, `pvm-guest`, `tcg-guest`, `uml-ptrace`, `uml-seccomp`. Listing a mode says it is intended, not that this release tested it. |
| `isolation_grade` | String. The default mode's grade; the per-mode grades are authoritative for other modes. `none`: no guest boundary (host); `trusted`: use only for trusted workloads; `untrusted`: eligible for untrusted workloads only under an independently enforced launcher policy. Do not upgrade a workload from this label alone. |
| `ncpus_verified` | Array of strictly increasing positive integers bounded by the existing `vcpus_max`. Identical to the default mode's counts, **not** a union or a range. For any other mode use its row. `[]` means the release supplies no count evidence for that mode, not that it boots zero CPUs. |
| `static_release_compliant` | Boolean. Only true after applicable checks on the finished target's release payload pass. False is valid metadata but a refusal for podvm; an old manifest without the object is unknown, not implicitly compliant. |

Reject unknown keys inside this object and its mode rows, duplicate modes,
conflicting default values, out-of-range counts, unexpected target/arch
pairs and unrecognised enum values. The executable fixture checks
cross-field rules not expressible by JSON Schema. `schema.json` is an
overlay for manifests **with** the object; it does not replace validation
of the base schema or provide a complete host-fit policy.

The x86 and AArch64 names above are proposed wire labels, not a measurement
of the exact ISA of an existing binary. The four other TCG targets
(`riscv64`, `loongarch64`, `ppc64le`, `s390x`) deliberately fail this
preview. Record and review their actual ABI/ISA floors from the target's
merged configuration and compiler flags before extending the closed table.
Do not turn an emulator's test CPU (such as POWER9) into the minimum, or
compare an emulated guest ISA against the physical host CPU. The host's
additional PVM requirements still live in `host_notes`.

## What is missing before a release

1. Agree on the default-row aliases and per-mode counts with the reader;
   agree on the policies and CPU floor for every target. In particular an
   untrusted UML workload needs an outer sandbox. The conservative examples
   do **not** promise isolation for ptrace by itself. Retain trusted-only
   handling of UML seccomp and PVM. A TCG boot of the PVM L2 image does not
   qualify a PVM guest; loading the L1 module is not an L2 boot.
2. Add a boot receipt at the end of each successful release check. Bind target,
   kernel identity, actual mode and observed online guest CPU count to the
   released image. `all` boots before dist, but `dist` alone does not.
   Dist strips ELF files: bind the checked and shipped identities across
   that transformation, not just the target name. Ignore absent, stale,
   skipped and failed checks. A requested `-smp 2`, `CONFIG_NR_CPUS` or
   optional UML four-CPU test is not a receipt. A standalone dist without
   current proof must not populate counts from old work directories.
3. The dist checks of host-executable UML and header-package programs are
   evidence for static compliance. For a kernel image `linking: none` is
   normal, not a failed static test or by itself proof for a whole package.
   Use the actual dist results for the shipped file set, including packages.
4. Once schema and target policies are agreed, give podcrates a candidate
   example for the strict reader, test old and new fixtures, then coordinate
   the pinned consumer and first publishing tag. Add the actual tag to #44
   only after published assets verify. Do not retag old releases.

## Reproduce (no network or boot)

Run from the repository root with Python 3 and the test-only Python
`jsonschema >=4.18` package available:

```sh
python3 kernels/linux/tests/boot-requirements/test_contract.py -v
```

With a local copy of podcrates v0.93.0's
`schemas/podos-artifact.v1.schema.json`, set `POD_RELEASE_LEGACY_SCHEMA`
to that file to additionally check that unmodified manifests pass the
released schema while the new field is rejected. The tests run the actual
PodOS manifest writer, release-asset flattener and set generator/verifier
on temporary synthetic files. They check roles and SHA256SUMS, including
a tamper rejection. They do not run a kernel, prove isolation or check CPU
performance. No other repository needs to change to run the fixtures.
