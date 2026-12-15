# 0018. The mini's remote-access doors are declared and checked, not just switched on

- Status: Accepted
- Date: 2026-12-15
- Amends: [ADR-0011](0011-mini-host-lane-is-trusted.md)

## Context

ADR-0011 records how the mini is reached and what that trusts. Two gaps were left in it.

Only one door was declared. A reader of the tree saw key-only sshd, declared by the headless
module, and could reasonably conclude it was the machine's only way in. It is not: Screen
Sharing was switched on by hand on 2026-12-15 as the recovery path, and it authenticates with
the operator account's password - the same account whose login session holds the vault.

Neither switch was declared or checked. `scripts/verify-mini.sh` verified the tailnet, the sshd
auth configuration, automatic sign-in, the services and the guest, but a door switched off by
hand, or a rebuild quietly not restoring one, changed how the machine is reached without
anything failing.

## Decision

**Both doors are declared, and the health command fails when either disagrees with the
declaration.**

- `modules/darwin/remote-access.nix` declares `remoteAccess.remoteLogin` and
  `remoteAccess.screenSharing`, both defaulting to closed.
  `modules/darwin/configuration.nix` imports it, so every machine here declares its doors.
  Activation writes the declaration to `/etc/remote-access.conf`.
- `hosts/mini/default.nix` declares both open, which is the machine's state on 2026-12-15. The
  laptop keeps the defaults, because both are off there.
- `scripts/verify-mini.sh` reads that declaration and the machine. macOS keeps each door as a
  launchd job in the system domain and System Settings switches one on by loading that job and
  off by unloading it, so `launchctl print system/<label>` is the door's state: exit 0 with the
  job's block when it is open, "Could not find service" when it is shut. It answers a normal
  account, so the check needs no privileges. One line per declared door, and a door that
  disagrees fails in either direction: open but declared shut is a fault as much as shut but
  declared open.

Declaring is not managing. Nix switches neither door: the headless module enables sshd and its
key, but Screen Sharing's authorization lives in the authorization database rather than in a
file nix-darwin owns, and switching a recovery path off during a rebuild is how a headless
machine becomes unreachable. So the declaration is a policy assertion and the health command is
what enforces it.

Considered and not chosen:

- **Manage Screen Sharing in Nix.** It would need authorization-database state no nix-darwin
  module writes, and it would let a rebuild shut the recovery path.
- **Check both doors against expectations hardcoded in the script.** The machine's policy would
  then live in bash while the repository's statement of how the machine is reached lived in
  prose, and the two could drift with nothing comparing them.
- **Switch Screen Sharing off** so key-only SSH is the only way in. That removes the break-glass
  path the host-split plan keeps for a machine whose SSH or vault is broken. It is a separate
  decision.

## Consequences

- Key-only SSH is not the machine's only way in. Screen Sharing authenticates with the operator
  account's password, so the password door is weaker than the SSH door and is accepted only on
  ADR-0011's premise: the mini holds no personal data and every credential on it is scoped to it.
- The mini's state on 2026-12-15, which this record pins: on the tailnet as the device
  `mac-mini` (the earlier `m2-pro` device name is stale; the account is still `m2-pro`), key-only
  SSH works, that has never been proven after a reboot (tasks C2 and C3), and Screen Sharing
  authenticates with the operator account's password.
- A rebuild declares the doors but does not switch them. A rebuild onto a machine whose Screen
  Sharing was switched off makes `verify-mini.sh` fail, instead of reporting a healthy machine
  that now has one way in.
- The declaration reaches a machine at its next rebuild. Until then the health command reports
  FAIL for each door, because a machine that cannot state how it is reached has not been shown to
  be reached the declared way.
- The laptop declares both doors closed, which is true of it today. A person who switches one on
  by hand updates that declaration in the same change, or the health command says so.

## Checks

- `tests/verify-mini.test.sh` drives the real script with a stubbed `launchctl` and asserts one
  line per declared door: PASS when the machine agrees, FAIL when either side differs in either
  direction, FAIL when the declaration is missing or names a door the script does not know, and
  SKIP with the reason when `launchctl` answers that the job cannot be read. The fixture for an
  open door and for a shut one is a reading captured on the mini on 2026-12-15.
- `.githooks/check --all` runs that test through `nix run .#check`, and evaluates both hosts, so a
  declaration that stops evaluating fails CI.
- Every option carries a description, so the declaration is readable in the generated option
  tree (`checks.aarch64-darwin.option-descriptions`).
- Nothing checks that Screen Sharing authenticates with the account password: the authorization
  database is not readable without root, and a health run must not sit at a password prompt. A
  human confirms it by opening a Screen Sharing session and seeing which password it asks for.
