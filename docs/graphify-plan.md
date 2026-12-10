# Graphify in the crew workflow

Status: Superseded by [ADR-0013](adr/0013-graphify-is-a-crew-tool.md), which is accepted and
implemented. This file is kept as the working notes behind that decision; where it disagrees
with the ADR, the ADR wins. In particular the graph is **not** committed here: `graphify-out/`
is gitignored, and `graphify-mcp` **is** shipped.

Packaging, CLI behaviour and the skill install were re-verified against **graphifyy 0.9.114**
on 2026-12-04 by building the derivation in this repo's pinned nixpkgs and running it. Sections
marked _verified_ were run, not read. The earlier draft's facts were taken from 0.9.125, which
the 14-day gate rejects (see [Version](#version-and-the-14-day-gate)).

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
4. **Python comes from nixpkgs** (3.13.17, inside graphifyy's `>=3.11.5,<3.15` range), and tool
   bytes are owned by Nix per [ADR-0009](adr/0009-crew-tooling-is-nix-owned.md). No `uv tool`
   or `pipx` install: it would be unmanaged drift on three machines and unreachable inside the
   guest, whose egress allowlist names no PyPI host.

5. **The `graphify` already on this machine is the drift ADR-0009 forbids, and it shadows the
   profile.** `which graphify` resolves to `~/.local/bin/graphify`, a `uv tool` install at
   0.9.124. `~/.local/bin` is the _first_ entry on `PATH` (README already records this), so a
   Nix-built `graphify` in the profile would be shadowed by it until the uv install is deleted.
   That deletion is part of this change, not a follow-up. This is the same switch-then-delete
   sequence ADR-0009 used for `treehouse` and `no-mistakes`.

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

These were proved on this machine against **0.9.114**, not assumed. The derivation was built
with `nix build` against the pinned `nixpkgs-26.05-darwin` and the resulting binary was run.

### The derivation

- **`graphify` is not in the pinned nixpkgs.** `nixpkgs-26.05-darwin` has no
  `pkgs/by-name/gr/graphify`. Upstream master does (0.9.91) and is a useful shape reference,
  but it cannot be imported: this pin must be our version, in our seam, through `update.sh`.
- **`fetchFromGitHub` of tag `v0.9.114` builds.** SRI hash
  `sha256-r/Kqpihae31Jt4opqzHIP3O8JEdvN6AmRqAlo68T1TY=`. `buildPythonApplication`,
  `pyproject = true`, `build-system = [ setuptools ]`.
- **Five `pythonRelaxDeps`, not four.** The published bounds do not match nixpkgs for
  `tree-sitter-fortran` (declared `<0.8`, nixpkgs 0.5.1), `groovy` (declared `<0.3`, nixpkgs is
  `0+unstable`), `kotlin` (declared `>=1.0`, nixpkgs 0.3.8), `lua` (declared `>=0.2`, nixpkgs is
  `0.0.19+unstable`) and `zig` (declared `>=1.0`, nixpkgs is `0+unstable`). The first three are
  what upstream master relaxes; `lua` and `zig` are additional and 0.9.114 fails without them.
- **`pypaBuildFlags = [ "--skip-dependency-check" ]` is required.** 0.9.114 declares
  `setuptools>=83.0.0` in `build-system.requires`; nixpkgs has 80.10.1, so `pyproject-build`
  aborts with `ERROR Missing dependencies: setuptools>=83.0.0`. The flag is a real
  `pypa/build` 1.4.4 option, not a nixpkgs extension.
- **`dontCheckPythonMetadata = true` is required.** The distribution is `graphifyy` and the
  attribute and command are `graphify`, so the metadata check cannot resolve it. Upstream master
  carries the same line with the same comment.
- **`tree-sitter-objc` does not exist in this nixpkgs** (0.9.114 declares it, `>=3.0,<4.0`). It
  must be dropped from the grammar list. Every other declared grammar is present: the pinned
  `tree-sitter-grammars` has ~260 attributes including go, swift, typescript, python,
  javascript, kotlin, scala, elixir, powershell, verilog and zig.
- **The plain `buildPythonApplication` output is broken for `extract`.** `graphify` re-execs
  itself as `python -m graphify` under `PYTHONHASHSEED=0` for determinism
  (`graphify/__main__.py`, `_pin_hashseed`). Under the Nix console-script wrapper that re-exec
  starts the store interpreter with no `sys.path`, and dies with
  `No module named graphify`. Setting `PYTHONHASHSEED=0` in the wrapper masks the bug by
  skipping the re-exec entirely; it does not fix it, and it silently disables the determinism
  guarantee the re-exec exists to provide.
- **The durable fix is `python3.withPackages`.** Building the same derivation as a
  `buildPythonPackage` and exposing it through `(python3.withPackages (_: [ graphify ]))` gives
  a `PYTHONPATH` that survives the re-exec. Verified: `extract`, `cluster-only`, `query` and
  `update` all run with the re-exec allowed. Use this shape, not `PYTHONHASHSEED=0`.

### CLI behaviour

- `extract . --code-only` works: local AST, no key, no network.
- `cluster-only . --no-label` writes `GRAPH_REPORT.md`, `graph.json` and `graph.html` with no
  model call.
- `query "..."` returns a scoped subgraph with `EXTRACTED` edges and exit 0 on a hit.
- `update .` is incremental and refreshes the commit stamp.
- `query` exits **4** when the question's words match no node label. That is a vocabulary miss,
  not an empty graph.
- Unknown flags are **ignored with exit 0**: `extract . --code-only --bogus-flag` succeeds. A
  typo in a hook fails silently, so keep the hook command line minimal.
- `graphify --update` **does not exist** (exit 1, unknown command). The flag form belongs inside
  the assistant skill. Every hook written from the blog posts must call `graphify update .`.
- **`built_at_commit` exists and works**, but only in a git repository: `export.to_json` falls
  back to `_git_head()`, so a non-repo directory produces no field. In a repo, `extract` stamps
  the commit and `cluster-only` preserves it. `GRAPH_REPORT.md` renders a `## Graph Freshness`
  section naming the short commit and telling the reader to compare `git rev-parse HEAD`. The
  staleness rule is therefore enforceable as written.

### The skill

- `graphify install --project --platform agents` writes `.agents/skills/graphify/` with
  `SKILL.md`, `references/{add-watch,exports,extraction-spec,github-and-merge,hooks,query,
transcribe,update}.md` and a `.graphify_version` stamp. 10 files, 124 KB, and the output is
  byte-identical across runs.
- The `references/*.md` files ship inside the package at
  `site-packages/graphify/skills/agents/references/`, so the vendored copy can be diffed against
  the pinned version rather than trusted.
- **`install --platform agents` is skill-only and does not touch `AGENTS.md`.** Only
  `graphify agents install` writes a `## graphify` section into `AGENTS.md`
  (`install._agents_install`). That matters: it means the vendored skill can be produced with
  the install command without any risk of writing into a project's `AGENTS.md`.
- **Upstream's `AGENTS.md` block tells agents to run `graphify update .` after modifying code.**
  That directly contradicts this plan's read-only rule. Do not use `graphify agents install`;
  take only the skill directory, and write our own rule (change 4).

### The guest

`modules/guest/guest-fleet.nix` has no `skills` entry today, and `flake.nix`'s `guestHome` names only
`crew-sandbox`, `guest-pi.nix` and `guest-fleet.nix`, so nothing links `home/.agents/skills`
into the VM. That is the gap [adding-a-skill.md](adding-a-skill.md) already records. This change
closes it for one skill.

## Version and the 14-day gate

`nix/crew-tools/update.sh` refuses a version younger than `MIN_AGE_DAYS=14`. Every recent
graphifyy release is inside that window, so the newest version that passes today is **0.9.114**
(published 2026-11-20).

| Version | Published  | Age at 2026-12-04 | Gate |
| ------- | ---------- | ----------------- | ---- |
| 0.9.126 | 2026-12-03 | 1 d               | fail |
| 0.9.125 | 2026-12-02 | 2 d               | fail |
| 0.9.124 | 2026-11-30 | 4 d               | fail |
| 0.9.114 | 2026-11-20 | 14 d              | pass |

**Decision: pin 0.9.114.** It is the only version that satisfies the gate without an exception,
and every fact above was verified against it. The gate exists so a bad release does not reach
three machines on day one; carving an exception for a two-day-old release would be the first
time that rule was bent, for no benefit. 0.9.114 is also the version that needs the two extra
relaxes, so pinning it means the derivation is correct against the older API surface as well.

Upstream ships roughly a release a day, so the scheduled `crew-tools.yml` bump job will pick up
0.9.115+ as they age past 14 days with no extra work. Nothing here pins us to 0.9.114 forever.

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
against 0.9.114 on this machine rather than trusted:

- **`graphify --update` does not exist.** It exits `error: unknown command '--update'`. The flag
  form belongs inside the assistant skill (`/graphify . --update`), which expands to the
  subcommand. Any hook written from the blog posts must call `graphify update .`.
- **`extract --no-viz` and `--node-limit` are not `extract` flags, and unknown flags are
  ignored silently.** `graphify extract . --code-only --bogus-flag` exits 0. A pipeline that
  believes it disabled visualization keeps rendering `graph.html`. Use
  `cluster-only --no-viz --no-label`, which does exist, or `GRAPHIFY_VIZ_NODE_LIMIT`.
- ~~**Do not gitignore `graphify-out/`.**~~ **Reversed in ADR-0013.** The graph is a per-machine
  artifact here and `graphify-out/` is gitignored; the sibling `crew-sandbox` repo's convention of
  committing `graph.json` was not adopted. A fresh `treehouse` worktree therefore starts with no
  graph, which the read-only rule accepts: only a human on the main branch builds one.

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

1. **`nix/crew-tools/builders.nix`** - add a `pythonPackage` builder beside `npmCli`,
   `releaseBinary` and `plainBinary`. This is not a wheel builder: build the sdist from the
   GitHub tag, the same way upstream master does.

   ```nix
   pythonPackage =
     { name, version, hash, ... }:
     let
       python = pkgs.python3;
       graphify = python.pkgs.buildPythonPackage {
         pname = name;
         inherit version;
         pyproject = true;
         src = fetchFromGitHub {
           owner = "Graphify-Labs";
           repo = "graphify";
           tag = "v${version}";
           inherit hash;
         };
         build-system = [ python.pkgs.setuptools ];
         # Bounds drift from nixpkgs for five grammars, not the three upstream relaxes.
         pythonRelaxDeps = [
           "tree-sitter-fortran" "tree-sitter-groovy" "tree-sitter-kotlin"
           "tree-sitter-lua" "tree-sitter-zig"
         ];
         # 0.9.114 declares setuptools>=83.0.0; nixpkgs has 80.10.1.
         pypaBuildFlags = [ "--skip-dependency-check" ];
         dependencies = with python.pkgs; [ networkx numpy rapidfuzz pyyaml tree-sitter ]
           ++ (with python.pkgs.tree-sitter-grammars; [
             # every grammar 0.9.114 declares except tree-sitter-objc, which is
             # not in this nixpkgs. Keep this list in sync with the version.
             tree-sitter-bash tree-sitter-c tree-sitter-c-sharp tree-sitter-cpp
             tree-sitter-elixir tree-sitter-fortran tree-sitter-go tree-sitter-groovy
             tree-sitter-java tree-sitter-javascript tree-sitter-json tree-sitter-julia
             tree-sitter-kotlin tree-sitter-lua tree-sitter-php tree-sitter-powershell
             tree-sitter-python tree-sitter-ruby tree-sitter-rust tree-sitter-scala
             tree-sitter-swift tree-sitter-typescript tree-sitter-verilog tree-sitter-zig
           ]);
         # The distribution is `graphifyy`, the attribute is `graphify`.
         dontCheckPythonMetadata = true;
         dontCheckRuntimeDeps = true;
         pythonImportsCheck = [ "graphify" ];
       };
     in
     # Expose through withPackages, not the bare derivation: graphify re-execs as
     # `python -m graphify`, and only a PYTHONPATH that survives that re-exec works.
     (python.withPackages (_: [ graphify ])).overrideAttrs (old: {
       passthru = (old.passthru or { }) // { inherit graphify; };
       meta = (old.meta or { }) // {
         mainProgram = name;
         platforms = systems;
       };
     });
   ```

   Do **not** add a `PYTHONHASHSEED=0` wrapper. It masks the re-exec bug and disables the
   determinism guarantee. Do **not** add a grammar-list assertion that fails on a new upstream
   grammar; a new release adding one should be a visible diff in `update.sh`, not a build break.

2. **`nix/crew-tools/pins.nix`** - one `python` block: `version`, `hash`, `name`. Bump it with
   `./nix/crew-tools/update.sh graphifyy <version>`, which gains a `python` branch: resolve the
   tag, prefetch the source hash, apply the 14-day publish gate and cross-check the GitHub
   release tarball against PyPI's sdist checksum. `update.sh`'s `edit_pin` currently scopes to
   `\n    {tool} = {{` inside a known block; a `python` block needs the same treatment as `npm`.
3. **`home/.agents/skills/graphify/`** - the vendored skill, byte-for-byte from
   `graphify install --project --platform agents` run with the pinned binary, with the upstream
   URL and version recorded in both README vendored-skill lists, per
   [adding-a-skill.md](adding-a-skill.md) and ADR-0007. Never hand-edited. `install --platform
agents` is skill-only, so it cannot write into a project's `AGENTS.md`.
4. **`home/AGENTS.md`** - one bullet that makes querying mandatory where a graph exists. It has
   to carry five things, because each one is a failure the crew would otherwise make: query
   before `grep`; check `built_at_commit` against `HEAD` and say so when they differ; treat the
   graph as read-only; read `GRAPH_REPORT.md` for architecture and boundary questions; and
   **ignore upstream's advice to run `graphify update .`**, which its own AGENTS.md block
   contains. This is the always-loaded pointer every harness already reads
   (`~/.pi/agent/AGENTS.md`, `~/.claude/`, Copilot's `AGENTS.md`), so it costs one paragraph,
   not a per-project file. Firstmate's own `AGENTS.md` needs nothing: the first mate reads the
   same global file, and its tracked tree stays untouched.
5. **`modules/guest/guest-fleet.nix`** - link `home/.agents/skills/graphify` into the guest as
   `".agents/skills/graphify"` with `recursive = true`, so crewmates in the VM get the same
   skill. The binary arrives through the existing `extraPackages` with no edit.
6. **`.githooks/check`** - a version check: the vendored `.graphify_version` must equal the
   pinned `graphifyy` version. The skill text and the CLI drift silently otherwise.
7. **`docs/adr/0013-*.md`** plus a README ADR row, recording the seam choice, the read-only rule,
   the `withPackages` shape, and the corrections above.
8. **README / docs/README** - the crew-tools paragraph gains `graphifyy`, and the vendored-skill
   list gains the skill. No new setup step: it is all `./rebuild.sh`.
9. **Delete the `uv` install.** `uv tool uninstall graphifyy` removes
   `~/.local/bin/graphify`, which is first on `PATH` and would shadow the profile binary. Do it
   after the soak, exactly as ADR-0009 did for `treehouse` and `no-mistakes`, and add the
   shadowing note to the README's legacy-binary list.

## The per-project procedure

The part the crew actually runs, once per project:

```bash
graphify extract . --code-only            # first time; local AST, seconds, no key
graphify cluster-only . --no-label        # report + JSON; --no-viz drops graph.html
graphify update .                         # only by a human on main, after a merge
graphify query "how does X reach Y"       # instead of grep, once graphify-out/ exists
graphify path "A" "B"                     # a relationship, not a keyword hit
graphify affected "Node"                  # what a change reaches
```

`--no-viz` exists on `cluster-only` (verified: it removes `graph.html` and says so), which is the
way to keep a committed tree small. It is not an `extract` flag.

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

Every subcommand the procedure names exists in 0.9.114 and was run: `extract`, `update`,
`cluster-only`, `query`, `path`, `explain`, `section`, `affected`, `god-nodes`. The binary also
carries `install`, `uninstall`, `clone`, `add`, `merge-graphs`, `merge-driver`, `diagnose`,
`export` and `watch`, which this plan does not use.

## Verification

The `aarch64-linux` build is the one claim that cannot be proved on this Mac today: `builders`
points at `/etc/nix/machines`, which does not exist, `extra-platforms` is empty, and nothing in
the repo declares `nix.linux-builder`. Determinate Nix's own Linux builder is available but is
not enabled, and enabling it would add a second builder mechanism next to the one nix-darwin
already ships. **Prove it in CI instead**, which is where the rest of the pins are proved anyway.

- `nix build .#crew-tools` on `aarch64-darwin`, then `graphify --version`, then a full
  `extract`/`query`/`update` cycle on a scratch repository. Done during this investigation:
  builds, and every command above was run.
- **Add an `aarch64-linux` job to `.github/workflows/crew-tools.yml`.** The workflow is
  `macos-latest` only today, so a Linux-only break in a new pin reaches the guest before CI
  sees it. One job with `runs-on: ubuntu-24.04-arm` running `nix build .#crew-tools --no-link`
  closes the gap permanently and costs nothing locally.
- `./rebuild.sh` on `mini` and `primary`, then `graphify --version` and
  `ls ~/.agents/skills/graphify` in a fresh shell.
- Staleness rule: in a scratch repo, commit a graph, rename a function, and check that the
  agent header names the mismatch. Verified that `built_at_commit` is stamped by `extract`,
  preserved by `cluster-only`, and refreshed by `update`; the rule itself still needs a test.
- Treehouse: lease a worktree off a repo that commits `graphify-out/`, and confirm the graph is
  present with no copy or symlink step.
- In the guest: `crew-sandbox run -- graphify --version`, and a `--code-only` extract inside a
  project worktree. This is the step the CI job above is standing in for.
- `./.githooks/check --all` for the new lint and the flake evaluation.

## Not doing

- No Graphify Cloud and no hosted MCP server: the guest cannot reach them and the local CLI
  already answers the questions the crew asks. The local `graphify-mcp` is shipped anyway
  (ADR-0013), because it is a binary on `PATH` with no network dependency, not a hosted service.
- No `graphify hook install`, no `pi` guard, no strict mode for the reasons in Traps.
- No file watcher. `graphify watch .` needs the `watch` extra, runs a process per project, and
  the read-only rule already puts one human writer in charge, so the merge is the refresh point.
- No symlink or copy of `graphify-out/` into worktrees, because the graph is committed instead.
- No `--no-viz` plumbing: it is not an `extract` flag, and an ignored flag is worse than none.
- No graph for this repository itself.
- No supervisor change to firstmate: the rule lands in the global `AGENTS.md` that firstmate and
  every crewmate already load, so firstmate's tracked tree stays untouched.
