# Mini bring-up

The mini is the second machine: a headless Mac mini that runs the crew while nobody sits at it.
It is `mini` in `flake.nix`'s `darwinConfigurations`, beside `primary`, and it imports the same
shared base, so the two stay identical until something is genuinely true of one of them.
Everything the mini adds is in
[hosts/mini/default.nix](../../hosts/mini/default.nix).

Part of the [agentic-dev-env README](../../README.md), which indexes every guide. Adding a
machine that does not exist yet is [adding a machine](add-a-machine.md).

## What the mini adds

- **The headless layer.** `kunchenguid/headless`, a pinned flake input, is a module rather than
  a one-off script, so a rebuild reproduces the machine: it never sleeps, it starts after a
  power cut, sshd is key-only, and the operator's account signs in automatically so a launchd
  user agent can start without anyone logging in. Automatic sign-in needs FileVault off, and
  the module warns at activation when it is on.
- **Both crew targets.** `crew.targets = [ "host" "vm" ]`: the host crew runs in the operator's
  account, and the Lima guest supplies the boundary for work placed in it. The primary Mac runs
  `[ "host" ]` only. See [crew-targets.nix](../../modules/darwin/crew-targets.nix).
- **No editor.** The VS Code cask and its home module are primary-only, because the mini has
  nobody looking at a screen.
- **Its own skills.** A skill only one machine gets goes in `home/.agents/skills-primary` or
  `home/.agents/skills-mini`; the mini's never appears on the primary Mac and the reverse.

## Rebuilding it

```bash
nix run .#rebuild -- --mini
```

With no flag the rebuild builds `primary`, so a bare `nix run .#rebuild` on the mini would build
the wrong machine. `AGENTIC_DEV_ENV_HOST=mini` does the same thing for automation, but a flag and
that variable must agree: a flag that disagrees is an error rather than a silent override.

The mini builds a reviewed commit only. Before it builds, the script fetches `origin/main` and
refuses unless `HEAD` is exactly `origin/main`, and it refuses `--allow-dirty`, which is valid
on the primary Mac only. A crewmate on a host target can edit the checkout root later activates,
so what the mini activates has to be what a human already reviewed. Push the commit and have it
reviewed first.

## The health check

`nix run .#verify-mini` is the mini's health check: one PASS or FAIL line per service, naming the
one that is down. The script behind the app is task C1 in
[docs/agentic-dev-env-task-list.md](../agentic-dev-env-task-list.md) and does not exist yet, so
the app exits non-zero until that lands.

## Where the rest of the bring-up lives

The bring-up is being built as real runs, not as prose, so the remaining steps are the open gates
in [docs/agentic-dev-env-task-list.md](../agentic-dev-env-task-list.md) rather than a procedure
this guide can claim is proven:

- **C1**, then **C2**: reboot with no display and nobody logging in, then confirm the health
  check passes over Tailscale, including that the gateway has its key and the broker has its App
  key.
- **C3**: join with a tagged, least-privilege Tailscale identity and confirm key-only SSH
  survives a reboot.
- **C4**: power-cut recovery, and one use of the break-glass path that does not depend on the
  guest.

The decisions those steps follow are in
[docs/host-split-plan.md](../host-split-plan.md), which says why the tree is split per machine
and what a machine file may own, and in
[ADR-0011](../adr/0011-mini-host-lane-is-trusted.md), which records what the mini's host lane is
trusted with and why the VM is the boundary for untrusted work.
