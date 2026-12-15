# Troubleshooting

Symptom, cause and fix for the failures this machine actually produces. The setup steps this
table points at are in [setup](setup.md).

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

| Symptom                                                                       | Cause                                                              | Fix                                                                                                 |
| ----------------------------------------------------------------------------- | ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------- |
| `approval service is not running` from any `av` command                       | The Automic Vault menu bar app is not running                      | `open -a "Automic Vault"` and leave it running                                                      |
| `av` asks for Approval on every `mate` launch                                 | The terminal has not been granted access to the key                | In the app: `MODEL_API_KEY`, then **Allow Launcher**, then WezTerm                                  |
| **Install av CLI** refuses to install                                         | `/usr/local/bin` is owned by your user                             | `sudo chown root:wheel /usr/local/bin`, then click Install again                                    |
| the rebuild stops saying `~/firstmate` is not a git checkout                  | Something real, not an activation stub, lives in `~/firstmate`     | Move that directory aside, then re-run `nix run .#rebuild`                                          |
| the rebuild says nix is not usable                                            | `$NIX` exists but cannot evaluate, so `personal.nix` is unreadable | Fix the Nix install, then re-run `nix run .#rebuild`                                                |
| the rebuild stops right after starting an installer                           | Xcode command line tools were missing                              | Wait for the installer, then re-run `nix run .#rebuild`                                             |
| the rebuild built the wrong machine                                           | No flag was given, so it defaulted to `primary`                    | Pass `nix run .#rebuild -- --mini` on the mini                                                      |
| the rebuild says the flag conflicts with the env var                          | `AGENTIC_DEV_ENV_HOST` disagrees with the flag                     | Drop one of them, or make them agree                                                                |
| the rebuild refuses to link `~/.agentic-dev-env`                              | `~/.agentic-dev-env` is already a real directory                   | Move or remove that directory, then re-run                                                          |
| A config file became `<path>.hm-bak`                                          | A plain file was in the way of a managed link                      | Expected. Diff it against the new link, keep what you need, delete the backup                       |
| `mate` prints `MISSING:` lines                                                | A crew tool is missing from `PATH`                                 | Run `nix run .#rebuild`, then check the paths as in [Step 3](setup.md#step-3-check-the-crews-tools) |
| `mate` cannot clone or open PRs                                               | `gh` is not hardened or healthy                                    | `av harden gh`, then `av doctor gh`                                                                 |
| A crewmate pane exits immediately                                             | `av` failed, and the wrapper stops instead of running signed out   | Check the vault app is running and the launcher is allowed                                          |
| VS Code settings changes from the repo are ignored                            | VS Code owns its real settings file after the first seed           | Delete the real file and run `nix run .#rebuild` (`-- --mini` on the mini)                          |
| `pi update pi` fails                                                          | The installed copy is in the read-only store                       | `nix flake update pi`, then `nix run .#rebuild` (`-- --mini` on the mini)                           |
| An app you removed from `modules/darwin/configuration.nix` is still installed | Homebrew is additive                                               | `brew uninstall --cask <name>`                                                                      |
