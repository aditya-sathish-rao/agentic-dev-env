# 0015. Homebrew taps are immutable, and activation never upgrades

- Status: Accepted
- Date: 2026-12-07
- Amends: [ADR-0006](0006-homebrew-is-additive.md)

## Context

[ADR-0001](0001-homebrew-taps-stay-mutable.md) kept `nix-homebrew.mutableTaps = true` so
`cleanup = "zap"` could un-tap a tap it no longer declared, and later, after
[ADR-0006](0006-homebrew-is-additive.md) made activation additive, for `autoUpdate` and
manual `brew` writes. A writable tap is also a tap `brew update` can refresh, re-clone or
replace, which defeats the point of pinning it as a flake input. B5 closed that hole:
`mutableTaps = false`, `autoUpdate = false`, `upgrade = false`.

That switch exposed three things the old record did not have to answer.

First, it is a state change and the code assumed the destination state. While taps were
mutable, activation left a real `/opt/homebrew/Library/Taps` directory. nix-homebrew's
immutable branch synthesizes `Taps` as one store symlink and its generated
`setup-homebrew` script aborts if a real directory is in the way, before Homebrew or
home-manager runs. `nix-homebrew.autoMigrate` does not cover this: it only fires when a
Homebrew nix-homebrew did not install occupies `Library/Homebrew`, and by design it keeps
`Library/Taps` (its own test asserts the tap survives a nuke). The first rebuild after the
switch therefore needs a real reconciliation step.

Second, `upgrade = false` makes nix-darwin pass `--no-upgrade` to `brew bundle`. Homebrew's
bundle cask code returns "skip" for an installed cask when `no_upgrade` is set
(`upgrading?` returns false), so an installed cask is skipped in `preinstall!` before
`--force` is ever consulted. `extraFlags = [ "--force" ]` does not change that, because
force only reaches the install path taken when a cask is missing or actually upgrading. A
tap bump therefore never reaches an already-installed app.

Third, the cask declares `auto_updates true`, so the app updates itself from the vendor
channel. The lock owns the tap source and nothing else. That is legitimate, but it has to
be the recorded story instead of an implied one.

The tap was also declared twice: `nix-homebrew.taps` with the clone path
`automic-vault/homebrew-isotopes` and `homebrew.taps` with the Homebrew name
`automic-vault/isotopes`. They resolve to the same directory while the symlink exists, but
if the symlink is missing the Brewfile line can clone the network tap, which is a second
source of the same content.

## Decision

`nix-homebrew.taps` is the one owner of the tap, keyed by the directory Homebrew reads,
`automic-vault/homebrew-isotopes`, with `mutableTaps = false`. `homebrew.taps` does not
declare it. The tap on disk is exactly the source tree `flake.lock` pins, and the `brew`
wrapper nix-homebrew generates exports `HOMEBREW_NO_AUTO_UPDATE=1`, so nothing reaches the
network to replace it.

`system.activationScripts.setup-homebrew.text` in `configuration.nix` prepends a
reconciliation step with `lib.mkBefore`. If `${homebrew.prefix}/Library/Taps` exists and is
not a store symlink, it moves the directory to `Taps.pre-nix-darwin` (with a timestamp
suffix if that name is already taken) and says so. Nothing is deleted: every tap a human
put there stays in the moved directory. nix-homebrew's step then links the pinned tree
into the now-free path. A second activation finds the store symlink and does nothing.

Activation installs what is missing and leaves every installed version where it is.
`homebrew.onActivation` keeps `autoUpdate = false`, `upgrade = false` and
`extraFlags = [ "--force" ]`, and `cleanup = "none"` per ADR-0006.

A tap bump is three steps, and only the first two are automated:

```sh
nix flake update automic-vault-tap   # pin the tap source
./rebuild.sh                         # materialize it at Library/Taps
# then, once, by hand, because activation never upgrades:
brew upgrade --cask automic-vault/isotopes/automic-vault     # tap version is newer
brew reinstall --cask automic-vault/isotopes/automic-vault   # force the tap's version
```

Use `upgrade` when the tap moved forward, and `reinstall` to put the tap's version over an
installed one regardless of direction. The app can still update itself from its own
channel after that, so the installed version is not evidence that the bump did not happen.

## Consequences

- The first rebuild after the switch converges instead of aborting; afterward it is
  idempotent. The operator does not move anything by hand.
- The previous taps, including any a human added, are preserved at
  `Library/Taps.pre-nix-darwin`. They are no longer read by `brew`; re-add what you need
  under `nix-homebrew.taps`. Delete the directory when you are sure.
- `brew update`, `brew tap` and `brew untap` cannot change the pinned tap; refreshing it
  means a flake update and a rebuild.
- Taps cannot be un-tapped by activation. That is accepted because `cleanup = "none"`
  already means activation never removes anything (ADR-0006).
- A tap bump needs the explicit `brew upgrade`/`brew reinstall` above. Forgetting it leaves
  the app at its old version while the tell-tale is a `flake.lock` diff with no matching
  app version. That is the failure mode this record owns.
- The installed app version is outside the lock entirely, both through `--no-upgrade` and
  through `auto_updates true`.

## Checks

No automated check enforces the version story or the tap ownership; a human re-checks by:

- reading the generated activation for primary and confirming the reconciliation runs
  before nix-homebrew's guard:

  ```sh
  nix eval --impure --raw \
    .#darwinConfigurations.primary.config.system.activationScripts.homebrew.text |
    grep -n 'Taps.pre-nix-darwin\|is_occupied'
  ```

- confirming the tap is declared once: `grep -n 'automic-vault/homebrew-isotopes' configuration.nix`
  matches `nix-homebrew.taps` and nothing under `homebrew.taps`.

`.githooks/check --all` runs `homebrew-state-owner` in `flake.nix`, which only asserts the
`var/homebrew` ownership line is still in the activation text; it does not check the tap
migration or the upgrade policy.
