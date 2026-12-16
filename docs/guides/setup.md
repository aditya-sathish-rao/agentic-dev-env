# Setup guide

Provision a fresh Mac, or re-apply changes to one that already runs this repo: what the rebuild
installs, and the few steps only you can do.

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

## What you get

- **Packages (nix):** ripgrep, fd, fzf, jq, lazygit, neovim, Hack Nerd Font, the agent harness `pi` (from its own flake input), Node, the Swift linters `swiftlint` and `swift-format` (both run with `--strict`), and the formatters and linters the commit hook runs: nixfmt, shfmt, stylua, prettier, taplo, statix, deadnix, shellcheck, selene.
- **Apps (Homebrew):** wezterm, Visual Studio Code (primary only), Automic Vault (`av`, which holds every secret this machine needs), and the `automic-vault/isotopes/gh-cli` isotope that `av harden gh` installs. herdr and Node are not here: herdr is pinned in `nix/crew-tools` and Node comes from `nixpkgs`, so the guest can run the same bytes without Homebrew.
- **Shell:** zsh with autosuggestions and syntax highlighting, the starship prompt, git aliases, the `mate` alias, and `~/.local/bin` on `PATH` (exported from `.zshrc`, because macOS `path_helper` rewrites `PATH` after `.zshenv`).
- **Configs:** wezterm, neovim, herdr, VS Code (primary only; font, terminal font, formatters), pi's agent directory (`~/.pi/agent/settings.json` is generated from `personal.nix` and owns the default model, `AGENTS.md` holds the global instructions), user-level skills under `~/.agents/skills` and `~/.claude/skills`, `~/.config/git/config` (resets Apple's ambient credential helper) and `~/.ssh/config` (Keychain-backed key).

## Before you start

- A Mac (Apple Silicon or Intel) and an admin user. Nothing in the tree hardcodes the username: `identity.nix` reads it from the environment when the flake is evaluated. See [Adapting](adapting.md) if the defaults do not fit.
- An account with the model provider (a model API key).
- About 30 minutes, most of it waiting for the first build.

## Your personal values: `personal.nix`

Everything personal about this machine lives in one gitignored file at the repo root. No tracked file names a provider, a model, a secret or a repository:

```bash
cp personal.nix.example personal.nix   # then edit it
```

It holds two model blocks - `firstmateModel` (the first mate's own model, its thinking level, its key secret name and the supervision pin) and `crewModel` (the model crewmates run, its thinking level, its key secret name and the upstream the host proxy forwards crew traffic to) - plus the GitHub App id, the installation id and repository allowlist the token broker mints against, and the firstmate fork. A secret's name goes there; its value goes in Automic Vault. `nix/personal.nix` is the tracked loader: it merges your file over generic defaults, so a clone without `personal.nix` still evaluates. Because the file is untracked, `nix run .#rebuild` and `nix run .#check` export its absolute path as `AGENTIC_DEV_ENV_PERSONAL`; a flake in a git repo cannot see untracked files any other way.

The model files are generated from it at activation, so each model really is declared once: `~/.pi/agent/settings.json`, `~/firstmate/config/crew-dispatch.json` and the two supervision pins are rendered, not linked. Changing the model is an edit to `personal.nix` plus `nix run .#rebuild`.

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
    E --> F["3. Open a new terminal<br/>and check the crew's tools"]
    F --> G["4. Automic Vault manual steps"]
    G --> H["5. Run mate"]
    H --> I{"Any MISSING: lines?"}
    I -- "yes" --> I1["Run nix run .#rebuild"]
    I1 --> H
    I -- "no" --> K(["Ready"])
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

| Run                                         | To                                                                                                                           |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| `nix run .#rebuild`                         | build and activate this machine; `nix run .#rebuild -- --mini` on the mini                                                   |
| `nix run .#check`                           | the whole repo gate; `nix run .#check -- --staged` for the commit hook's mode                                                |
| `nix run .#update-pins -- <tool> [version]` | bump the npm tools, treehouse, no-mistakes and graphify; herdr is pinned by hand ([crew guide](crew.md#bumping-a-crew-tool)) |
| `nix run .#verify-mini`                     | the mini's health check: one PASS, FAIL or SKIP line per check, naming the one that is down, and exit 1 if anything fails    |
| `nix run .#tag-known-good`                  | record this commit as known-good on this machine, after the health check and the full gate have passed                       |

Run one from anywhere inside the clone, and put its own arguments after `--`, which is how `nix run` separates its flags from the app's. A Mac with no nix yet is the one exception, because there is nothing to evaluate a flake with: the first rebuild is the script itself, `./rebuild.sh`, which installs Determinate Nix and takes over from there.

The rebuild is idempotent and is the only entry point, on a fresh machine and on an existing one. With no flag it builds `primary`, so a bare `nix run .#rebuild` is right on the Mac you sit at; on the mini, pass `--mini` after `--`. It installs Determinate Nix when the machine has none, then clones [firstmate](https://github.com/kunchenguid/firstmate) from `personal.nix`'s `firstmate.fork` to `~/firstmate` over HTTPS, adds upstream as a second remote and pins the clone to `home/firstmate/expected-commit`. Only then does it build and activate, so a fresh machine never needs a manual clone first. After that first clone the tree is firstmate's own: `/updatefirstmate` is what moves it. See [How a rebuild works](#how-a-rebuild-works) for the rest. When it finishes, **open a new terminal**.

## Step 3: check the crew's tools

Nothing to install. The rebuild already installed the crew's CLIs from Nix: the five `-axi`
CLIs, `chrome-devtools-mcp`, `treehouse`, `no-mistakes`, herdr and graphify, all pinned in
[`nix/crew-tools/pins.nix`](../../nix/crew-tools/pins.nix), plus the `nodejs_24` from nixpkgs
that the npm CLIs run on. Check they resolve into your profile:

```bash
for t in gh-axi chrome-devtools-axi tasks-axi quota-axi lavish-axi chrome-devtools-mcp treehouse no-mistakes herdr graphify node; do
  printf '%s\t%s\n' "$t" "$(command -v "$t")"
done
```

Every path should sit under `/etc/profiles/per-user/<user>/bin`. Bumping a version, the
`-axi setup hooks` lines that are no longer part of setup, and removing copies left by the old
installers are all in [the crew guide](crew.md#the-crews-tools).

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
   av save MODEL_API_KEY        # the first mate's key
   av save CREW_MODEL_API_KEY   # the crew's key
   ```

   The names are `firstmateModel.keySecret` and `crewModel.keySecret` in `personal.nix`, and the example uses `MODEL_API_KEY` and `CREW_MODEL_API_KEY`; save the names you configured, not the example. The keys now live only in Automic Vault and reach each agent through `av inject`.

4. **Let the terminal inject it.** In the app: select each secret name from `personal.nix` (`MODEL_API_KEY` and `CREW_MODEL_API_KEY` in the example), then **Allow Launcher**, then WezTerm. Without this, `av inject` asks for Approval on every launch.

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

`mate` starts the first mate with the model key injected for that process only. If it reports
anything as `MISSING:`, a crew tool is not resolving from the profile: run `nix run .#rebuild`
and check the paths in [Step 3](#step-3-check-the-crews-tools).

## Setup checklist

- [ ] `personal.nix` created from the example, with `firstmate.fork` set
- [ ] `nix run .#rebuild` completed, or `./rebuild.sh` on a Mac that had no nix (Nix installed, firstmate cloned), and a new terminal opened
- [ ] crew tools resolve under `/etc/profiles/per-user/<user>/bin`
- [ ] Automic Vault running, `av` installed
- [ ] the secrets named by `firstmateModel.keySecret` and `crewModel.keySecret` in `personal.nix` saved (`MODEL_API_KEY` and `CREW_MODEL_API_KEY` in the example), and the launcher allowed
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
- `home-manager.backupFileExtension = "hm-bak"` (in `modules/home/home-manager.nix`) means a plain file at a managed path, such as an old generated `~/.config/git/config`, is moved to `<path>.hm-bak` instead of aborting every link.
