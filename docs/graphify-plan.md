# Graphify in the crew workflow

Status: Proposed. Nothing here is implemented yet.

## Goal

Before a first mate or crewmate starts work on a project, it has a code graph for that project,
and when it searches the codebase it queries the graph before grepping. On every machine
(`primary`, `mini`, the guest) and under every harness (pi, Copilot, Claude Code).

## Assumptions

1. **`latest-main` means the branch `work/latest-main`**, which is checked out and clean, four
   commits ahead of `origin/main`. This plan does not switch branches.
2. **"All agents" means pi and everything that reads `~/.agents/skills`, not the VS Code
   extension.** The VS Code extension and Graphify Cloud are front ends to a hosted MCP server.
   A crewmate in the guest has no model key and default-deny egress, so the only form that
   reaches every actor is the open-source CLI (`graphifyy`), which is local tree-sitter AST,
   no key, no network.
3. **Projects are other repositories.** Firstmate rule 1 forbids it writing to projects, so the
   "use the graph" rules must be user-global, and the committed graph has to be the project's
   own choice. This repo cannot install rules into projects for them.
4. **Python comes from nixpkgs** (3.13, inside graphifyy's 3.11.5 to 3.14 range), and tool
   bytes are owned by Nix per [ADR-0009](adr/0009-crew-tooling-is-nix-owned.md). No `uv tool`
   or `pipx` install: it would be unmanaged drift on three machines and unreachable inside the
   guest, whose egress allowlist names no PyPI host.

## Decision

**Pin `graphifyy` in the crew-tools seam, vendor its agent skill into `home/.agents/skills/`,
and add one rule to the global `AGENTS.md`. Build the per-project graph with the CLI, not with
`graphify install`.**

Why the crew-tools seam and not a per-project install: `flake.nix` already appends the whole
`nix/crew-tools` package set to the guest's `extraPackages`, and `home.nix` already installs it
for both hosts. One pin therefore puts the same binary on `primary`, `mini` and the guest with
no second mechanism. That is what makes this a workflow change rather than three machine-local
installations.

Why the vendored skill and not a per-project `graphify install`: `graphify install --project`
writes a `## graphify` section into a project's `AGENTS.md`, and firstmate owns that file
(`bin/fm-ensure-agents-md.sh`). Vendoring the skill into `home/.agents/skills/graphify` is the
documented pattern in [adding-a-skill.md](adding-a-skill.md), links automatically into both
`~/.agents/skills` (pi, Copilot) and `~/.claude/skills` (Claude Code) through `home.nix`, and
needs no project write.

## Verified facts

These were proved on this machine, not assumed:

- `graphifyy` 0.9.125 builds from its published wheel against the pinned nixpkgs with a
  ~30-line derivation. Its declared `tree-sitter-*` pins drift from nixpkgs, so it needs
  `pythonRelaxDeps = true`, `dontCheckRuntimeDeps = true`, and a grammar list filtered to the
  attributes `python3Packages.tree-sitter-grammars` actually has (25 of 26 are present;
  `tree-sitter-objc` is not).
- The wrapper **must** set `PYTHONHASHSEED=0`. `graphify` re-execs itself as `python -m
graphify` for `extract`, `update`, `cluster-only` and `label`; under the Nix wrapper that
  re-exec loses the script's `sys.path` and dies with `No module named graphify`.
- The built binary runs `extract . --code-only`, `query`, `explain`, `god-nodes` and
  `cluster-only . --no-label` (report plus JSON, no model call, no key) correctly.
- nixpkgs master carries `pkgs/by-name/gr/graphify` at 0.9.91. It is a useful shape reference
  but is not a substitute: the pin must be our version, in our seam, through `update.sh`.
- `graphify install --project --platform agents` writes `.agents/skills/graphify/` with
  `SKILL.md`, `references/{query,update,hooks,exports,extraction-spec,github-and-merge,
add-watch,transcribe}.md` and a `.graphify_version` stamp. 10 files, 124 KB.
- The guest does not link `home/.agents/skills` today, which is the gap
  [adding-a-skill.md](adding-a-skill.md) already records. This change closes it for one skill.

## Traps found

- **`graphify hook install` is a no-op in this repo.** `rebuild.sh` sets
  `core.hooksPath .githooks`, so the `.git/hooks/post-commit` it writes is never run. Do not use
  it. Run `graphify update .` explicitly instead.
- **`graphify pi guard install` writes `~/.pi/agent/settings.json`**, which `home.nix`
  regenerates from `personal.nix` on every activation. The guard would silently vanish on the
  next rebuild. Either declare the guard in the generated `settings.json`, or (the default here)
  use the soft route below.
- **`graphify hook-guard` and `--strict` only exist for hook platforms.** Pi has no
  `PreToolUse`; its only hard guard is the native extension in the trap above.
- **Nix yields no graph nodes.** graphify has no Nix grammar, so the first mate's own repo would
  produce a graph of `home/.local/bin/pi`, the Lua config and JSON files only. Do not dogfood
  this repo; the value is in Go, Swift and TypeScript projects.

## Correcting the usual advice

Guidance written for other setups is wrong for this binary in three places. Each was checked
against 0.9.125 on this machine rather than trusted:

- **`graphify --update` does not exist.** It exits `error: unknown command '--update'`. The flag
  form belongs inside the assistant skill (`/graphify . --update`), which expands to the
  subcommand. Any hook written from the blog posts must call `graphify update .`.
- **`extract --no-viz` and `--node-limit` are not `extract` flags, and unknown flags are
  ignored silently.** `graphify extract . --code-only --bogus-flag` exits 0. A pipeline that
  believes it disabled visualization keeps rendering `graph.html`. Use
  `cluster-only --no-viz --no-label`, which does exist, or `GRAPHIFY_VIZ_NODE_LIMIT`.
- **Do not gitignore `graphify-out/`.** That advice assumes a graph is rebuilt locally and would
  churn the diff. Committing `graph.json` and `GRAPH_REPORT.md` is the project's convention in
  the sibling `crew-sandbox` repo, and it is what makes a fresh `treehouse` worktree arrive
  already able to answer questions. Committing also retires two other concerns outright: no
  copy or symlink step per worktree, and a `git clean -ffdq` in `fm-teardown.sh` cannot delete
  tracked files.

Two of the six risks are real here and are handled below: staleness, and concurrent writes.
The cost and privacy split is already answered by `--code-only` on every path.

## Staleness and concurrent writes

This is the part that decides whether the workflow helps or misleads.

- **A stale graph fails confidently, so freshness must be visible.** `graph.json` carries
  `built_at_commit` next to its nodes. The `## Codebase Navigation` rule makes three things
  mandatory: read that field, compare it to `git rev-parse HEAD`, and where it differs, say
  "graph predates this commit" before relying on an edge. A mismatch is expected in the commit
  that carries the regeneration, because a commit cannot contain its own hash.
- **Never let a crewmate write the graph.** Crewmates share one writable checkout each through
  `treehouse`, and two `graphify update .` runs against one `graph.json` interleave. The graph is
  read-only for every agent, the same class of rule as firstmate's "never write a project". The
  only writer is a human on the main branch, post-merge.
- **`graphify hook install` cannot be the refresher here.** It writes `.git/hooks/*`, and
  `rebuild.sh` sets `core.hooksPath .githooks`, so those files are never run. Either extend
  `.githooks/pre-commit` for this repo's own graph, or make the post-merge refresh an explicit
  step; do not add a hook the repo's config disables.
- **A full rebuild after structural refactors.** `update` is incremental against `manifest.json`
  and is documented to miss some cross-file edges through unchanged barrel files, and to miss
  anything reachable only by dynamic import, DI, ORMs or reflection. Neither is an `EXTRACTED`
  edge, so a query that crosses a barrel file is a lead, not a fact. A periodic
  `graphify extract . --code-only --force` resets it.

## Changes

1. **`nix/crew-tools/builders.nix`** - add a `pythonWheel` builder beside `npmCli` and
   `releaseBinary`. Shape: `buildPythonApplication` with `format = "wheel"`, `fetchurl` of the
   wheel by sha256, `pythonRelaxDeps`, `dontCheckRuntimeDeps`, the filtered grammar list, and
   `postInstall` wrapping the bin with `--set PYTHONHASHSEED 0`. Same four-system `platforms`
   list as the others.
2. **`nix/crew-tools/pins.nix`** - one `wheel` block: `version`, `hash`, `bin`. Bump it with
   `./nix/crew-tools/update.sh graphifyy <version>`, which gains a `wheel` branch so the
   14-day publish gate and the PyPI checksum cross-check apply like they do to npm.
3. **`home/.agents/skills/graphify/`** - the vendored skill, byte-for-byte from the pinned
   `graphifyy` version, with the upstream URL and version recorded in both README vendored-skill
   lists, per [adding-a-skill.md](adding-a-skill.md) and ADR-0007. Never hand-edited.
4. **`home/AGENTS.md`** - one bullet that makes querying mandatory where a graph exists. It has
   to carry four things, because each one is a failure the crew would otherwise make: query
   before `grep`; check `built_at_commit` against `HEAD` and say so when they differ; treat the
   graph as read-only; and read `GRAPH_REPORT.md` for architecture and boundary questions. This
   is the always-loaded pointer every harness already reads (`~/.pi/agent/AGENTS.md`,
   `~/.claude/`, Copilot's `AGENTS.md`), so it costs one paragraph, not a per-project file.
   Firstmate's own `AGENTS.md` needs nothing: the first mate reads the same global file, and its
   tracked tree stays untouched.
5. **`nix/guest-fleet.nix`** - link `home/.agents/skills/graphify` into the guest as
   `".agents/skills/graphify"` with `recursive = true`, so crewmates in the VM get the same
   skill. The binary arrives through the existing `extraPackages` with no edit.
6. **`.githooks/check`** - a version check: the vendored `.graphify_version` must equal the
   pinned `graphifyy` version. The skill text and the CLI drift silently otherwise.
7. **`docs/adr/0013-*.md`** plus a README ADR row, recording the seam choice, the read-only rule,
   and the corrections above.
8. **README / docs/README** - the crew-tools paragraph gains `graphifyy`, and the vendored-skill
   list gains the skill. No new setup step: it is all `./rebuild.sh`.

## The per-project procedure

The part the crew actually runs, once per project:

```bash
graphify extract . --code-only      # first time; local AST, seconds, no key
graphify update .                   # only by a human on main, after a merge
graphify query "how does X reach Y" # instead of grep, once graphify-out/ exists
graphify path "A" "B"               # a relationship, not a keyword hit
graphify affected "Node"            # what a change reaches
```

`--code-only` is not an optimization here, it is the boundary: it keeps the graph about code,
spends no model credits, and keeps documents out of a graph whose edges would otherwise be
`INFERRED`. Every agent question is a code-structure question, so no run needs a backend or a
key. When a project does want its docs mapped, that is a deliberate human run, and its edges
read `INFERRED`.

Commit `graphify-out/graph.json`, `graphify-out/GRAPH_REPORT.md`, and `graphify-out/manifest.json`
(the incremental cache; without it every run re-extracts everything). Gitignore `graph.html`,
`cache/`, `.graphify_*` and `.graphify_partition_cache.json`. `crew-sandbox/docs/code-graph.md`
already documents this convention, so a crewmate that knows one project knows the next.

Two CLI behaviours to design around, both verified:

- `graphify query` exits 4 when the question's words match no node label. That is a vocabulary
  miss, not an empty graph: rephrase with names from the code, then fall back to grep.
- Unknown flags are ignored, so a typo in a hook fails silently. Keep the hook's command line
  minimal, and let a nonzero exit be the only signal.

## Verification

- `nix build .#crew-tools` on `aarch64-darwin`, then `graphify --version`, then a full
  `extract`/`query`/`update` cycle on a scratch repository.
- `./rebuild.sh` on `mini` and `primary`, then `graphify --version` and
  `ls ~/.agents/skills/graphify` in a fresh shell.
- Staleness rule: in a scratch repo, commit a graph, rename a function, and check that the
  agent header names the mismatch. This is the one rule whose failure is silent and confident, so
  it gets a visible test rather than a review.
- Treehouse: lease a worktree off a repo that commits `graphify-out/`, and confirm the graph is
  present with no copy or symlink step.
- In the guest: `crew-sandbox run -- graphify --version`, and a `--code-only` extract inside a
  project worktree. This is the one step that proves the Python wheel builds for
  `aarch64-linux`, which was not tested here.
- `./.githooks/check --all` for the new lint and the flake evaluation.

## Not doing

- No Graphify Cloud, no hosted MCP server, no `graphify-mcp`: the guest cannot reach them and
  the local CLI already answers the questions the crew asks.
- No `graphify hook install`, no `pi` guard, no strict mode for the reasons in Traps.
- No file watcher. `graphify watch .` needs the `watch` extra, runs a process per project, and
  the read-only rule already puts one human writer in charge, so the merge is the refresh point.
- No symlink or copy of `graphify-out/` into worktrees, because the graph is committed instead.
- No `--no-viz` plumbing: it is not an `extract` flag, and an ignored flag is worse than none.
- No graph for this repository itself.
- No supervisor change to firstmate: the rule lands in the global `AGENTS.md` that firstmate and
  every crewmate already load, so firstmate's tracked tree stays untouched.
