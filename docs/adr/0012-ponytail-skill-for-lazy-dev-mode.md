# 0012. Ponytail skill for lazy senior dev mode

- Status: Superseded by [ADR-0014](0014-ponytail-skill-is-removed.md)
- Date: 2026-12-03

## Context

The team requested a skill that makes AI agents think like "the laziest senior dev in the room" - solving problems with the least code possible, avoiding unnecessary abstractions, and preferring deletion over addition. This aligns with the engineering principles in this repo (ADR-0007).

## Decision

Add the **ponytail** skill (https://github.com/dietrichgebert/ponytail) to the shared skills directory, in the `ponytail` directory under `home/.agents/skills/`, so it is available to the first mate and to crew mates on the two macOS hosts. The skill is a single `SKILL.md`, vendored unedited from upstream at commit `ebd8654c2c627f721eb8f9c0d1bd4090a29f9e10`.

The Linux guest does not link `home/.agents/skills` yet, so crew mates inside the VM do not get this skill. Wiring the guest is a separate change.

## Consequences

- Agents using this skill produce more minimal, focused changes.
- The skill is available on `primary` and `mini` through the shared skills directory, with no change to `home.nix`.
- No additional dependencies or runtime requirements.
- To update, re-copy `SKILL.md` from the pinned upstream commit and bump the commit recorded here and in the README's vendored-skills list. The file stays unedited, per ADR-0007.
