# Adding a skill

A skill is a directory under `home/.agents/` with a `SKILL.md` inside. `modules/home/home.nix` links
every directory it finds, one level deep, into `~/.agents/skills` (pi and Copilot) and
`~/.claude/skills` (Claude Code). Adding a skill is adding a directory - no edit to
`modules/home/home.nix`.

## Where it goes

Pick the directory by who should get the skill:

| Directory                      | Reaches                                      |
| ------------------------------ | -------------------------------------------- |
| `home/.agents/skills/`         | every machine: `primary` and `mini` (shared) |
| `home/.agents/skills-primary/` | `primary` only                               |
| `home/.agents/skills-mini/`    | `mini` only                                  |

The host comes from the configuration name in `flake.nix`, not from the environment, so CI
evaluates both host directories. A skill name must be unique across all three directories;
`modules/home/home.nix` asserts this and fails the build on a duplicate.

The Linux guest does not link `home/.agents/skills` yet, so a skill here does not reach crew
mates inside the VM. That wiring is a separate change.

## The shape

```
home/.agents/skills/<name>/SKILL.md
```

`SKILL.md` starts with YAML frontmatter:

```markdown
---
name: <name>
description: "<what it does>. Use when <the trigger>."
---

<body>
```

- `name` must equal the directory name.
- `description` is the only text a harness sees before loading the skill. State what the skill
  does and when to use it, in one or two sentences. This is what makes the skill auto-load, so
  write the trigger explicitly ("Use when the user asks to ...").
- Add `user-invocable: true` only if a human should be able to type `/<name>` to run it.
- The body is the instructions the agent follows once the skill loads.

## First-party or vendored

**First-party** (you write it): put the directory in place and you are done. Keep it
self-contained; do not reach into another skill's files.

**Vendored** (copied from another project): the file stays byte-for-byte close to upstream, so
the next re-copy does not lose local edits. That means:

- Do not edit the body, the frontmatter, or add sections. If you need a local note, put it in
  the ADR or the crew guide, not in the file.
- Record the upstream URL and the exact commit in the vendored-skills list in
  [the crew guide](guides/crew.md). Pin a commit, never a branch.
- To update, re-copy from the pinned commit and bump the commit in the crew guide and in the
  ADR that introduced the skill.

`.githooks/check` skips `home/.agents/skills/*` from the formatters and linters, so a vendored
file is not reformatted. A first-party skill is skipped too; format it by hand to match the
repo.

## Record the decision

A skill that is not obvious from the code gets an ADR in `docs/adr/`, numbered after the last
one, with `Status`, `Date`, `Context`, `Decision`, and `Consequences`. Add a row for it to the
ADR table in [the adapting guide](guides/adapting.md). See
[ADR-0007](adr/0007-engineering-principles-are-skills.md) for how
skills are linked and [ADR-0013](adr/0013-graphify-is-a-crew-tool.md) for a vendored
skill.

## Checklist

1. Create `home/.agents/skills[-primary|-mini]/<name>/SKILL.md` with valid frontmatter.
2. `name` equals the directory name; the name is unique across the three directories.
3. Vendored: unedited, pinned commit recorded in the crew guide.
4. Non-obvious: an ADR plus a row in the adapting guide's ADR table.
5. Run `.githooks/check --all` and `./rebuild.sh`, then confirm the skill appears under
   `~/.agents/skills/<name>`.
