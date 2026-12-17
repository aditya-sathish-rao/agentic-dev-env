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
- **Services through the Automic Vault Launcher Bundle.** On the mini only, the crew-sandbox
  proxy and broker start through the bundle command `/usr/local/bin/.crew-sandbox-wrapped`
  instead of the Nix store binary, so the vault sees a Verified Launcher and a Direct Access
  Rule (Allow Launcher) can pre-authorize the two key reads (`OPENROUTER_API_KEY` and
  `GITHUB_APP_PRIVATE_KEY`). The primary keeps its current wiring. Because the bundle snapshots
  the binary it was built from, a crew-sandbox pin bump changes the Nix store path and needs
  the Launcher Bundle recreated and the Allow Launcher rule re-checked. See
  [crew-sandbox.nix](../../modules/darwin/crew-sandbox.nix).
- **Two ways in, both declared.** Key-only SSH, from the headless layer, and Screen Sharing,
  switched on by hand as the recovery path. Screen Sharing authenticates with the operator
  account's password, so key-only SSH is not the machine's only way in. Both doors are declared in
  [remote-access.nix](../../modules/darwin/remote-access.nix) with the mini's values in this host
  file, and the health check fails if either changes. See
  [ADR-0018](../adr/0018-remote-access-is-declared-and-checked.md).
- **No editor.** The VS Code cask and its home module are primary-only, because the mini has
  nobody looking at a screen.
- **Read-only home files.** It takes `AGENTS.md`, the skills, the `pi` wrapper and the terminal
  configuration from this repo, like the laptop does, but copies them into the read-only Nix
  store instead of linking them. A live link would let any process running as the operator
  rewrite the instructions it is being held to, and nobody is at this machine to notice.
  `crew.liveLinks = false` in its host file is that switch; the default is the laptop's live
  links, so an edit to one of those files here needs `nix run .#rebuild -- --mini`. See
  [crew-targets.nix](../../modules/darwin/crew-targets.nix) and
  [day to day](day-to-day.md#how-config-files-reach-your-machine).

The skill directory that is the mini's alone (`home/.agents/skills-mini`) belongs to
[the agent crew](crew.md#global-instructions-and-skills), which owns how skills are wired.

## Rebuilding it

```bash
nix run .#rebuild -- --mini
```

The mini is a host target, so the host flag in [the setup guide](setup.md#how-a-rebuild-works) and
the reviewed-checkout rule in [adding a machine](add-a-machine.md#6-rebuild-it) both apply to it:
push the commit and have it reviewed before the mini will build it.

## The health check

`nix run .#verify-mini` runs `scripts/verify-mini.sh` (task C1 in
[docs/agentic-dev-env-task-list.md](../agentic-dev-env-task-list.md)), the one command that says
what is wrong with this machine. It reads the machine it runs on and changes nothing: no service
is restarted and nothing is written. The app supplies `limactl` and `jq`, which a fresh machine
does not have on `PATH`.

It prints one line per check and exits non-zero if any check fails:

```text
PASS <check>
FAIL <check>: <reason>
SKIP <check>: <reason>
```

The checks, in the order they print:

- **tailscale daemon** and **tailscale node**, as two lines. On 2026-12-15 the daemon had been up
  for 14 days while the node was logged out of the tailnet, and one line would have hidden that.
- **ssh key-only**, read from the declaration the headless module writes
  (`/etc/ssh/sshd_config.d/000-headless.conf`). `sshd -T` needs root and a password here, so the
  check reads the configuration instead. If that file cannot be read without privileges the line
  is `SKIP` with the reason.
- **remote login** and **screen sharing**, one line per door, read from `/etc/remote-access.conf`
  because macOS keeps each door as a launchd job in the system domain: `launchctl print
system/<job>` answers a normal account, with exit 0 and the job's block when the door is open
  and `Could not find service` when it is shut. A door that disagrees with the declaration fails
  in either direction, and a machine that has not been rebuilt since the declaration landed
  fails because it cannot state how it is reached. Nix declares these doors and does not switch
  them, so a rebuild onto a machine whose Screen Sharing was switched off reports FAIL here
  instead of a healthy machine with one way in.
- **auto-login user**, because the proxy and broker are launchd user agents and start with a GUI
  login. A user that is not a local account fails the check too.
- **proxy listening on 3128**, **model gateway listening on 3130** and **broker listening on
  3129**. A missing listener names the launchd agent and whether it is unloaded or exiting.
- **sandbox VM**: the Lima guest must be running. A guest that is stopped or was never created
  fails, because vm-target work cannot run in it.
- **crew service logs**: any vault approval failure a service logged after its last successful
  start. A failure followed by a later approved start is history, not a fault.

The model gateway is expected to fail while nobody is attending the machine: the proxy disables
it when the vault will not hand over the model key, and the FAIL line carries the proxy's own
reason instead of treating the absence as a script bug. That is the vault-key gap, held open by
task A6 in the task list; this command reports it and never attempts an approval itself.

## Known-good tags

Once a run of the health check and the full gate (`nix run .#check -- --all`) both pass, one
command records that moment on that machine:

```bash
nix run .#tag-known-good -- --mini
```

It creates the annotated tag `known-good-mini-YYYYMMDD` on the checked-out commit. The message
carries the commit, the machine, both commands and the exit status each returned, so a later
failure has something real to be compared against instead of a memory. It runs both checks
itself, health check first: when that fails the gate is not started, because nothing about it
could change the verdict. A caller that has just run both may hand over their exit codes
instead, with `--verify-mini-status <code> --check-status <code>`, and the message then says the
outcomes were supplied, not re-run. A checkout with modified tracked files is refused, because
the checks run on the working tree while the tag names a commit.

The tag stays local to that checkout and is never pushed. It is evidence about this machine at
one moment - running services, a joined tailnet node, a live guest - and none of that follows
from the commit, so a pushed tag would claim, for every clone and every other machine, something
only this machine ever saw. When a shared rollback target is wanted, publish the one tag
deliberately:

```bash
git push origin known-good-mini-YYYYMMDD
```

Running it again on the same day and commit is a no-op; the same day on a different commit is
refused rather than replacing the earlier evidence, so superseding one means deleting it first
with `git tag -d`.

The mini does not pass today: `nix run .#verify-mini` fails there, because the vault cannot hand
the model key to the gateway while nobody approves it and no guest exists yet. A real run
therefore refuses at the health check and tags nothing, which is the correct outcome - the tag
becomes possible after C2.

## Where the rest of the bring-up lives

The bring-up is being built as real runs, not as prose, so the remaining steps are the open gates
in [docs/agentic-dev-env-task-list.md](../agentic-dev-env-task-list.md) rather than a procedure
this guide can claim is proven:

- **C2**: reboot with no display and nobody logging in, then confirm the health check passes over
  Tailscale, including that the gateway has its key and the broker has its App key. This needs
  the vault secrets saved (A6), and the known-good tag above is the record of that pass.
- **C3**: join with a tagged, least-privilege Tailscale identity and confirm key-only SSH
  survives a reboot.
- **C4**: power-cut recovery, and one use of the break-glass path that does not depend on the
  guest.

The decisions those steps follow are in
[docs/host-split-plan.md](../host-split-plan.md), which says why the tree is split per machine
and what a machine file may own, and in
[ADR-0011](../adr/0011-mini-host-lane-is-trusted.md), which records what the mini's host lane is
trusted with and why the VM is the boundary for untrusted work.
