# agentic-dev-env

**A whole macOS dev machine, defined as code, with a built-in crew of AI coding agents.**

Run one script on a fresh Mac and you get your shell, editors, terminal, CLI tools, GUI apps, secrets handling and an agent setup (`mate`) that splits a request into parallel tasks and ships them with a crew of agents. Change a config file and, most of the time, it takes effect immediately with no rebuild.

> **New here?** Read [The idea](#the-idea), skim [The big picture](#the-big-picture), then jump to [Setup guide](#setup-guide). Unfamiliar terms are defined in [GLOSSARY.md](GLOSSARY.md).

## Contents

1. [The idea](#the-idea)
2. [The big picture](#the-big-picture)
3. [What you get](#what-you-get)
4. [Setup guide](#setup-guide)
5. [How a rebuild works](#how-a-rebuild-works)
6. [How config files reach your machine](#how-config-files-reach-your-machine)
7. [The agent crew](#the-agent-crew)
8. [Secrets](#secrets)
9. [Quality checks](#quality-checks)
10. [Day to day cheat sheet](#day-to-day-cheat-sheet)
11. [Repository layout](#repository-layout)
12. [Adapting this to your machine](#adapting-this-to-your-machine)
13. [Troubleshooting](#troubleshooting)
14. [Security scan findings](#security-scan-findings)
15. [Design decisions (ADRs)](#design-decisions-adrs)

---

## The idea

This repo does two jobs, and it helps to keep them separate in your head.

| Layer                 | What it does                                                                                                                                            | Built with                                                                                                                                   |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| **1. The machine**    | Declares everything installed and configured on a Mac: packages, apps, shell, editor and terminal configs, system settings.                             | [nix-darwin](https://github.com/nix-darwin/nix-darwin), [home-manager](https://github.com/nix-community/home-manager), Homebrew for GUI apps |
| **2. The agent crew** | Wires up AI agents on top of that machine: one harness (`pi`), one model provider, a coordinator (the _first mate_) and parallel workers (_crewmates_). | `pi`, [firstmate](https://github.com/kunchenguid/firstmate), herdr, Automic Vault                                                            |

Three principles run through the whole repo:

- **Everything is declarative.** The repo is the source of truth. Re-running the rebuild always converges on the same machine.
- **Edits are cheap.** Config files live in this repo and are _linked_ into `$HOME`, so most edits take effect without a rebuild.
- **Secrets never sit in the environment.** Every secret lives in Automic Vault and is handed to a process only for the life of that process.

## The big picture

```mermaid
flowchart TB
    You(["You"])

    subgraph Repo["This repo: the source of truth"]
        direction TB
        RB["nix run .#rebuild<br/>the only entry point"]
        FL["flake.nix + flake.lock<br/>pinned inputs"]
        CFG["modules/darwin/<br/>system layer"]
        HM["modules/home/<br/>user layer"]
        DOT["home/<br/>config files: wezterm, nvim, herdr,<br/>vscode, pi, agent skills"]
    end

    subgraph Mac["Your Mac"]
        direction TB
        SYS["System<br/>macOS defaults, fonts, Tailscale,<br/>Homebrew apps"]
        USR["User environment<br/>CLI tools, zsh, starship, git, ssh"]
        LINKS["Linked configs in $HOME"]
    end

    subgraph Crew["Agent crew"]
        direction TB
        MATE["mate<br/>shell alias"]
        FM["First mate<br/>pi inside ~/firstmate"]
        CM["Crewmates<br/>one per task"]
    end

    AV[("Automic Vault<br/>all secrets")]
    LLM["Model API"]

    You --> RB
    RB --> FL
    FL --> CFG --> SYS
    FL --> HM --> USR
    DOT -. "symlinked" .-> LINKS
    HM --> LINKS

    You --> MATE --> FM
    FM -- "spawns" --> CM
    AV -. "av inject" .-> FM
    AV -. "av inject" .-> CM
    FM --> LLM
    CM --> LLM
    LINKS -. "settings, instructions, skills" .-> FM
```

**Reading the diagram:** you only ever run `nix run .#rebuild` (to build the machine) and `mate` (to use the crew). Everything in the middle is wiring that those two commands trigger.

## What you get

- **Packages (nix):** ripgrep, fd, fzf, jq, lazygit, neovim, Hack Nerd Font, the agent harness `pi` (from its own flake input), the Swift linters `swiftlint` and `swift-format` (both run with `--strict`), and the formatters and linters the commit hook runs: nixfmt, shfmt, stylua, prettier, taplo, statix, deadnix, shellcheck, selene.
- **Apps (Homebrew):** wezterm, Visual Studio Code, Node, Automic Vault (`av`, which holds every secret this machine needs), and the `automic-vault/isotopes/gh-cli` isotope that `av harden gh` installs. herdr is not here: it is pinned in `nix/crew-tools` like the rest of the crew tooling, so the guest can run the same bytes without Homebrew.
- **Shell:** zsh with autosuggestions and syntax highlighting, the starship prompt, git aliases, the `mate` alias, and `~/.local/bin` on `PATH` (exported from `.zshrc`, because macOS `path_helper` rewrites `PATH` after `.zshenv`).
- **Configs:** wezterm, neovim, herdr, VS Code (font, terminal font, formatters), pi's agent directory (`~/.pi/agent/settings.json` is generated from `personal.nix` and owns the default model, `AGENTS.md` holds the global instructions), user-level skills under `~/.agents/skills` and `~/.claude/skills`, `~/.config/git/config` (resets Apple's ambient credential helper) and `~/.ssh/config` (Keychain-backed key).

## Setup guide

### Before you start

- A Mac (Apple Silicon or Intel) and an admin user. Nothing in the tree hardcodes the username: `identity.nix` reads it from the environment when the flake is evaluated. See [Adapting](#adapting-this-to-your-machine) if the defaults do not fit.
- An account with the model provider (a model API key).
- About 30 minutes, most of it waiting for the first build.

### Your personal values: `personal.nix`

Everything personal about this machine lives in one gitignored file at the repo root. No tracked file names a provider, a model, a secret or a repository:

```bash
cp personal.nix.example personal.nix   # then edit it
```

It holds the model and provider every agent starts on, the thinking levels, the supervision pin, the _name_ of the vault secret holding the model key, the upstream the host proxy forwards to, the GitHub App id, the installation id and repository allowlist the token broker mints against, and the firstmate fork. A secret's name goes there; its value goes in Automic Vault. `nix/personal.nix` is the tracked loader: it merges your file over generic defaults, so a clone without `personal.nix` still evaluates. Because the file is untracked, `nix run .#rebuild` and `nix run .#check` export its absolute path as `AGENTIC_DEV_ENV_PERSONAL`; a flake in a git repo cannot see untracked files any other way.

The model files are generated from it at activation, so the model really is declared once: `~/.pi/agent/settings.json`, `~/firstmate/config/crew-dispatch.json` and the two supervision pins are rendered, not linked. Changing the model is an edit to `personal.nix` plus `nix run .#rebuild`.

### The order of operations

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

### Step 1: clone this repo and set your values

```bash
git clone https://github.com/aditya-sathish-rao/agentic-dev-env.git ~/github/agentic-dev-env
cd ~/github/agentic-dev-env
cp personal.nix.example personal.nix   # then edit: model, provider, key secret, App id, fork
```

`personal.nix` is gitignored and is the only file that names anything personal. Set `firstmate.fork` there: the rebuild clones firstmate from that fork. Do not clone firstmate yourself - the rebuild does it, pinned to `home/firstmate/expected-commit`.

### Step 2: rebuild

```bash
nix run .#rebuild             # this Mac; on the headless Mac mini: nix run .#rebuild -- --mini
```

Every command a person runs here is a flake app. An app needs nix and nothing else, so a fresh machine installs no second tool to be able to run one, and no README command can drift from the script behind it: each app is a two-line wrapper around the script that already owns the behaviour.

| Run                                         | To                                                                            |
| ------------------------------------------- | ----------------------------------------------------------------------------- |
| `nix run .#rebuild`                         | build and activate this machine; `nix run .#rebuild -- --mini` on the mini    |
| `nix run .#check`                           | the whole repo gate; `nix run .#check -- --staged` for the commit hook's mode |
| `nix run .#update-pins -- <tool> [version]` | the only writer of the crew tool pins                                         |
| `nix run .#verify-mini`                     | the mini's health check: one PASS or FAIL line per service                    |

Run one from anywhere inside the clone, and put its own arguments after `--`, which is how `nix run` separates its flags from the app's. A Mac with no nix yet is the one exception, because there is nothing to evaluate a flake with: the first rebuild is the script itself, `./rebuild.sh`, which installs Determinate Nix and takes over from there.

The rebuild is idempotent and is the only entry point, on a fresh machine and on an existing one. With no flag it builds `primary`, so a bare `nix run .#rebuild` is right on the Mac you sit at; on the mini, pass `--mini` after `--`. It installs Determinate Nix when the machine has none, then clones [firstmate](https://github.com/kunchenguid/firstmate) from `personal.nix`'s `firstmate.fork` to `~/firstmate` over HTTPS, adds upstream as a second remote and pins the clone to `home/firstmate/expected-commit`. Only then does it build and activate, so a fresh machine never needs a manual clone first. After that first clone the tree is firstmate's own: `/updatefirstmate` is what moves it. See [How a rebuild works](#how-a-rebuild-works) for the rest. When it finishes, **open a new terminal**.

### Step 3: install the companion CLIs (manual, once)

Firstmate's helper CLIs are not in nixpkgs, so they come from their own installers. This machine runs gh-axi 0.1.51, chrome-devtools-axi 0.1.46, tasks-axi 0.2.6, quota-axi 0.1.69, lavish-axi 0.1.97, treehouse 3.1.8 and no-mistakes v1.106.1.

```bash
npm install -g gh-axi chrome-devtools-axi tasks-axi quota-axi lavish-axi
gh-axi setup hooks && chrome-devtools-axi setup hooks && lavish-axi setup hooks
curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | sh
curl -fsSL https://raw.githubusercontent.com/kunchenguid/no-mistakes/main/docs/install.sh | sh
```

`~/.local/bin` is already on `PATH`, so the treehouse and no-mistakes installers write there instead of asking to `sudo` into `/usr/local/bin`.

The three `setup hooks` lines install SessionStart hooks for Claude Code, Codex, OpenCode and Copilot CLI. Pi is not one of those targets, so they do not reach the first mate. It gets the same guidance from the `lavish` skill under `~/.agents/skills` and by calling the `-axi` CLIs directly. Keep those lines only if you also run one of those harnesses.

### Step 4: Automic Vault manual steps (once per Mac)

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

5. **Harden `gh`.** The isotope is declared in `configuration.nix`, but it does not migrate or gate anything until you run the hardener:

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

### Step 5: run the crew

```bash
mate
```

The first launch reports anything still missing as `MISSING:` and asks before installing or upgrading it.

### Setup checklist

- [ ] `personal.nix` created from the example, with `firstmate.fork` set
- [ ] `nix run .#rebuild` completed, or `./rebuild.sh` on a Mac that had no nix (Nix installed, firstmate cloned), and a new terminal opened
- [ ] companion CLIs installed
- [ ] Automic Vault running, `av` installed
- [ ] `MODEL_API_KEY` saved and the launcher allowed
- [ ] `av doctor gh` healthy
- [ ] SSH key has a passphrase
- [ ] `mate` starts with no `MISSING:` lines

## How a rebuild works

`nix run .#rebuild` (`-- --mini` on the mini) builds as **you** and activates as **root**. Building as the user keeps the (impure) flake evaluation tied to whoever runs it. Only the final activation needs root, so you see exactly one `sudo` prompt. The reasoning is in [ADR-0004](docs/adr/0004-build-as-user-activate-as-root.md).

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

## How config files reach your machine

Not every config file is delivered the same way. There are three delivery modes, and knowing which one a file uses tells you whether an edit needs a rebuild.

```mermaid
flowchart LR
    subgraph REPO["Repo"]
        P["home/... configs<br/>wezterm, nvim, herdr, pi, skills"]
        G["Content written in home.nix<br/>~/.config/git/config"]
        V["home/.config/vscode/settings.json"]
    end

    subgraph HOME["Your $HOME"]
        L1["Symlink into the repo"]
        L2["Generated file<br/>read-only, from the store"]
        L3["Real file<br/>seeded once, then owned by VS Code"]
    end

    P -- "mkOutOfStoreSymlink" --> L1
    G -- "rendered at rebuild" --> L2
    V -- "copied once if missing" --> L3

    L1 -. "edit in the repo: instant" .-> L1
    L2 -. "edit home.nix, then nix run .#rebuild" .-> L2
    L3 -. "VS Code edits it directly.<br/>Delete it and rebuild to reset" .-> L3
```

| Mode          | Used for                                                                   | To change it                                                                                    |
| ------------- | -------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| **Linked**    | wezterm, neovim, herdr, pi settings, `AGENTS.md`, skills, firstmate config | Edit the file in the repo. **No rebuild.**                                                      |
| **Generated** | `~/.config/git/config`                                                     | Edit `home.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                             |
| **Seeded**    | VS Code `settings.json`                                                    | VS Code owns it after the first seed. Delete it and run `nix run .#rebuild` to restore defaults |

VS Code is the odd one out because its atomic saves cannot write through a link into the read-only Nix store. See [ADR-0008](docs/adr/0008-vscode-owns-its-settings.md).

## The agent crew

> _Talk to one agent, ship with a crew._

### Cast

| Role                   | What it is                                                                                                                                                            |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`mate`**             | A shell alias that launches the first mate with the right environment.                                                                                                |
| **First mate**         | `pi` running inside your clone of [firstmate](https://github.com/kunchenguid/firstmate) at `~/firstmate`. You talk to it. It splits a request into parallel tasks.    |
| **Crewmates**          | Worker agents, one per task, each in its own herdr tab and its own git worktree.                                                                                      |
| **Supervision branch** | A second, cheaper conversation beside your chat that triages fleet wake-ups, so the first mate is only interrupted by things that matter.                             |
| **`pi`**               | The one agent harness. Its package ships its own Node runtime and model catalog, so there is no global npm install and its version moves only when `flake.lock` does. |
| **herdr**              | The terminal multiplexer that hosts the tabs and panes.                                                                                                               |

### What happens when you run `mate`

```mermaid
sequenceDiagram
    autonumber
    actor You
    participant Mate as mate (alias)
    participant AV as Automic Vault
    participant FM as First mate (pi)
    participant HD as herdr
    participant W as pi wrapper
    participant CM as Crewmate (pi)
    participant GH as GitHub (hardened gh)

    You->>Mate: mate
    Mate->>AV: av inject +MODEL_API_KEY -- env FM_BACKEND=herdr pi
    AV-->>FM: starts pi with the key, for this process only
    You->>FM: describe what you want built
    FM->>FM: split the request into parallel tasks
    loop one per task
        FM->>HD: spawn a tab and a git worktree
        HD->>W: start pi in the new pane (no key present)
        W->>AV: re-run itself under av inject
        AV-->>CM: pi with the key, for this worker's lifetime
        CM->>GH: clone, branch, open a PR
    end
    CM-->>HD: progress and completion events
    HD-->>FM: wake only on a real transition or decision
    FM-->>You: results, and anything that needs a human call
```

Key things this shows:

- The **first mate** gets its key from `mate`. **Crewmates** get theirs from the `pi` wrapper, because herdr's server never saw the key. Each worker holds it only while it runs, and if `av` fails the launch stops instead of running signed out.
- Fleet polling never reaches a model. A bash watcher blocks on herdr's event stream, absorbs benign wake-ups itself, and wakes the supervision branch only for a real transition or decision.

### Model and effort settings

```mermaid
flowchart LR
    P["personal.nix<br/>(gitignored)<br/>provider, model, thinking level,<br/>key secret, upstream, App id, fork"]
    S["~/.pi/agent/settings.json<br/>provider: &lt;provider&gt;<br/>model: &lt;model&gt;<br/>thinking: high"]
    D["~/firstmate/config/crew-dispatch.json<br/>profile: harness pi, provider &lt;provider&gt;<br/>no model, so it inherits"]
    SB["~/firstmate/config/supervision-branch-model<br/>and supervision-branch-effort<br/>&lt;provider&gt;/&lt;model&gt; at low"]

    P -- "generated at activation" --> S
    P -- "generated at activation" --> D
    P -- "generated at activation" --> SB
    S --> FM["First mate<br/>(captain's chat)"]
    S --> CM["Crewmates"]
    D --> CM
    SB --> SUP["Supervision branch<br/>(fleet triage)"]
```

- `personal.nix` is the single source. `nix/personal.nix` merges it over generic defaults and hands it to every module as `personal`.
- `~/.pi/agent/settings.json` is generated from it and owns the model every agent starts on: `defaultProvider`, `defaultModel`, `defaultThinkingLevel`. To try another model, edit `personal.nix` and run `nix run .#rebuild`. The file is generated rather than linked because pi writes `lastChangelogVersion` into it, so a hand edit would be overwritten anyway.
- `~/firstmate/config/crew-dispatch.json` is generated too. It declares one profile and deliberately omits the model, so crewmates inherit the `settings.json` default. With `shared_quota: true`, the `quota-array-dispatch` skill resolves the declared profile in order and makes no quota call, since there is one provider and one budget.
- `supervision-branch-model` and `-effort` pin the supervision branch to the `model.supervision` values at `low` effort, while the captain keeps `high`. Routine triage is cheap, and anything captain-worthy still reaches the main conversation. A pin applies when the next `mate` session opens. `/supervision-model` rewrites these files in place, so run `nix run .#rebuild` afterwards to put the declarative pins back.

### What a rebuild automates and what it does not

| Automated by `nix run .#rebuild`                                                                                 | Manual, once                         |
| ---------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| Determinate Nix, then the firstmate clone from `personal.nix`'s fork, pinned to `home/firstmate/expected-commit` | Install the companion CLIs           |
| `pi` from the flake input                                                                                        | Store the key and allow the launcher |
| herdr from the pinned crew-tools set                                                                             | Harden `gh`                          |
| Generated model files (`settings.json`, `crew-dispatch.json`, supervision pins) and the `AGENTS.md` link         | Encrypt the SSH key                  |
| `~/.local/bin` on `PATH`                                                                                         |                                      |
| The `mate` alias in `.zshrc`                                                                                     |                                      |

Homebrew no longer prunes, so the `claude-code` cask from the old harness survives a rebuild. Run `brew uninstall --cask claude-code` once. The `opencode` package needs nothing, because it came from nix and activation replaces the profile.

### Global instructions and skills

`home/AGENTS.md` is the single copy of the global agent instructions. Pi reads it as `~/.pi/agent/AGENTS.md`. The `~/.claude/CLAUDE.md` and `~/.claude/AGENTS.md` links are kept for any agent that still looks there.

Skills live under `home/.agents/skills`. Every directory there is linked one level deep into both `~/.agents/skills` (pi and Copilot) and `~/.claude/skills` (Claude Code), so **adding a skill needs no change to `home.nix`**.

A skill that belongs to one machine only goes in `home/.agents/skills-primary` or `home/.agents/skills-mini`. Those directories are linked the same way, but only on the host they name, so a skill in `skills-primary` never appears on the mini. The host comes from the configuration name in `flake.nix`, not from the environment, so CI still evaluates both directories.

```mermaid
flowchart LR
    SK["home/.agents/skills/<br/>every machine"] --> A["~/.agents/skills<br/>pi and Copilot"]
    SK --> B["~/.claude/skills<br/>Claude Code"]
    SP["home/.agents/skills-primary/<br/>primary only"] --> A
    SP --> B
    SM["home/.agents/skills-mini/<br/>mini only"] --> A
    SM --> B
    AG["home/AGENTS.md"] --> C["~/.pi/agent/AGENTS.md"]
    AG --> D["~/.claude/CLAUDE.md<br/>~/.claude/AGENTS.md"]
```

Vendored skills are re-copied here to update: `lavish` (MIT, from [kunchenguid/lavish-axi](https://github.com/kunchenguid/lavish-axi)), `stow`, the pstack set (`bro`, `teach`, and the `principle-*` leaves in `software-engineering-principles/`), the 27 skills of [mattpocock/skills](https://github.com/mattpocock/skills) (MIT, pinned at `49dd158d1076134a641b33efb035946536778336`, the commit the `mattpocock-skills` entry in Anthropic's `claude-plugins-official` marketplace resolves to) and `graphify` (from [Graphify-Labs/graphify](https://github.com/Graphify-Labs/graphify), generated by `graphify install --project --platform agents` with the pinned binary, tag `v0.9.114` at commit `ae37e0bd4d6dc95f3ea0f50d7c154603c6458b2e`, so its `.graphify_version` must equal the `graphify` pin in `nix/crew-tools/pins.nix`). Upstream's `teach` is vendored as `matt-pocock-teach`, because the pstack `teach` already owns that name.

To add a skill, see [docs/adding-a-skill.md](docs/adding-a-skill.md).

The engineering principles apply to every agent and task. Their leaves stay exactly as pstack ships them, including `disable-model-invocation: true`, so the local `engineering-principles` skill is the model-invocable index that routes to them, and `home/AGENTS.md` makes that index mandatory for harnesses that do not surface skills. See [ADR-0007](docs/adr/0007-engineering-principles-are-skills.md).

## Secrets

**Policy:** every secret lives in Automic Vault. No secret in this repo, none in `~/.pi/agent/settings.json`, none exported from `.zshrc`.

Code that needs a secret gets it per launch, so it is never ambient in the environment:

```bash
av inject <name> -- command
```

```mermaid
flowchart LR
    subgraph Never["Never"]
        N1["Secret in the repo"]
        N2["Key in settings.json"]
        N3["export in .zshrc"]
    end

    subgraph Always["Always"]
        AV[("Automic Vault<br/>av save NAME")] --> INJ["av inject NAME -- command"]
        INJ --> PROC["One process<br/>holds the key for its lifetime"]
        PROC --> GONE(["Process exits, key is gone"])
    end
```

Pi reads its model key from `MODEL_API_KEY`, and `av inject` supplies it for the life of one process. There is no pi hardener, so the launch is where the key enters. The reasoning is in [ADR-0005](docs/adr/0005-pi-only-harness.md). `mate` expands to:

```bash
av inject +MODEL_API_KEY -- env FM_BACKEND=herdr pi
```

If a secret ever reaches git history, a stale file or a log, **rotate it at the provider** and `av save` the new value. Rewriting history is not a fix, because the old value stays readable wherever it was copied.

Need a new tool that uses a secret? Start it through `av inject`, not an exported variable. If a registry token is ever needed, `av save` it and inject it the same way instead of writing `~/.npmrc`.

## Quality checks

Every commit is formatted and linted automatically, and CI runs the same checks.

```mermaid
flowchart TD
    C(["git commit"]) --> PC[".githooks/pre-commit"]
    PC --> CHK[".githooks/check --staged"]
    CHK --> FMT["Format staged files<br/>nixfmt, shfmt, StyLua,<br/>Prettier, Taplo"]
    FMT --> RS["Re-stage only files<br/>the formatters changed"]
    RS --> LINT["Lint<br/>statix, deadnix, ShellCheck,<br/>Selene, Taplo"]
    LINT --> OK{"Findings?"}
    OK -- "yes" --> BLOCK(["Commit blocked"])
    OK -- "no" --> PASS(["Commit succeeds"])

    PUSH(["Push or pull request"]) --> CI[".github/workflows/checks.yml<br/>on macOS"]
    CI --> DEV["nix develop --impure --command<br/>./.githooks/check --all"]
    DEV --> ALL["Every tracked file,<br/>the identity and doc checks,<br/>and a flake evaluation"]
```

```bash
nix run .#check              # every tracked file, identity tests and a flake evaluation
nix run .#check -- --staged  # changed files, what the hook runs
```

- `--staged` leaves unstaged hunks in a partially staged file out of the commit.
- `--all` also runs the identity guard tests, checks that every doc link and repo path resolves, and evaluates the flake. The evaluation catches Nix errors that formatting and linting cannot, and is skipped when `nix` is not on `PATH`.
- CI uses the dev shell, which takes its tools from the pinned `nixpkgs` input, so CI and your machine run the same versions even before `nix run .#rebuild` has installed anything.
- `nix run .#rebuild` sets `core.hooksPath` for you. On any other clone, run `git config core.hooksPath .githooks`.

## Day to day cheat sheet

| I want to...                                                     | Do this                                                                                                                                                                   |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Apply a change to `home.nix`, `configuration.nix` or `flake.nix` | `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                                             |
| Change wezterm, neovim, herdr, pi or skill configs               | Edit the file under `home/`. No rebuild                                                                                                                                   |
| Change the default model                                         | Edit `personal.nix`, then `nix run .#rebuild`                                                                                                                             |
| Change VS Code settings                                          | Edit `home/.config/vscode/settings.json`, delete `~/Library/.../settings.json` (the real file), then `nix run .#rebuild`                                                  |
| Change git config                                                | Edit `home.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                       |
| Update pi                                                        | `nix flake update pi`, then `nix run .#rebuild` (`-- --mini` on the mini). **Do not** run `pi update pi`: the installed copy lives in the read-only store                 |
| Update the Automic Vault tap                                     | `nix flake update automic-vault-tap`, `nix run .#rebuild`, then `brew upgrade --cask automic-vault/isotopes/automic-vault` (never automatic)                              |
| Add a skill for every machine                                    | Add a directory under `home/.agents/skills`. No `home.nix` change                                                                                                         |
| Add a skill for one machine only                                 | Add a directory under `home/.agents/skills-primary` or `home/.agents/skills-mini`. No `home.nix` change                                                                   |
| Add a new config file                                            | Add a `$HOME`-relative target and repo path to the link table in `home.nix` via `config.lib.file.mkOutOfStoreSymlink`, then `nix run .#rebuild` (`-- --mini` on the mini) |
| Add a Homebrew app                                               | Add it to `configuration.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                                                                                         |
| Remove a Homebrew app                                            | Remove it from `configuration.nix`, **and** `brew uninstall --cask <name>` (Homebrew is additive)                                                                         |
| Store or rotate a secret                                         | `av save NAME`                                                                                                                                                            |
| Run the checks by hand                                           | `nix run .#check`                                                                                                                                                         |
| Bump a crew tool                                                 | `nix run .#update-pins -- gh-axi 0.1.52`                                                                                                                                  |
| Check the mini                                                   | `nix run .#verify-mini`                                                                                                                                                   |

## Repository layout

```mermaid
flowchart TD
    ROOT["agentic-dev-env/"]

    ROOT --> ENTRY["Entry point"]
    ROOT --> NIX["Nix definitions"]
    ROOT --> DOTS["Config files"]
    ROOT --> QA["Quality"]
    ROOT --> DOCS["Docs"]

    ENTRY --> RBS["rebuild.sh<br/>run through nix run .#rebuild"]

    NIX --> ID["identity.nix<br/>user, home, host from env"]
    NIX --> FLK["flake.nix + flake.lock<br/>pinned inputs"]
    NIX --> HD["hosts/<br/>primary, mini, _template"]
    NIX --> MD["modules/darwin/<br/>system, tailscale,<br/>crew targets, crew sandbox"]
    NIX --> MH["modules/home/<br/>user, link table, VS Code"]
    NIX --> MG["modules/guest/<br/>the vm target"]
    NIX --> TN["tools.nix<br/>formatters and linters"]

    DOTS --> HOME["home/<br/>wezterm, nvim, herdr, vscode,<br/>.pi, .agents/skills, AGENTS.md"]

    QA --> GH[".githooks/check, pre-commit"]
    QA --> TST["tests/"]
    QA --> WF[".github/workflows/"]
    QA --> LNT[".stylua.toml, selene.toml,<br/>.selene/vim.yml, .prettierignore"]

    DOCS --> ADR["docs/adr/"]
    DOCS --> GL["GLOSSARY.md"]
```

```text
identity.nix          username, home directory and host, read from the environment
identity-guard.sh     the identity refusal sourced by rebuild.sh, tested without root
tools.nix             formatters and linters, shared by home.nix and the dev shell
flake.nix             inputs pinned by flake.lock (nixpkgs, nix-darwin, home-manager,
                      nix-homebrew, automic-vault/isotopes tap, pi, headless); evaluated impurely
lib/                  mk-darwin.nix builds a host file into a darwin configuration; guest-home.nix
hosts/primary/        this Mac: the shared base, plus the VS Code cask and its home module
hosts/mini/           the headless Mac mini: the shared base, the headless layer, both crew targets
hosts/_template/      what a third machine is copied from
modules/darwin/       system: macOS defaults, fonts, Homebrew, Tailscale, the crew targets and sandbox
modules/home/         user: packages, zsh, starship, link table, rendered VS Code settings
modules/guest/        the `vm` target: the guest's pi and fleet
home/                 the config files (wezterm, nvim, herdr, vscode, .pi, .agents/skills, AGENTS.md)
docs/adr/             one record per decision that is not obvious from the code
docs/guides/          one guide per topic
GLOSSARY.md           shared terms
rebuild.sh            what nix run .#rebuild runs: fresh machine, or re-apply changes
scripts/lib/rebuild-lib.sh  the rules that script applies: host, checkout, personal, firstmate
.githooks/check       what nix run .#check runs: formatter and lint module (--staged, --all)
.githooks/pre-commit  git hook, calls check --staged
tests/                rebuild and identity guard checks run by check --all
scripts/check-docs.sh doc links and repo paths resolve; run by check --all
.github/workflows/    CI that runs check --all on macOS
.stylua.toml          Lua formatting style shared with the StyLua extension
selene.toml           Lua lint rules (.selene/vim.yml defines Neovim globals)
.prettierignore       generated and vendored files Prettier should skip
```

## Adapting this to your machine

Most of this needs no changes, because the identity is dynamic.

- **Another user, home or host.** Run `nix run .#rebuild` as the account it should configure. `AGENTIC_DEV_ENV_USER` and `AGENTIC_DEV_ENV_HOME` may only name that same account and home; a different value is refused. `AGENTIC_DEV_ENV_HOST` names the `darwinConfigurations` attribute, not the machine hostname, and must agree with the `--primary`/`--mini` flag.
- **Another config file.** See the [cheat sheet](#day-to-day-cheat-sheet). A file whose content Nix generates is rendered or seeded instead of linked, depending on whether the application itself writes it.
- **Homebrew is additive.** With `homebrew.onActivation.cleanup = "none"`, `brews` and `casks` are installed, an installed one is left at the version it has, and everything else on the machine is left alone. The price: deleting an entry here does not uninstall it. Run `brew uninstall --cask <name>` (or `brew zap <name>`). See [ADR-0006](docs/adr/0006-homebrew-is-additive.md).
- **The Automic Vault tap.** The cask is not in homebrew-cask, so its tap is a flake input (`automic-vault-tap`, `flake = false`) owned by `nix-homebrew.taps` as an immutable store symlink; `homebrew.taps` does not declare it. Activation never upgrades an installed app, and the cask carries `auto_updates true`, so after a tap bump you run one command by hand: `brew upgrade --cask automic-vault/isotopes/automic-vault`, or `brew reinstall --cask automic-vault/isotopes/automic-vault` to force the tap's version. The cask entry must stay fully qualified and `trusted`. See [ADR-0015](docs/adr/0015-homebrew-taps-are-immutable.md).
- **A different model or provider.** Edit `personal.nix` (the model, provider and supervision pin all live there), then `nix run .#rebuild`. The model files are generated, so a hand edit to `~/.pi/agent/settings.json` is replaced on the next activation.

## Troubleshooting

| Symptom                                                        | Cause                                                              | Fix                                                                                                      |
| -------------------------------------------------------------- | ------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------- |
| `approval service is not running` from any `av` command        | The Automic Vault menu bar app is not running                      | `open -a "Automic Vault"` and leave it running                                                           |
| `av` asks for Approval on every `mate` launch                  | The terminal has not been granted access to the key                | In the app: `MODEL_API_KEY`, then **Allow Launcher**, then WezTerm                                       |
| **Install av CLI** refuses to install                          | `/usr/local/bin` is owned by your user                             | `sudo chown root:wheel /usr/local/bin`, then click Install again                                         |
| the rebuild stops saying `~/firstmate` is not a git checkout   | Something real, not an activation stub, lives in `~/firstmate`     | Move that directory aside, then re-run `nix run .#rebuild`                                               |
| the rebuild says nix is not usable                             | `$NIX` exists but cannot evaluate, so `personal.nix` is unreadable | Fix the Nix install, then re-run `nix run .#rebuild`                                                     |
| the rebuild stops right after starting an installer            | Xcode command line tools were missing                              | Wait for the installer, then re-run `nix run .#rebuild`                                                  |
| the rebuild built the wrong machine                            | No flag was given, so it defaulted to `primary`                    | Pass `nix run .#rebuild -- --mini` on the mini                                                           |
| the rebuild says the flag conflicts with the env var           | `AGENTIC_DEV_ENV_HOST` disagrees with the flag                     | Drop one of them, or make them agree                                                                     |
| the rebuild refuses to link `~/.agentic-dev-env`               | `~/.agentic-dev-env` is already a real directory                   | Move or remove that directory, then re-run                                                               |
| A config file became `<path>.hm-bak`                           | A plain file was in the way of a managed link                      | Expected. Diff it against the new link, keep what you need, delete the backup                            |
| `mate` prints `MISSING:` lines                                 | A companion CLI is not installed                                   | Install it as in [Step 3](#step-3-install-the-companion-clis-manual-once), or approve what `mate` offers |
| `mate` cannot clone or open PRs                                | `gh` is not hardened or healthy                                    | `av harden gh`, then `av doctor gh`                                                                      |
| A crewmate pane exits immediately                              | `av` failed, and the wrapper stops instead of running signed out   | Check the vault app is running and the launcher is allowed                                               |
| VS Code settings changes from the repo are ignored             | VS Code owns its real settings file after the first seed           | Delete the real file and run `nix run .#rebuild` (`-- --mini` on the mini)                               |
| `pi update pi` fails                                           | The installed copy is in the read-only store                       | `nix flake update pi`, then `nix run .#rebuild` (`-- --mini` on the mini)                                |
| An app you removed from `configuration.nix` is still installed | Homebrew is additive                                               | `brew uninstall --cask <name>`                                                                           |

## Security scan findings

<details>
<summary><code>av scan</code> on 2026-11-16, and what each finding became</summary>

| Finding                                                   | Severity     | Status                                                                                                                                      |
| --------------------------------------------------------- | ------------ | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `gh-cli-keychain-access`: gh token readable by `security` | HIGH         | Fixed: the isotope is declared and `av harden gh` gates the command (see [Step 4](#step-4-automic-vault-manual-steps-once-per-mac), item 5) |
| `git-credential-fill`: ambient helper for github.com      | HIGH         | Fixed: `~/.config/git/config` resets Apple's `osxkeychain` helper, the cached `github.com` item is gone, remotes use SSH                    |
| `emudhra`: CA bundled in `/usr/local/bin/node`            | HIGH         | Fixed: the stale standalone Node 22 was removed and `node` comes from Homebrew                                                              |
| `openssh`: `~/.ssh/id_ed25519` has no passphrase          | HIGH         | Manual: see [Step 4](#step-4-automic-vault-manual-steps-once-per-mac), item 6                                                               |
| `sudo` without Touch ID                                   | medium       | Fixed: `security.pam.services.sudo_local.touchIdAuth` writes `/etc/pam.d/sudo_local`                                                        |
| OpenRouter key in `~/.claude/settings.json`               | not detected | Fixed: moved to Automic Vault and injected by `mate`; that file is no longer tracked                                                        |

Seven medium items remain. Six are `PATH` ordering (`/opt/homebrew/bin`, `/opt/homebrew/sbin`, `~/.nix-profile/bin`, each reported by the shell detector and again by the macOS process detector), which is the ordering nix-darwin and `brew shellenv` exist to produce. The seventh is the `homebrew` detector flagging `/opt/homebrew` as writable by the current user, an accepted risk explained in [ADR-0003](docs/adr/0003-accepted-homebrew-writable-risk.md).

The npm and pnpm token detectors are present but report nothing today.

</details>

## Design decisions (ADRs)

Decisions that are not obvious from the code are recorded in [`docs/adr/`](docs/adr).

| ADR                                                        | Decision                                           |
| ---------------------------------------------------------- | -------------------------------------------------- |
| [0001](docs/adr/0001-homebrew-taps-stay-mutable.md)        | Homebrew taps stay mutable (superseded by 0015)    |
| [0003](docs/adr/0003-accepted-homebrew-writable-risk.md)   | Accepted risk: `/opt/homebrew` is user-writable    |
| [0004](docs/adr/0004-build-as-user-activate-as-root.md)    | Build as the user, activate as root                |
| [0005](docs/adr/0005-pi-only-harness.md)                   | Pi is the only agent harness                       |
| [0006](docs/adr/0006-homebrew-is-additive.md)              | Homebrew is additive, never prunes                 |
| [0007](docs/adr/0007-engineering-principles-are-skills.md) | Engineering principles are skills                  |
| [0008](docs/adr/0008-vscode-owns-its-settings.md)          | VS Code owns its settings file                     |
| [0013](docs/adr/0013-graphify-is-a-crew-tool.md)           | Graphify is a crew tool, read-only for agents      |
| [0015](docs/adr/0015-homebrew-taps-are-immutable.md)       | Homebrew taps are immutable; no activation upgrade |

## Glossary

Shared terms (first mate, crewmate, isotope, harness, and so on) are defined in [GLOSSARY.md](GLOSSARY.md).
