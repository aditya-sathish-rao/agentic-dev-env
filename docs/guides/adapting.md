# Adapting this to your machine

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

Most of this needs no changes, because the identity is dynamic.

- **Another user, home or host.** Run `nix run .#rebuild` as the account it should configure. `AGENTIC_DEV_ENV_USER` and `AGENTIC_DEV_ENV_HOME` may only name that same account and home; a different value is refused. `AGENTIC_DEV_ENV_HOST` names the `darwinConfigurations` attribute, not the machine hostname, and must agree with the `--primary`/`--mini` flag.
- **Another config file.** See the [cheat sheet](day-to-day.md#day-to-day-cheat-sheet). A file whose content Nix generates is rendered or seeded instead of linked, depending on whether the application itself writes it.
- **Homebrew is additive.** With `homebrew.onActivation.cleanup = "none"`, `brews` and `casks` are installed, an installed one is left at the version it has, and everything else on the machine is left alone. The price: deleting an entry here does not uninstall it. Run `brew uninstall --cask <name>` (or `brew zap <name>`). See [ADR-0006](../adr/0006-homebrew-is-additive.md).
- **The Automic Vault tap.** The cask is not in homebrew-cask, so its tap is a flake input (`automic-vault-tap`, `flake = false`) owned by `nix-homebrew.taps` as an immutable store symlink; `homebrew.taps` does not declare it. Activation never upgrades an installed app, and the cask carries `auto_updates true`, so after a tap bump you run one command by hand: `brew upgrade --cask automic-vault/isotopes/automic-vault`, or `brew reinstall --cask automic-vault/isotopes/automic-vault` to force the tap's version. The cask entry must stay fully qualified and `trusted`. See [ADR-0015](../adr/0015-homebrew-taps-are-immutable.md).
- **A different model or provider.** Edit `personal.nix` (the model, provider and supervision pin all live there), then `nix run .#rebuild`. The model files are generated, so a hand edit to `~/.pi/agent/settings.json` is replaced on the next activation.

## Design decisions (ADRs)

Decisions that are not obvious from the code are recorded in [`docs/adr/`](../adr); its
[README](../adr/README.md) indexes every record and its status.
