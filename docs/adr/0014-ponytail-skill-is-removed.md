# 0014. The ponytail skill is removed

- Status: Accepted
- Date: 2026-12-07

## Context

[ADR-0012](0012-ponytail-skill-for-lazy-dev-mode.md) vendored the **ponytail** skill
(https://github.com/dietrichgebert/ponytail) into the shared skills directory so every agent
on every host saw it. The captain has since decided it should not be part of this stack. The
capability it aims at - prefer deletion over addition, skip the abstraction you do not need -
is already carried by the engineering principles in this repository
([ADR-0007](0007-engineering-principles-are-skills.md)), which apply to every agent and task
regardless of which skills are installed.

## Decision

Remove the ponytail skill entirely: its directory under `home/.agents/skills/` is deleted, so
the one-level-deep symlinks into `~/.agents/skills` and `~/.claude/skills` have nothing left to
point at. Nothing in `home.nix` or any other Nix file names the skill, because every directory
under `home/.agents/skills/` is linked wholesale, so the deletion is the whole uninstall and no
Nix change accompanies it.

The decision is recorded here rather than by deleting [ADR-0012](0012-ponytail-skill-for-lazy-dev-mode.md):
this repository's convention is that a reversed record stays in place and is marked
`Superseded by ADR-NNNN`, so the reason it once existed is still readable.

## Consequences

- No host installs the skill after its next rebuild. Until then, the existing
  `~/.agents/skills/ponytail` and `~/.claude/skills/ponytail` symlinks dangle, which costs
  nothing at runtime; a rebuild removes them.
- The vendored-skills lists in `README.md` and `docs/README.md` no longer name it, so neither
  points at an upstream repository this repository does not carry.
- Lazy-dev guidance is not lost. The engineering principles remain the layer that every task
  loads, per [ADR-0007](0007-engineering-principles-are-skills.md).
- Deleting the retired record outright was considered and left undone; that is a one-line
  change if a future reader would rather not keep the history.

## Checks

`scripts/check-docs.sh`, run by `.githooks/check --all`, fails when a tracked Markdown file
names a repository path that does not exist, so a surviving pointer to the removed skill
directory breaks the gate. No automated check can prove an agent does not remember the skill;
the absence of a live reference in `git grep` is what a human re-checks.
