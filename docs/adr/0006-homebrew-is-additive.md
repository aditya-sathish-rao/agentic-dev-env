# 0006. Homebrew is additive, and this repo owns only the dev environment

- Status: Accepted
- Amended by: [ADR-0015](0015-homebrew-taps-are-immutable.md)
- Date: 2026-11-18

## Context

Homebrew activation ran with `cleanup = "zap"`, so this repo owned every cask and formula
on the machine: anything not listed in `configuration.nix` was removed at rebuild, together
with its preferences and support files.

That fits an appliance, where the machine exists to run this configuration. This machine is
not one. It holds a long list of apps that have nothing to do with development, and pinning
them here buys nothing: consumer apps self-update, casks come and go, several are
App Store only (which needs `masApps` and a signed-in account), and one badly behaved cask
fails `brew bundle` before home-manager ever runs. Every casual install would also become a
commit and a rebuild.

Two questions decided this: what the repo is for, and what a rebuild is allowed to delete.
The answer to both is "the dev environment, and nothing else".

## Decision

Set `homebrew.onActivation.cleanup = "none"`.

The repo keeps declaring the tools the dev workflow depends on (`wezterm`,
`visual-studio-code`, `herdr`, `node`, `av`, the hardened `gh-cli` isotope), and Homebrew
installs exactly those. Activation does not upgrade an installed one; that change is
[ADR-0015](0015-homebrew-taps-are-immutable.md). Anything else on the machine is the
user's, and no rebuild touches it.

## Consequences

- A rebuild can add but not upgrade or uninstall. Activation installs a missing entry and
  leaves an installed one where it is ([ADR-0015](0015-homebrew-taps-are-immutable.md)).
  Removing an entry from `brews`/`casks` leaves the app on disk on purpose; removing it for
  real is `brew uninstall --cask <name>` or `brew zap <name>` by hand.
- The one-time switch costs the same: the `claude-code` cask from the old harness is not
  pruned by the next rebuild, so it needs an explicit `brew uninstall --cask claude-code`.
- The declared list stops being an inventory of the machine, so drift is expected and
  accepted. `brew bundle check` no longer answers "is this machine per spec", because
  there is no spec for apps this repo does not own.
- The Automic Vault tap is now `nix-homebrew.mutableTaps = false`, a store symlink pinned
  by `flake.lock`; see [ADR-0015](0015-homebrew-taps-are-immutable.md).
- Before `brew bundle`, activation restores `${homebrew.prefix}/var/homebrew` ownership
  to the configured Homebrew user. This repairs nested locks left by an earlier owner.
- The Homebrew writable-prefix finding stays accepted; see
  [ADR-0003](0003-accepted-homebrew-writable-risk.md).
