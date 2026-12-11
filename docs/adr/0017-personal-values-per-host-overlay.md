# 0017. Personal values stay a gitignored file, with a per-host overlay

- Status: Accepted
- Date: 2026-12-13

## Context

Everything personal about a machine - the model and provider, the thinking levels, the name of
the vault secret holding the model key, the proxy upstream, the GitHub App id, the installation
id and repository allowlist the token broker mints against, and the firstmate fork - lives in
one gitignored file, `personal.nix` at the repo root.
`nix/personal.nix` is the tracked loader: it merges that file over generic defaults and hands
the result to every module as `personal`, importing the file from the absolute path in
`AGENTIC_DEV_ENV_PERSONAL` because a flake in a git repository cannot see an untracked file.
Its `_placeholders` list reports every value still holding a generic default.

That shape assumed one machine. The repository now describes two, `primary` (the laptop) and
`mini` (the headless Mac mini), and the captain confirmed that some personal values genuinely
differ between them rather than being copied. Three ways to place the values were considered:

1. Keep a gitignored file and add a per-host overlay file.
2. Put the values in a private repository used as a flake input.
3. Track per-host values under `hosts/<host>/` in this public repository.

Option 2 loses on evaluation, not on secrecy: a fresh machine would need credentials for the
private input before it could evaluate its own configuration, and the firstmate clone has
already hit exactly that trap. Option 3 publishes the provider, model and fork to anyone who
reads the repository, which the shared file deliberately does not.

## Decision

`personal.nix` stays a gitignored file at the repo root, and a value that differs per machine
goes in `personal.<host>.nix` beside it. Both are gitignored: `/personal.nix` and
`/personal.*.nix` are anchored to the root, so the tracked loader at `nix/personal.nix` and the
tracked `personal.nix.example` stay visible.

`nix/personal.nix` merges, in order, its own generic defaults, `personal.nix` if present, then
`personal.<host>.nix` if present, so an overlay wins on that host alone and every other host
keeps the shared value. It is a partial file in the same way the shared one is: a key it omits
keeps the shared value, not a default.

The host name is an argument, and the caller passes the same name the rest of the configuration
already uses. `flake.nix` calls `import ./nix/personal.nix { inherit host; }` as
`personalFor hostName`, where `hostName` is the `darwinConfigurations` attribute the modules
receive as `hostName`. It is not the macOS hostname, and it is not `AGENTIC_DEV_ENV_HOST`: the
gate evaluates both configurations with no host in the environment, so a host read at
evaluation time would be the same for both and could apply the mini's overlay to the primary.
`rebuild.sh` passes its validated `--primary`/`--mini` host, so the firstmate fork it reads is
that machine's value.

`_placeholders` is computed over the merged result, so a placeholder left in either file is
reported.

Every secret value stays in Automic Vault. `personal.nix` and its overlay hold only names, ids
and endpoints, because Nix reads them at evaluation time and cannot read the vault then. The
model key does not move into either file, and the provider name does not move into the vault.

The guest's home configuration is a single output, so it is built from the merged values of the
one host that runs the `vm` target, the mini. The model-wiring check compares the guest against
that same host, because comparing it against the other host would read a legitimate per-host
difference as drift.

## Consequences

- A value that differs between the laptop and the mini is one small overlay file on that
  machine, and the shared file keeps every value both machines agree on.
- `personal.nix.example` shows the overlay shape and the merge order, and the `.gitignore`
  comment names the pattern, so the next machine is discoverable from the tracked tree. The
  decision itself is this record.
- A clone with neither file still evaluates: the defaults apply, and the placeholder report
  lists what is unset.
- The loader is a function rather than a bare attribute set now, so a caller that imports it
  must pass a host. `flake.nix` and `rebuild.sh` pass the configuration name; a bare import
  passes `{ }` and gets the shared values with no overlay.
- Accepted cost: the guest is one flake output, so a future machine that also runs the `vm`
  target with a different overlay would need its own guest output. That is not built.
- Accepted: nothing proves a value in an overlay was meant to differ. The overlay is trusted
  input in the same way the shared file is, and it lives outside git on purpose.
- Accepted: an overlay is invisible to CI, so a per-host value that breaks evaluation fails on
  that machine, not in the gate. The gate still proves both configurations with the overlay
  absent.

## Checks

- `nix eval --impure --json --expr '(import ./nix/personal.nix { host = "primary"; })._placeholders'`
  names every placeholder left in the merged values for a host.
- `.githooks/check --all` runs `scripts/check-docs.sh`, the shell tests, and then evaluates
  `.#darwinConfigurations.primary.system.drvPath` and `.#darwinConfigurations.mini.system.drvPath`
  with `AGENTIC_DEV_ENV_PERSONAL` exported, so a host file or overlay that stops evaluating
  fails before it reaches a machine.
- `checks.aarch64-darwin.crew-sandbox-model-wiring` fails when the guest's rendered model and
  the merged values of the host it is built from stop naming the same provider.
- `checks.aarch64-darwin.crew-targets` fails if the host the guest is built from stops running
  the `vm` target.
- The merge order itself is enforced by no automated check: no tracked file may contain a real
  overlay, so a test cannot ship one. A human re-checks it by pointing
  `AGENTIC_DEV_ENV_PERSONAL` at a directory holding a shared file and a
  `personal.mini.nix`, then evaluating
  `(import ./nix/personal.nix { host = "mini"; })` and the same expression with
  `host = "primary"`.
