# T-085: wire contract for a private preview

[PodOS #44](https://github.com/PodUtils/podos/issues/44),
[Podcrates #327](https://github.com/PodUtils/podcrates/issues/327),
[Podvm #814](https://github.com/PodUtils/podvm/issues/814).
No release tag carries the new object yet. The
[local producer](../../boot-preview/README.md) can emit it on stdout for
a verified UML run. The other targets here are **contract fixtures**,
not runtime evidence or code that writes a released manifest.

## Shape

`boot_requirements` is optional for a legacy manifest. When present it
is a non-null object only on a bootable Linux kernel, with exactly the
six required keys below. No LKL (despite its shared writer), image,
hypervisor, unkernel or set manifest carries it. Keep the existing arch,
target, file names, roles and PVM host notes. Determine PVM L1 and L2 by
target plus `kernel`; distinguish the L1 image and header `package` by
file name. All three UML targets keep the existing `bench` role.

| Key | Wire type and interpretation |
| --- | --- |
| `cpu_isa_level` | String. Closed across this preview: `unknown`; `x86-64-v1` on x86/um only; `armv8-a` on arm64 only. It refers to the processor executing the kernel (guest CPU under TCG), not the physical TCG host. Unknown means a reader **must not declare an ISA fit**. The local producer emits unknown, not an inferred minimum. |
| `mode` | String, the target's declared default. Not the mode used by a convenient boot test. Closed labels: `host`, `kvm-guest`, `pvm-guest`, `tcg-guest`, `uml-ptrace`, `uml-seccomp`. Target/arch combinations appear in `schema.json`; the allowed modes and defaults are in `boot-preview/contract.py`. |
| `modes` | Nonempty array with at most one row per mode. Each row has exactly `mode`, `isolation_grade`, `ncpus_verified` with the same types as the top-level fields. The default must be present. Membership declares a supported mode, **not** a successful boot. |
| `isolation_grade` | String: `none` (host; no guest boundary), `trusted` (trusted workloads only), or `untrusted` (eligible only under an independently enforced launcher policy). Must equal the default row. Neither PVM nor this bare UML launch qualifies as an untrusted sandbox. |
| `ncpus_verified` | Strictly increasing array of distinct positive integer observed online counts, each at most the original `vcpus_max`. Same as the default row; never a union or a range. An empty list means no evidence in this preview for that mode. |
| `static_release_compliant` | Boolean. True only after checking the applicable shipped target programs. False is a valid producer value but a consumer refusal. An old manifest without the object is unknown, not compliant by default. |

Reject unknown keys in the object and its rows, duplicate modes, mismatched
default aliases, impossible counts and unknown enum/target combinations.
The JSON Schema validates the overlay; the executable tests exercise its
cross-field rules. Base-manifest and signed-payload validation remain
necessary. Field values in `examples.json` are synthetic.

The signed configs from [podos-20261209-fdc1262](https://github.com/PodUtils/podos/releases/tag/podos-20261209-fdc1262)
record POWER8 and z196 compiler targets, generic LoongArch64 with a
soft-float kernel ABI, and RISC-V generic C `rv64imac` versus assembly
`rv64imafdc`. They do not establish a runtime minimum for a complete
image. These four TCG targets accept **only unknown** in this contract.
Keep target-specific host constraints, including `pvm-host.host_notes`.

## Compatibility and rollout

Podvm beta.45 and main at e7fa911 pin podcrates v0.93.0 (0868436). That
reader checks the manifest pin, rejects unknown fields during deserialization,
then checks its kind and file roles. The original Rust reader accepted
all 13 signed Linux/LKL manifests of podos-20261209-fdc1262, and refused
both `boot_requirements: null` and a populated example. Podvm's adjacent
manifest search can skip an unparseable file instead of surfacing that
as the reason for an unknown driver set.

Before publishing: implement the strict optional object in podcrates
(including unknown ISA and per-mode eligibility), test acceptance of old
and private previews and refusal of malformed ones, update the podvm pin
and test its caller. After that, integrate **trusted, attempt-bound**
evidence at release packaging for each supported mode and static policy.
A PVM L2 image tested under TCG is not a PVM boot. A host module load is
not an L2 CPU receipt. Give #44 a first tag only after a real signed
release is verified; neither merging this slice nor a local pass is one.

## Tests

```sh
sh scripts/check.sh manifests
```

Requires Python 3, readelf and a static-capable C compiler. The standard-library
reference reader and all receipt tests run unconditionally. With `python3-jsonschema`,
the same tests additionally validate against the independent Draft 2020-12 overlay. Set `POD_RELEASE_LEGACY_SCHEMA` to the local v0.93.0
`schemas/podos-artifact.v1.schema.json` for additional legacy-schema
checks. Tests run the actual manifest writer, release asset flattener and
set generator/verifier on temporary data. The gate does not need a kernel,
network, root, or a host that permits UML; the boot is simulated there.
Use the private producer instructions for the independent live check.
