# Adding a machine

A machine is a configuration name in `flake.nix`: `primary` is the Mac someone sits at, `mini`
is the headless one. The name is not the macOS hostname, and nothing in the tree derives it from
the environment. Adding a third machine is copying the template in `hosts/_template/`, naming
what is true of it, adding a skills directory, and naming it in the four places that still list
machines by hand.

This guide assumes you have read [host-split-plan.md](../host-split-plan.md), which says why the
tree is split per machine and what a machine file may own.

## 1. Copy the template

```sh
cp -R hosts/_template hosts/<name>
```

`hosts/_template/default.nix` imports the shared base every Mac gets: the system defaults and
Homebrew from `modules/darwin/configuration.nix`, the Tailscale daemon, the `crew.targets`
option, the crew's host services, and `modules/home/home-manager.nix`, which gives the operator a
home. A machine that imports all of it and changes nothing else is a working machine.

Do not add `hosts/_template` itself to `darwinConfigurations`. It is nobody's machine; the checks
evaluate it so it cannot rot, and that is all it is for.

## 2. Name its targets

`crew.targets` is where the crew runs on this machine, and every module that belongs to a target
gates on it:

| Target | The crew runs in                    | Boundary                                 |
| ------ | ----------------------------------- | ---------------------------------------- |
| `host` | the operator's own macOS account    | none                                     |
| `vm`   | the Lima guest, as the `agent` user | the guest kernel, nftables and the proxy |

A Mac someone sits at runs `[ "host" ]`. A second headless machine that also runs the guest runs
`[ "host" "vm" ]`; see [hosts/mini/default.nix](../../hosts/mini/default.nix) for what else that
machine adds (the headless module, key-only sshd, automatic sign-in).

`[ ]` is allowed and means a machine runs no crew at all: the crew's host services are declared
only when the list is not empty, and the home half of the crew's wiring is gated on `host`. That
is a plain workstation rather than a machine this template describes, so leave the line as it is
unless you mean it. The placement rows in `checks/invariants.nix` pin the targets each named
machine runs, so a change here is a change the gate sees.

## 3. Add what only this machine needs

Everything here is a line in `hosts/<name>/default.nix`. If both machines need it, it belongs in
the shared base instead, and `hosts/_template/default.nix` gains it too.

- **Apps:** `homebrew.casks = [ "wezterm" ]`. Homebrew is additive, so removing a line does not
  uninstall anything; see [ADR-0006](../adr/0006-homebrew-is-additive.md). A tap that is not in
  homebrew-cask is a flake input, not a line here; see
  [ADR-0015](../adr/0015-homebrew-taps-are-immutable.md).
- **A home module:** `home-manager.users.${identity.username}.imports = [ ... ]`, the way
  [hosts/primary/default.nix](../../hosts/primary/default.nix) adds the VS Code setup. The user
  is the one `modules/home/home-manager.nix` declares, so take `identity` as an argument to use
  it.
- **A personal value that differs:** create `personal.<name>.nix` beside the gitignored
  `personal.nix`. The loader merges it over the shared file on that machine only; see
  [ADR-0017](../adr/0017-personal-values-per-host-overlay.md). A value both machines share stays
  in `personal.nix`.
- **The headless layer:** a machine with no keyboard or screen imports
  `headless.darwinModules.default` and sets `headless.user`, as [hosts/mini/default.nix](../../hosts/mini/default.nix)
  does. Read its comment before you turn on automatic sign-in: it needs FileVault off.

## 4. Add its skills directory

```sh
mkdir -p home/.agents/skills-<name>
```

`modules/home/home.nix` links `home/.agents/skills-<hostName>` on that machine and nowhere else,
and it reads the directory rather than tolerating its absence, so a host without one does not
evaluate. The failure names the path, which is what it looks like:

```text
error: path '.../home/.agents/skills-studio' does not exist
```

Put a skill in it by making a directory with a `SKILL.md`, exactly as in
[adding-a-skill.md](../adding-a-skill.md). A skill name must be unique across the shared
directory and every per-machine one; `modules/home/home.nix` fails the build on a duplicate.

An empty directory is not tracked by git, so commit it with the first skill rather than a
placeholder. The link appears on that machine only: `~/.agents/skills/<skill>` and
`~/.claude/skills/<skill>`.

## 5. Name it where machines are listed

Four places still name the machines by hand. Each one is short; none of them guesses. The
examples below use `studio` as the name; substitute yours.

1. **`flake.nix`**, twice: the builder in the `let`, and the output that exposes it.

   ```nix
   studio = mkDarwin "studio" ./hosts/studio/default.nix;
   ...
   darwinConfigurations = {
     inherit
       primary
       mini
       studio
       ;
   };
   ```

2. **`scripts/lib/rebuild-lib.sh`**: the flag, the usage text, and the validation list, which
   `rebuild.sh` sources. Without this the script refuses the name, because it accepts only
   `primary` and `mini`. `tests/rebuild.test.sh` pins those names too, so the cases that expect
   a name such as `desktop` to be refused keep holding.

   ```bash
   --studio) HOST=studio ;;
   ...
   case "$HOST" in
     primary | mini | studio) ;;
     *) echo "==> host: AGENTIC_DEV_ENV_HOST must be primary, mini or studio, got '$HOST'." >&2; exit 1 ;;
   esac
   ```

   `AGENTIC_DEV_ENV_HOST=<name> ./rebuild.sh` works too once the validation list accepts the
   name, which is the path automation takes.

3. **`.githooks/check`**: the `for host in primary mini` loop in `--all` mode. A machine missing
   from it is never evaluated by the gate, so a broken host file reaches main.

4. **`checks/invariants.nix`**: the `hosts` set and the matching `expectedTargets` row. The
   placement row is what pins each machine's targets, so a host file that silently loses one
   fails in CI rather than on the machine it names. Add `<name> = [ ... ];` with the targets you
   named in step 2.

The prose that describes the machines as a pair needs a sentence too: `README.md` and
[host-split-plan.md](../host-split-plan.md) both say "two Macs" in places. The gate checks that
paths in docs resolve, not that sentences stay true.

## 6. Rebuild it

```sh
./rebuild.sh --<name>
```

The first run on a fresh Mac does everything [the setup guide](setup.md) lists: installs
Determinate Nix if it is missing, links the clone to `~/.agentic-dev-env`, clones firstmate,
builds as you and activates as root. The host target refuses a checkout with modified tracked
files, and it builds `origin/main` only, because a crewmate on that machine can edit the tree
root later activates; `--allow-dirty` exists on `primary` alone. See
[ADR-0004](../adr/0004-build-as-user-activate-as-root.md).

Then the manual steps on that machine are the same ones: start Automic Vault, install its CLI,
store the model key, allow the launcher, harden `gh`, and add its SSH key where the machine
needs one, all in [the setup guide](setup.md#step-4-automic-vault-manual-steps-once-per-mac). A
machine that runs the guest runs `nix run .#crew-sandbox -- up` and then the sandbox gate
described in [the crew guide](crew.md#where-the-crew-runs); a machine that runs the crew's host
lane needs
`nix run .#check` to pass and the no-mistakes daemon to come up from its launchd agent.

## 7. Confirm it

```sh
nix run .#check
```

The gate evaluates each machine its host loop names, so `studio` is covered once step 5.3 is
done, and it builds the checks under `checks/`:

- `add-a-machine-template-evaluates` builds `hosts/_template/default.nix` as a host. A module
  that moves, an option that disappears, or a configuration that stops evaluating fails here
  with the error naming the change, instead of stranding the next person who copies the template.
- `add-a-machine-template-no-repository`, `-no-hostname` and `-no-secret` read the template's
  text. They fail if it grows a repository URL, a hostname, or a secret's name, because every
  machine copied from it would carry that value into a public repository.

## What the template does not do

- **It carries no personal value.** No provider, no repository, no hostname, no secret, no
  model. Those come from `personal.nix` (and `personal.<name>.nix`) through `lib/mk-darwin.nix`,
  and the checks above enforce it.
- **It does not add itself to the flake.** Step 5 is yours to do, per machine, on purpose: a
  configuration name in `darwinConfigurations` is a machine this repository activates.
- **It does not create the skills directory.** Step 4 is yours, per machine, and its absence
  fails evaluation, not silently.
- **It does not decide the crew's trust.** Which targets a machine names, and what that machine
  holds, is the decision [host-split-plan.md](../host-split-plan.md) records and
  [ADR-0011](../adr/0011-mini-host-lane-is-trusted.md) accepts for the trusted host lane.

## Keeping the template true

The template is only as good as the check that evaluates it, and the check can only prove that
what the template imports still exists. When you add a module that every Mac needs, add its
import to `hosts/_template/default.nix` in the same change, or the next machine copied from the
template quietly misses it. When you add a fixed list that names machines, step 5's list grows:
the guide is the place to say so.
