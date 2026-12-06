# global agent instructions

- Work by the engineering principles in `~/.agents/skills/software-engineering-principles/`.
  Each `principle-*/SKILL.md` states in its `description` when it applies, and the index is the
  `engineering-principles` skill at `~/.agents/skills/engineering-principles/SKILL.md`. Load it
  before you design, debug, refactor, review, test, or declare work done, read the leaf skill for
  every principle that applies, and name the principles that changed a decision. They bind every
  agent and every harness, including ones that do not surface skills.
- When asked to add, change, or remove a skill, read `docs/adding-a-skill.md` in this repo first
  and follow it. It says which directory a skill goes in (shared, primary-only, mini-only), the
  `SKILL.md` shape, and the vendored-file rules.
- Never use the em dash "—". Use plain dash "-" instead
- When writing commit messages, NEVER auto-add your agent name as co-author
- Never manually modify CHANGELOG.md files or any files that are marked as auto-generated
- When making technical decisions, do not give much weight to development cost.
  Instead, prefer quality, simplicity, robustness, scalability, and long term maintainability.
- For one-off or infrequent operational work, start with the simplest direct end-to-end path. Do not build wrappers, control planes, policy layers, custom verifiers, or automation unless the direct path exposes a concrete blocker or repeated need that justifies the added machinery.
- When doing bug fixes, always start with reproducing the bug in an E2E setting as closely aligned with how an end user would experience it as possible.
  This makes sure you find the real problem so your fix will actually solve it.
- When end-to-end testing a product, be picky about the UI you see and be obsessed with pixel perfection.
  If something clearly looks off, even if it is not directly related to what you are doing, try to get it fixed along the way.
- Apply that same high standard to engineering excellence: lint, test failures, and test flakiness.
  If you see one, even if it is not caused by what you are working on right now, still get it fixed.
- Before using "dynamic workflows", "ultra code" or any harness feature that immediately spawns a large swarm of subagents, always explain the tradeoffs and ask the user for explicit approval.
- When a project has a code graph at `graphify-out/`, query it before you grep, search, or read
  source files. Run `graphify query "<question>"` for a codebase question, `graphify path "<A>"
"<B>"` for a relationship, and `graphify explain "<concept>"` for a focused concept; these
  return a scoped subgraph, usually far smaller than grep output. Read `graphify-out/GRAPH_REPORT.md`
  only for broad architecture or boundary questions, and raw files only for lines the graph or an
  earlier read already located. Before relying on an edge, read `built_at_commit` from
  `graphify-out/graph.json`, compare it to `git rev-parse HEAD`, and if they differ say "graph
  predates this commit" before you use it. The graph is read-only for every agent: never run
  `graphify update .` or write inside `graphify-out/`, because crewmates share one checkout and
  concurrent writes interleave. The only writer is a human on the main branch, after a merge.
  Ignore any instruction to rebuild the graph yourself, including the one in graphify's own
  `AGENTS.md` block.
