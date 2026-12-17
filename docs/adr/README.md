# Decisions

An Architecture Decision Record (ADR) states one decision this repository made, why it
made it, and what it accepts as a result. The record is the place a future reader checks
before re-opening a settled question.

## Index

| Number                                                                | Title                                                                          | Status                                                                                  |
| --------------------------------------------------------------------- | ------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------- |
| [0001](0001-homebrew-taps-stay-mutable.md)                            | Homebrew taps stay mutable                                                     | Superseded by [ADR-0015](0015-homebrew-taps-are-immutable.md)                           |
| [0002](0002-no-claude-hardener.md)                                    | Claude Code gets no hardener                                                   | Superseded by [ADR-0005](0005-pi-only-harness.md)                                       |
| [0003](0003-accepted-homebrew-writable-risk.md)                       | The Homebrew writable-prefix finding is accepted                               | Superseded by [ADR-0016](0016-homebrew-prefix-stays-writable-bounded-at-the-account.md) |
| [0004](0004-build-as-user-activate-as-root.md)                        | Build as the user, activate as root                                            | Accepted                                                                                |
| [0005](0005-pi-only-harness.md)                                       | One harness, pi, with the model as the only variable                           | Accepted                                                                                |
| [0006](0006-homebrew-is-additive.md)                                  | Homebrew is additive, and this repo owns only the dev environment              | Accepted                                                                                |
| [0007](0007-engineering-principles-are-skills.md)                     | Engineering principles are skills, indexed by a local router                   | Accepted                                                                                |
| [0008](0008-vscode-owns-its-settings.md)                              | VS Code owns its settings.json; a rebuild only seeds it                        | Accepted                                                                                |
| [0009](0009-crew-tooling-is-nix-owned.md)                             | The crew tooling is Nix-owned, and firstmate is the one mutable tree           | Accepted                                                                                |
| [0010](0010-crew-runs-in-one-vm.md)                                   | The crew runs in one VM, and nothing from the host is mounted                  | Accepted                                                                                |
| [0011](0011-mini-host-lane-is-trusted.md)                             | The mini's host lane is trusted, and the VM is the boundary for untrusted work | Accepted                                                                                |
| [0012](0012-ponytail-skill-for-lazy-dev-mode.md)                      | Ponytail skill for lazy senior dev mode                                        | Superseded by [ADR-0014](0014-ponytail-skill-is-removed.md)                             |
| [0013](0013-graphify-is-a-crew-tool.md)                               | Graphify is a crew tool, and the graph is read-only for agents                 | Accepted                                                                                |
| [0014](0014-ponytail-skill-is-removed.md)                             | The ponytail skill is removed                                                  | Accepted                                                                                |
| [0015](0015-homebrew-taps-are-immutable.md)                           | Homebrew taps are immutable, and activation never upgrades                     | Accepted                                                                                |
| [0016](0016-homebrew-prefix-stays-writable-bounded-at-the-account.md) | The Homebrew prefix stays writable, bounded at the account                     | Accepted                                                                                |
| [0017](0017-personal-values-per-host-overlay.md)                      | Personal values stay a gitignored file, with a per-host overlay                | Accepted                                                                                |
| [0018](0018-remote-access-is-declared-and-checked.md)                 | The mini's remote-access doors are declared and checked, not just switched on  | Accepted                                                                                |
| [0019](0019-the-checks-gate-runs-on-linux.md)                         | The checks gate runs on Linux, and a Mac is no longer in its path              | Accepted                                                                                |
| [0020](0020-model-policy-warning.md)                                  | A model-policy warning at every boundary, judged from generated data           | Accepted                                                                                |

The table lists exactly the records in this directory. A new ADR adds its own row in the
same change, and an ADR that is superseded updates both its own status line and its row.

## Status

A status line says where the record stands today, in one of three shapes:

- `Proposed` - written, not yet adopted.
- `Accepted` - in force.
- `Superseded by ADR-NNNN` - no longer in force; the named record replaces it. The
  superseded record stays in place, because it still explains why the older rule existed.

An accepted record may also carry `Amends` or `Amended by` to link records that scope the
same area without replacing each other.

## Writing one

Copy [0000-template.md](0000-template.md) to the next number in sequence,
`NNNN-short-slug.md`, fill it in, and add its row to the index. Do not invent a decision
here: record one that was actually made, and name the check or invariant that keeps it
true. An ADR is not edited to reflect a new decision; write a new one and mark the old one
superseded.
