# Setup guide

Provision a fresh Mac, or re-apply changes to one that already runs this repo: what the rebuild
installs, and the few steps only you can do.

Part of the [agentic-dev-env README](../../README.md). The rest of the README has
[what this is](../../README.md#the-idea) and the
[repository layout](../../README.md#repository-layout); the other guides are indexed there.

## What you get

- **Packages (nix):** ripgrep, fd, fzf, jq, lazygit, neovim, Hack Nerd Font, the agent harness `pi` (from its own flake input), the Swift linters `swiftlint` and `swift-format` (both run with `--strict`), and the formatters and linters the commit hook runs: nixfmt, shfmt, stylua, prettier, taplo, statix, deadnix, shellcheck, selene.
- **Apps (Homebrew):** wezterm, Visual Studio Code, Node, Automic Vault (`av`, which holds every secret this machine needs), and the `automic-vault/isotopes/gh-cli` isotope that `av harden gh` installs. herdr is not here: it is pinned in `nix/crew-tools` like the rest of the crew tooling, so the guest can run the same bytes without Homebrew.
- **Shell:** zsh with autosuggestions and syntax highlighting, the starship prompt, git aliases, the `mate` alias, and `~/.local/bin` on `PATH` (exported from `.zshrc`, because macOS `path_helper` rewrites `PATH` after `.zshenv`).
- **Configs:** wezterm, neovim, herdr, VS Code (font, terminal font, formatters), pi's agent directory (`~/.pi/agent/settings.json` is generated from `personal.nix` and owns the default model, `AGENTS.md` holds the global instructions), user-level skills under `~/.agents/skills` and `~/.claude/skills`, `~/.config/git/config` (resets Apple's ambient credential helper) and `~/.ssh/config` (Keychain-backed key).

## Before you start

- A Mac (Apple Silicon or Intel) and an admin user. Nothing in the tree hardcodes the username: `identity.nix` reads it from the environment when the flake is evaluated. See [Adapting](adapting.md) if the defaults do not fit.
- An account with the model provider (a model API key).
- About 30 minutes, most of it waiting for the first build.

## Your personal values: `personal.nix`

Everything personal about this machine lives in one gitignored file at the repo root. No tracked file names a provider, a model, a secret or a repository:

```bash
cp personal.nix.example personal.nix   # then edit it
```

It holds the model and provider every agent starts on, the thinking levels, the supervision pin, the _name_ of the vault secret holding the model key, the upstream the host proxy forwards to, the GitHub App id, the installation id and repository allowlist the token broker mints against, and the firstmate fork. A secret's name goes there; its value goes in Automic Vault. `nix/personal.nix` is the tracked loader: it merges your file over generic defaults, so a clone without `personal.nix` still evaluates. Because the file is untracked, `nix run .#rebuild` and `nix run .#check` export its absolute path as `AGENTIC_DEV_ENV_PERSONAL`; a flake in a git repo cannot see untracked files any other way.

The model files are generated from it at activation, so the model really is declared once: `~/.pi/agent/settings.json`, `~/firstmate/config/crew-dispatch.json` and the two supervision pins are rendered, not linked. Changing the model is an edit to `personal.nix` plus `nix run .#rebuild`.

## The order of operations

The order matters. `personal.nix` has to name your firstmate fork before the first rebuild, because the rebuild clones firstmate from it.

```mermaid
flowchart TD
    A["1. Clone this repo to ~/github/agentic-dev-env<br/>and set personal.nix"] --> C["2. Run nix run .#rebuild<br/>(-- --mini on the mini)"]
    C --> D0{"Running as the account<br/>to configure, not root?"}
    D0 -- "no" --> D0N["Stop and name both accounts"]
    D0 -- "yes" --> D{"Xcode command line<br/>tools installed?"}
    D -- "no" --> D1["Installer starts and the script stops.<br/>Re-run nix run .#rebuild when it finishes"]
    D1 --> C
    D -- "yes" --> E["Build and activate<br/>one sudo prompt"]
    E --> F["3. Open a new terminal"]
    F --> G["4. Install companion CLIs<br/>npm and installer scripts"]
    G --> H["5. Automic Vault manual steps"]
    H --> I["6. Run mate"]
    I --> J{"Any MISSING: lines?"}
    J -- "yes" --> J1["Approve the install or upgrade it offers"]
    J1 --> I
    J -- "no" --> K(["Ready"])
```

## Step 1: clone this repo and set your values

```bash
git clone https://github.com/aditya-sathish-rao/agentic-dev-env.git ~/github/agentic-dev-env
cd ~/github/agentic-dev-env
cp personal.nix.example personal.nix   # then edit: model, provider, key secret, App id, fork
```

`personal.nix` is gitignored and is the only file that names anything personal. Set `firstmate.fork` there: the rebuild clones firstmate from that fork. Do not clone firstmate yourself - the rebuild does it, pinned to `home/firstmate/expected-commit`.

## Step 2: rebuild

```bash
nix run .#rebuild             # this Mac; on the headless Mac mini: nix run .#rebuild -- --mini
```

Every command a person runs here is a flake app. An app needs nix and nothing else, so a fresh machine installs no second tool to be able to run one, and no README command can drift from the script behind it: each app is a two-line wrapper around the script that already owns the behaviour.

| Run                                         | To                                                                                                                          |
| ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `nix run .#rebuild`                         | build and activate this machine; `nix run .#rebuild -- --mini` on the mini                                                  |
| `nix run .#check`                           | the whole repo gate; `nix run .#check -- --staged` for the commit hook's mode                                               |
| `nix run .#update-pins -- <tool> [version]` | the only writer of the crew tool pins                                                                                       |
| `nix run .#verify-mini`                     | the mini's health check: one PASS or FAIL line per service; task C1 is not built yet, so it exits non-zero until that lands |

Run one from anywhere inside the clone, and put its own arguments after `--`, which is how `nix run` separates its flags from the app's. A Mac with no nix yet is the one exception, because there is nothing to evaluate a flake with: the first rebuild is the script itself, `./rebuild.sh`, which installs Determinate Nix and takes over from there.

The rebuild is idempotent and is the only entry point, on a fresh machine and on an existing one. With no flag it builds `primary`, so a bare `nix run .#rebuild` is right on the Mac you sit at; on the mini, pass `--mini` after `--`. It installs Determinate Nix when the machine has none, then clones [firstmate](https://github.com/kunchenguid/firstmate) from `personal.nix`'s `firstmate.fork` to `~/firstmate` over HTTPS, adds upstream as a second remote and pins the clone to `home/firstmate/expected-commit`. Only then does it build and activate, so a fresh machine never needs a manual clone first. After that first clone the tree is firstmate's own: `/updatefirstmate` is what moves it. See [How a rebuild works](#how-a-rebuild-works) for the rest. When it finishes, **open a new terminal**.

## Step 3: install the companion CLIs (manual, once)

Firstmate's helper CLIs are not in nixpkgs, so they come from their own installers. This machine runs gh-axi 0.1.51, chrome-devtools-axi 0.1.46, tasks-axi 0.2.6, quota-axi 0.1.69, lavish-axi 0.1.97, treehouse 3.1.8 and no-mistakes v1.106.1.

```bash
npm install -g gh-axi chrome-devtools-axi tasks-axi quota-axi lavish-axi
gh-axi setup hooks && chrome-devtools-axi setup hooks && lavish-axi setup hooks
curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | sh
curl -fsSL https://raw.githubusercontent.com/kunchenguid/no-mistakes/main/docs/install.sh | sh
```

`~/.local/bin` is already on `PATH`, so the treehouse and no-mistakes installers write there instead of asking to `sudo` into `/usr/local/bin`.

The three `setup hooks` lines install SessionStart hooks for Claude Code, Codex, OpenCode and Copilot CLI. Pi is not one of those targets, so they do not reach the first mate. It gets the same guidance from the `lavish` skill under `~/.agents/skills` and by calling the `-axi` CLIs directly. Keep those lines only if you also run one of those harnesses.

## Step 4: Automic Vault manual steps (once per Mac)

These are the steps Automic Vault only lets a human do. They are not automated.

1. **Start the app.** Homebrew installs it but nothing launches it, and every `av` command that needs Approval fails with `approval service is not running` until the menu bar app is up.

   ```bash
   open -a "Automic Vault"
   ```

   Grant the permission prompts (notifications, and Keychain access for the Data Protection Keychain that stores the secrets). Leave it running.

2. **Install the `av` CLI.** In the app choose **Install av CLI**. It authenticates as admin and writes a root-owned `/usr/local/bin/av`. It refuses to install into a directory you own, so if `/usr/local/bin` is user-owned, fix that and click Install again:

   ```bash
   sudo chown root:wheel /usr/local/bin
   ```

3. **Store the model key.**

   ```bash
   av save MODEL_API_KEY   # hidden input, then approve the prompt
   ```

   The key now lives only in Automic Vault and reaches every agent through `av inject`.

4. **Let the terminal inject it.** In the app: select `MODEL_API_KEY`, then **Allow Launcher**, then WezTerm. Without this, `av inject` asks for Approval on every launch.

5. **Harden `gh`.** The isotope is declared in `modules/darwin/configuration.nix`, but it does not migrate or gate anything until you run the hardener:

   ```bash
   av harden gh
   av doctor gh   # should report healthy
   ```

   Then delete the legacy `github.com` Internet password item in Keychain Access so nothing can read that token directly. Dispatching clones projects and opens PRs, so `mate` cannot do anything until `av doctor gh` is healthy.

6. **Encrypt the SSH key.** `av scan` reports `~/.ssh/id_ed25519` as a HIGH finding while it has no passphrase, and only you can type the new one:

   ```bash
   ssh-keygen -p -f ~/.ssh/id_ed25519
   ssh-add --apple-use-keychain ~/.ssh/id_ed25519
   ```

   `~/.ssh/config` is managed with `AddKeysToAgent` and `UseKeychain`, so the passphrase is stored in the macOS Keychain once and push and pull keep working without retyping it.

## Step 5: run the crew

```bash
mate
```

The first launch reports anything still missing as `MISSING:` and asks before installing or upgrading it.

## Setup checklist

- [ ] `personal.nix` created from the example, with `firstmate.fork` set
- [ ] `nix run .#rebuild` completed, or `./rebuild.sh` on a Mac that had no nix (Nix installed, firstmate cloned), and a new terminal opened
- [ ] companion CLIs installed
- [ ] Automic Vault running, `av` installed
- [ ] `MODEL_API_KEY` saved and the launcher allowed
- [ ] `av doctor gh` healthy
- [ ] SSH key has a passphrase
- [ ] `mate` starts with no `MISSING:` lines

## How a rebuild works

`nix run .#rebuild` (`-- --mini` on the mini) builds as **you** and activates as **root**. Building as the user keeps the (impure) flake evaluation tied to whoever runs it. Only the final activation needs root, so you see exactly one `sudo` prompt. The reasoning is in [ADR-0004](../adr/0004-build-as-user-activate-as-root.md).

With no flag the host defaults to `primary`, so a bare `nix run .#rebuild` works on the Mac you sit at. The mini has to ask for itself with `-- --mini`, because the default would build the wrong machine there. A flag that disagrees with `AGENTIC_DEV_ENV_HOST` is an error rather than a silent override.

```mermaid
flowchart TD
    S(["nix run .#rebuild<br/>primary by default"]) --> ID{"Running as the account<br/>to configure, not root?"}
    ID -- "no" --> IDN["Stop and name both accounts"]
    ID -- "yes" --> X{"Xcode CLT<br/>present?"}
    X -- "no" --> XI["Start installer, then stop.<br/>Re-run when done"]
    X -- "yes" --> L["Link the clone to ~/.agentic-dev-env<br/>so every config path resolves<br/>through one place"]
    L --> H["Set core.hooksPath to .githooks"]
    H --> N{"nix installed?"}
    N -- "no" --> NI["Install Determinate Nix"]
    N -- "yes" --> FM
    NI --> FM["Clone firstmate from<br/>personal.nix's fork,<br/>pin to expected-commit"]
    FM --> B["Build as you<br/>nix build --impure"]
    B --> A1["Activate as root<br/>sudo nix-env --set"]
    A1 --> A2["sudo SYSTEM/activate"]
    A2 --> BREW["Homebrew installed, then<br/>every brew and cask"]
    BREW --> HMG["home-manager runs last:<br/>user packages and config links"]
    HMG --> DONE(["Open a new terminal"])
```

A few details worth knowing:

- The script refuses to nest if `~/.agentic-dev-env` is already a real directory.
- Before it builds, the script refuses to configure root, an account other than the one running it, or a home that is not that account's real home.
- The flake is evaluated impurely, so the darwin configuration belongs to whoever runs the script.
- Home-manager runs **last**. A failure before it leaves the system switched but the user links untouched.
- `home-manager.backupFileExtension = "hm-bak"` (in `flake.nix`) means a plain file at a managed path, such as an old generated `~/.config/git/config`, is moved to `<path>.hm-bak` instead of aborting every link.
