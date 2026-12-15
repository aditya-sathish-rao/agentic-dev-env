# 0019. The checks gate runs on Linux, and a Mac is no longer in its path

- Status: Accepted
- Date: 2026-12-15

## Context

`.github/workflows/checks.yml` ran its one job on `macos-latest`, and that job was the
gate a pull request reads before it merges. On 2026-12-15 it stopped producing a verdict
for nine open pull requests at once, and two of them merged with the job waived.

The job was not failing. It was never assigned a runner. Sampling every `checks` run the
API returns (67 runs, 2026-11-17 to 2026-12-15):

- 43 never got a runner: `steps: []`, `runner_name: ""`, no log blob, the pull request
  left with a red check that said nothing about the change.
- 34 of those ended 901-2547 s after they were created, with the job `cancelled` and the
  run `failure`. The floor is 15 minutes to the second. Nothing ran, so nothing failed;
  GitHub dropped the queued job.
- 8 were cancelled in under 500 s by `concurrency`, each with a newer run on the same ref
  created at the moment of cancellation. That is the concurrency group working as
  designed, and it has a different signature: the _run_ is `cancelled`, not `failure`.
- The last green run was 11:47Z on 2026-12-15; nothing after it acquired a runner.

It is a runner-acquisition failure, and it is not the three causes that leave a similar
trail. It is not a minute or spending cap: the repository is public, so hosted minutes are
not billed against a quota, and a cap fails immediately with an explicit billing message
in the log instead of silently disappearing after 15 minutes. It is not `concurrency`, for
the reason above. It is not a workflow fault: zero steps ran, and the same workflow file
and the same commit's Linux jobs (`gitleaks`, `guest`) succeeded seconds later.

The `crew-sandbox` repository had already written the same conclusion down in a comment on
its own CI job: "GitHub cancels such a job when it cannot acquire a runner, which leaves
the change with no verdict at all."

A gate whose failure mode is "no verdict" cannot be the gate. Every step of `checks` is
format, lint, test or _evaluation_, and both Darwin configurations evaluate to text on any
system, so the job does not need a Darwin builder to produce a verdict. One thing did stop
that from being true the first time the job ran on Linux: `modules/darwin/configuration.nix`
sets `nixpkgs.hostPlatform` to the platform of the machine evaluating it, so on the runner
the Mac's configuration was evaluated as a Linux-shaped stand-in of itself and nix-darwin's
Homebrew activation refused `mas`, a Darwin-only package.

## Decision

**The required gate runs on `ubuntu-24.04-arm`, never on macOS, and the checks that
genuinely need a Darwin builder are named instead of hidden.**

- `.github/workflows/checks.yml` runs on `ubuntu-24.04-arm`, named
  `checks (aarch64-linux)` so the pull request says which system produced the verdict,
  with `timeout-minutes: 30` so a stuck run fails loudly instead of holding a pull request.
  The runner architecture is not incidental: `flake.nix` defines `aarch64-linux` and
  `aarch64-darwin` only, and the hook builds the checks of the system it runs on, so an
  x86 runner would quietly have no checks to build. Add a system to `flake.nix` before
  changing the runner.
- `checks` in `flake.nix` is built for every system in that list rather than Darwin only.
  The rows in `checks/invariants.nix` compare settled values, so `aarch64-linux` asserts
  them with no Darwin builder in the closure; the message each row prints during a failure
  is stripped of store-path context so a Linux build never tries to realize a Darwin path
  to print a sentence about it.
- `lib/target-system.nix` is the one place that decides which platform a Darwin
  configuration is built for, and both users of `builtins.currentSystem` read it:
  `nixpkgs.hostPlatform` in `modules/darwin/configuration.nix` and the pi package in
  `lib/mk-darwin.nix`. Unset, it is the machine evaluating the flake, which is what a
  rebuild has always meant. The hook sets `AGENTIC_DEV_ENV_HOST_PLATFORM=aarch64-darwin`
  when it runs on a machine that is not Darwin, so the evaluation is the configuration the
  Mac will run and not a Linux-shaped stand-in of it.
- `graphify-grammars-load` stays Darwin-only. It is a build of the thing that breaks
  (ADR-0013), not a comparison of values, and the bug it covers is in the darwin wheels.
- `tests/home-links.test.sh` stays in the hook but only runs on a Darwin machine. The hook
  says so on a Linux run instead of counting a check that did not run.
- Two new invariant rows per host, `home-links-<host>-documented-posture` and
  `home-links-<host>-entry-shape`, assert what that test asserts at the level a Linux
  builder can see: `crew.liveLinks` matches the posture the guides promise, and every
  link-table entry settles to the shape that posture names (a derivation for a live link,
  a plain path for a store copy).
- `identity-guard.sh` and `tests/identity.test.sh` read the running account's home through
  `dscl`, then `getent`, then `id -P`. The hook runs in CI on Linux, where `dscl` does not
  exist; without the fallback the gate would refuse to evaluate at all.
- The concurrency group no longer cancels a run on `main`. A superseded pull-request run
  has nothing left to prove; a superseded run on `main` is the only record that commit was
  checked.

## Consequences

**What the required check proves.** Formatting, lint, the doc-path check, the identity,
pi-key-name, rebuild, verify-mini and tag-known-good tests, the `home-links` posture, the
evaluation of both Darwin configurations and of the guest's home, and every invariant row
in `checks/invariants.nix`, on `aarch64-linux`, in a few minutes, every pull request.

**What it deliberately does not prove.** Two things need a Darwin builder and no longer
run in CI:

1. `tests/home-links.test.sh` in full - it builds the four home-file entries per host and
   reads the store back to prove a live link is a symlink into the checkout and a store
   copy holds the file's bytes.
2. `graphify-grammars-load`, the build that imports four tree-sitter grammars in one
   process (ADR-0013).

Both still run in `nix run .#check -- --all` on a Mac, which is what `nix run
.#tag-known-good` requires before it creates a known-good tag. The gap is that a pull
request that breaks either of them is green in CI until a Mac runs the gate.

**What stays on macOS.** `crew-tools.yml` builds the pinned tool set for `aarch64-darwin`
and proposes bumps on `macos-latest`, and `update-lock.yml` proposes lock bumps there. Those
jobs are scheduled or path-filtered rather than part of every pull request, and a
pin-changing pull request still waits on that macOS job, which can be cancelled the same
way. Moving them is the same piece of work and none of it is in this decision: the darwin
pin build genuinely needs a Mac, so it would need the best-effort treatment `crew-sandbox`
gives its own macOS build workflow, which is not a required check and says so.

## Checks

- `.github/workflows/checks.yml` is the required job, and its comments state what it does
  not cover.
- `.githooks/check --all` is the same command locally and in CI; the Linux-only skip prints
  a line naming the check it did not run, and the Linux-only platform override is what
  makes the Darwin half of the same command mean the same thing there.
- `nix run .#check` on a Mac runs with `AGENTIC_DEV_ENV_HOST_PLATFORM` unset, so the gate
  and a rebuild agree on the platform. Set by hand on a Mac it would make a rebuild build
  for a platform that machine is not, so the hook sets it and nothing else should.
- `nix build .#checks.aarch64-darwin` and `nix build .#checks.aarch64-linux` build the same
  invariant rows, minus `graphify-grammars-load` on Linux.
- `docs/guides/day-to-day.md` states what CI proves and what it leaves to a Mac.
- A human re-checking by hand: changing a machine's `crew.liveLinks` posture means editing
  `docs/guides/day-to-day.md`, `documentedLiveLinks` in `checks/invariants.nix` and
  `tests/home-links.test.sh` together. Nothing makes those three drift loudly, so this one
  is prose, not a gate.
