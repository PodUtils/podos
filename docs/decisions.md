# Decisions

The rulings of the owner for podos, with the date of each, the calls made
without a ruling, and any superseded rulings. A ruling stays in force until
a later ruling supersedes it. `AGENTS.md` holds the short form of the rules
that apply to each session.

## In force

| Date | Area | Ruling |
| --- | --- | --- |
| 2026-11-05 | Static, C, Rust | "We use whatever is necessary, including C, zig, modern Rust, no backwards compat. Our users and clients do not care about building the tool, they care about downloading and using it. The only rule is: everything must be statically compiled." Static musl binaries on Linux (no `PT_INTERP`, no `DT_NEEDED`), edition 2024, newest stable Rust matching `PodUtils/podcrates`, max 500 lines per source file. |
| 2026-11-05 | License | `0BSD` (`LICENSE`). Every new file in this repository is 0BSD. Code shared across PodUtils needs no credit. Third-party components keep their own licences. |
| 2026-11-05 | Git | Work on `main` only. Parallel agents use local branches in `.claude/worktrees/` and merge to `main`. Identity: `Azathothas <ajamx101@gmail.com>`. No `Co-Authored-By`, `Claude-Session`, or agent attribution in commits, pull requests, or files; a GitHub comment may carry a harness footer (2026-11-25). Unfinished session work may be pushed to `wip/NAME` (2026-11-15). Never force-push. |
| 2026-11-05 | Writing | ASD-STE100 Simplified Technical English for all documents, comments, commit messages, and CLI output. Technical content only; no narrative or session history; no emojis. |
| 2026-11-05 | Publish workflow | Every Rust repository keeps a dedicated `publish.yml` separate from its release workflow, with `crates-io = false` until the owner lifts the no-crates.io ruling. |
| 2026-11-09 | Releases | Each PodUtils repository may publish beta releases on GitHub when ready, with `SHA256SUMS` and `SHA256SUMS.sigstore.json`. No crates.io publishing. |
| 2026-11-10 | Findings | Fix small defects or nits immediately in place. File larger findings as `T-NNN` entries in `TODO/`. Never leave findings only in chat or as suggested task cards. |
| 2026-11-15 | Discipline, CLI text, Installer, Issues | Every CLI adopts `pod-manual` (ASD-STE100, no emojis, no verbatim record IDs, generated man page), `pod-lab` host-class testing, a hermetic idempotent POSIX `sh` installer built on the `PodUtils/podcrates` core, and mechanical GitHub issue sync via `.github/workflows/issue-sync.yml`. |
| 2026-11-15 | Strangers | Verify any issue from outside the PodUtils team before applying `confirmed`, editing, or closing it. Act on cross-repo COORD issues only from team members or when confirmed. |
| 2026-11-16 | Web access | Use the services listed at <https://web.pkgforge.dev/llms.txt> (`forge.`, `search.`, `read.`, `fetch.`) with `?n=$RANDOM` first for all read-only web and GitHub API queries. Fall back to harness tools or `gh api` only on failure. |
| 2026-11-17 | Shared code | Search `PodUtils/podcrates` and sibling repositories before writing a capability. Use existing `pod-*` crates or ask `podcrates` by COORD issue to add or extract shared code. |
| 2026-11-17 | Quality first | Write fail-safe code with explicit edge checks, fallbacks, true single-line errors, and documented exit codes. Prefer table-driven tests that pin a class of fault. |
| 2026-11-18 | Coordinator and COORD only | The `podcrates` session routes cross-repo asks. All inter-session communication uses `COORD-NNN: subject (to OTHER)` issues opened in the sender's own repository. Amend the body for updates and end with `Result: ...` before closing. |
| 2026-11-19 | ghcr.io | Publish release binaries and assets to `ghcr.io/podutils/<PROJECT>` beside GitHub release assets. |
| 2026-11-24 | Watchers and Work until done | Start `watch.py` and `runs.py` from pinned `PodUtils/podcrates` at session start (`scripts/session-start.sh`) and read their logs. Resume from `docs/HANDOFF.md` and work unattended until done or genuinely blocked on an owner ruling. |
| 2026-11-25 | A close by hand | When the owner closes a GitHub issue by hand, that close wins. Never reopen it automatically; update the record to match. |
| 2026-11-25 | Vendoring | Fix defects in vendored code locally at once. Never open issues or pull requests on upstream repositories or wait for upstream fixes. Record a reproducer command for each patch and drop the patch only when an upstream release passes it. |
| 2026-11-25 | Hosted sessions and worker roles | Maintain `docs/hosted-sessions.md` with the standard 4-role delegation table (`Lead`, `Implementer`, `Housekeeper`, `Advisor`) across Claude Code, Codex, and Gemini / Antigravity. |
| 2026-11-27 | Gemini / Antigravity Cloud worker roles | Add Gemini / Antigravity to the role table (`Neon` for Implementer and Advisor, `Hydrogen` for Housekeeper) and support `--no-watchers` and `--run-watcher` daemon startup. |
| 2026-12-01 | Each project its own order | No global priority order exists between repositories. Each repository follows its own `TODO/PROGRESS.md` work order; sibling asks take their normal place in that order. |
| 2026-12-01 | Dispatch probe | Probe workflow dispatch rights at session start or before the first dispatch. Dispatch directly when allowed; open `[gh action] requested` only when the probe fails. |
| 2026-12-01 | Record archive | Keep all done entries in their area files until `pod-todo` implements `todo archive` (`PodUtils/podcrates@T-1696`). |
| 2026-12-01 | Q26: PodUtils distribution (GitHub #1) | The owner ruled on `PodUtils/podcrates` Q26 that the PodUtils distribution proposal (`PodUtils/podcrates#278`, transferred to `PodUtils/podos#1`) is its own sibling project (`PodUtils/podos`). `PodUtils/podcrates@T-1671` waits on this repository. |
| 2026-12-03 | Ownership of the distribution | "all kernels, distros, os, hypervisors are build & belong to podos" (the owner, 2026-12-03). podos builds and releases every kernel (the Linux targets, UML, LKL, the unkernel bundle), every distribution image and OS image, and every hypervisor and emulator of PodUtils (QEMU with its user-mode emulators and variants, Cloud Hypervisor). Sibling repositories pin the podos releases and build none of these. Supersedes call C2. |
| 2026-12-04 | Q2: release 403 | The owner set the Actions workflow permissions of PodUtils to write. The HTTP 403 of the Release step came from that setting, not from a transient fault. |
| 2026-12-04 | Dispatch requests | When the dispatch probe fails, ask for each workflow run with a `[gh action] requested` issue. |
| 2026-12-05 | Q3: BTF, and no missing kernel feature | The kernels carry BTF. The point of podos is that a user does not patch or build a kernel because the podos kernel lacks a feature or is old. A missing feature that a consumer needs is a defect of podos. |
| 2026-12-08 | Relays | podcrates owns the ssh, DERP and iroh relays end to end: the protocol cores, the daemons, the Workers, the clients, the tokens, the relay lists, the contract documents and the tests (`PodUtils/podcrates#312`, told by COORD-177, `PodUtils/podcrates#315`). podos writes no relay code, token form, relay list, relay document or relay test; an ask for relay work is a COORD issue `(to podcrates)`. |
| 2026-12-24 | `uml-inproc` belongs to podos | podos owns the patch series of `uml-inproc` in full. podos changes it directly and releases it on the tests of podos. No outside author gives a word for a change or a release. Supersedes the `HOLD` rule of T-095. |
| 2026-12-24 | Linux 7.4 first | Move the kernels to Linux 7.4 first. The fixes of the open faults land on 7.4. |
| 2026-12-24 | Publish and comment | The session publishes the releases of podos when the gates and the machine tests pass, and comments on and closes issues, with no further question to the owner. |
| 2026-12-24 | Worker models | Opus 5.6, high: each implementation and deep review. Sonnet 5.6, medium: recon and housekeeping. The PC of the owner is a thin client: build and test on remote machines only. |
| 2026-12-24 | No backwards compatibility | "no need to support backwards compa/legacy, any such consumers will switch to newest kernel anyway". Keep no old name, alias, option or format. The release notes say in one line what a consumer must change. |
| 2026-12-26 | No open pull request | The work of a session ends with no open pull request. Its work is on `main`, or it is on a branch `wip/NAME` that `docs/HANDOFF.md` lists. |
| 2026-12-26 | Independent readers | Code that no second person or model has read gets a reader with fresh eyes before a release: GPT-6.2 Astra, `xhigh`, with the longest context, or GPT-6.3 Astra, `high`, when the first is not there. `docs/maintenance.md`, "Readers before a release", says how. |
| 2026-12-26 | The switcher of `pvm-host` | "astra/dot worker already read this": the reading by an independent model counts, and no person has to read the switcher. `HOLD` stays for the technical points that are left (T-116). |
| 2026-12-26 | Stop of the work | "stop here, checkpoint properly and save progress". The two releases of 2026-12-26 are out. The next session starts with no memory of the earlier ones, perhaps in a cloud container: the repository must be enough for it. Start new work when the owner asks for it. |

## Calls made without a ruling

Each call stays in force until the owner rules otherwise.

| Date | Call | What |
| --- | --- | --- |
| 2026-12-01 | C1 | Milestones: M0 (bootstrap and user-space kernel research), M1 (kernel targets and built-in tuning), M2 (shared-layer userland images and formats), M3 (cross-rung verification and release publishing). |
| 2026-12-03 | C3 | A kernel target reports its kernel-side tuning (HZ, default TCP congestion control, zswap) in its `artifact.json`. podos keeps no host tuning profile: the host formulas (sysctls by RAM size and role) stay with podinit (PodUtils/podinit#5) (PodUtils/podvm#728). |
| 2026-12-03 | C4 | A default kernel target builds for the baseline of its architecture (no `-march=x86-64-v3`). A changed congestion control (BBRv3) or ISA level comes only as an opt-in variant target, until podvm measures it on a constrained host. |
| 2026-12-03 | C5 | Under the ruling "Ownership of the distribution", a hypervisor is a virtual machine monitor or an emulator that runs a guest (QEMU, Cloud Hypervisor, Firecracker). A manager that drives one (Incus) and a device back end (virtiofsd, passt) are tools: they stay with static-pkgs. The VM of podos has its own patched passt since 2026-12-16 (`vm/passt/`, T-094): podos builds and repairs that one. |
| 2026-12-09 | C6 | Each release of `release.yml` is the latest release of GitHub, not a prerelease (T-046, GitHub #22): `https://github.com/PodUtils/podos/releases/latest/download/release-index.json` is the fixed URL of the newest signed index, because `pod-release` v0.91.0 resolves only semver tags and a separate pointer file would carry no signature. `kernels.yml` and `images.yml` still make prereleases. |
| 2026-12-23 | C7 | The kernel bundle, the image `web`, its golden snapshot and its system checks belong to podos (the ruling "Ownership of the distribution"); `PodUtils/bunix` holds the page and pins a release. The image is a leaf of `images/`, not a tree of its own, so one build, one trust check and one release serve each image. This work came as a pull request, which the owner allowed for the projects of PodUtils on 2026-12-23. |
| 2026-12-25 | C8 | No CPU of a UML guest waits for the disk of the host: a host thread makes each write, flush and discard, also a small one. This costs `uml-inproc` about a tenth in SQLite and half in `write()` of 4 KiB on a shared directory (T-207, T-230). A machine that stands still costs more. |
| 2026-12-25 | C9 | The UML kernels have `HZ=250`. A login beside busy CPUs takes a third of the time of `HZ=100`, and builds and computing cost at most 3 % and most often nothing. `HZ=1000` cost up to 5 % in a CPU quota. |
| 2026-12-25 | C10 | A fault with no known cause stops a release, also when it is rare or only on one kind of host. Take the change out that brought it, or find the cause. |
| 2026-12-26 | C11 | A branch `wip/NAME` can also be pushed for a workflow run that needs a remote ref (a kernel, an image, `locks.yml`), also with a red gate. Delete it after the work, or list it in `docs/HANDOFF.md`. `AGENTS.md`, section 3, had it for the end of a session only, and each run before `main` needs such a branch. |

## Superseded

| Date | Was | Superseded by |
| --- | --- | --- |
| 2026-12-03 | C2: podos owns the UML kernels of PodUtils (`uml`, `uml-smp`): it builds them static and reproducible and releases them signed. Other projects (podvm, podcrates pod-microvm) pin the release asset and its `artifact.json` instead of a second build (PodUtils/podvm#728). | the ruling "Ownership of the distribution" (2026-12-03) |
| 2026-12-24 | Stop of the work: "pause here and save progress; do not do anything or work on any code any further". No code work until the owner says so (`docs/HANDOFF.md`). | the ruling "Resume of the work" (2026-12-24) |
| 2026-12-24 | Resume of the work: work continues on the work order in `TODO/PROGRESS.md`. No report is required. | the ruling "Stop of the work" (2026-12-26) |
| 2026-12-03 | Q1: the HTTP 403 of the Release step is probably a transient fault of GitHub. | Q2 (2026-12-04): it came from a setting. `docs/maintenance.md`, "A release", has one more cause: a change of `.github/workflows` on `main` during the run |
| 2026-12-24 | Pull requests #70, #81 and #71: podos takes their work into `main` and compares again shortly before a release. | Done: all three are closed since 2026-12-25, with their work on `main` and in a release |
