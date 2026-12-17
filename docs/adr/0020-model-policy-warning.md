# 0020. A model-policy warning at every boundary, judged from generated data

- Status: Accepted
- Date: 2026-12-16

## Context

The first mate and the crew run different models from different blocks in
`personal.nix` (see ADR-0017): `settings.json` and the supervision pins follow
`firstmateModel`, `crew-dispatch.json` names `crewModel` explicitly. Nothing
watched the result after activation. A session could be launched on another
model, switched with `/model` or Ctrl+P, or keep running a previous model
after a rebuild - the last one happened in practice, when pre-rebuild first
mate sessions kept running the old OpenRouter DeepSeek pair after the split
config went live. The captain's rule for one provider is absolute: OpenRouter
must only ever run the one Muse Ember model the crew policy names
(`meta/muse-ember-1.1`), so any other OpenRouter model - the older pricier
`meta/muse-ember` id included, a stale session, a manual switch, a
fallback - is a warning, not a silent surprise on the bill.

The places a wrong model can enter are three, and each already has a seam:
the `pi` wrapper sees launch arguments and the settings default, pi's
extension API exposes `session_start` (active model, including on resume)
and `model_select` (in-session switches), and the generated files are
comparable against the values they were generated from.

## Decision

**The policy is generated data, judged at the wrapper, in-session, and on
demand - as a warning only, never a block.**

- `modules/home/home.nix` renders `~/.config/agentic-dev-env/model-policy.json`
  from the same `personal` blocks as the model files: the first mate pair,
  the supervision pair, the crew pair, and the pair each generated file must
  carry on this machine. `modules/guest/guest-pi.nix` renders the guest's
  policy with every role set to the crew pair, the only provider its pi
  configures. No tracked file names a provider value; the one coded rule is
  the provider-wide one - an OpenRouter model no policy entry names
  always warns, even with no policy file present. The free-tier slug suffix (`:free`) is stripped before comparison: it is the same crew model id on OpenRouter's free tier (live crew sessions report it), not another model; every other variant suffix still warns.
- The `pi` wrapper (`home/.local/bin/pi`) judges the launch before the
  harness starts: an explicit `--model`/`--provider` against the crew pair
  (or the supervision pair, whose launches share that shape), a bare launch
  through the generated files, above all a drifted `settings.json`. It
  exports `ADE_PI_ROLE` so the extension judges later switches against the
  role the launch claimed.
- The `model-policy` pi extension (`home/.pi/agent/extensions/model-policy.ts`,
  linked on the host and in the guest) judges `ctx.model` at
  `session_start` - which is also what a resumed stale session hits - and
  every `model_select`, and re-checks the generated files at session start.
- `model-policy-check` (`home/.local/bin/model-policy-check`) is the same
  judgement at the shell boundary, for an already-running session a rebuild
  cannot reach: restart or reload that session after it reports.
- Every warning surfaces in the terminal or in-session notice, in
  `~/.local/state/agentic-dev-env/model-policy.log`, and as a macOS
  notification (`ADE_MODEL_POLICY_NOTIFY=0` disables the notification).
  Placeholders and a missing policy file judge nothing rather than warn on
  a machine that was never configured, and a warning never stops a launch.

## Consequences

A stale session, a manual switch, a fallback to another provider and a
drifted generated file each produce a named warning within the session they
affect, with the expected pair in the message. The cost is one small
duplication: the pure rules live in the checker (bash) and in the extension
(TypeScript), pinned to the same literal expectations by
`tests/model-policy.test.sh` so the two cannot drift apart silently.

What this deliberately does not do: it cannot reach a session that is
already running when the extension is first linked - that session warns at
its next start or reload, and `model-policy-check` covers it meanwhile. It
does not police the thinking level, only provider and model. And a crew-role
session may run the supervision pair without warning, because supervision
launches share the crew launch shape; in the live config that pair is the
first mate's own model, so the exception is narrow in practice.

## Checks

- `tests/model-policy.test.sh` drives the checker, the wrapper (stub harness
  and stub `av`) and the extension factory against scratch homes: compliant
  is silent, the stale OpenRouter pair, a fallback provider, role mismatches
  and each drifted file warn exactly once, and the harness still runs.
- `checks/model-policy-*` invariants read the rendered policy back against
  the `personal` blocks on both hosts, and assert the extension and checker
  are linked on the host and the extension in the guest.
