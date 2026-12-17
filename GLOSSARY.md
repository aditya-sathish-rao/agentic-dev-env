# Glossary

The words [agentic-dev-env](README.md) uses in its own, narrow sense. If a term in the README, an ADR or a config file is unfamiliar, look it up here.

## How to use this page

- **First time through?** Read [The concept map](#the-concept-map), then the sections in order. They follow the guides: the machine, config delivery, secrets, the agent crew and its sandbox, and the checks.
- **Looking for one term?** Use the [A to Z index](#a-to-z-index).
- **Hit a command you do not recognise?** See [Commands at a glance](#commands-at-a-glance).

## The concept map

The repo builds a Mac, runs a crew of agents on it, and keeps secrets and network access under tight control.

```mermaid
flowchart TB
    subgraph HOST["Host: your Mac"]
        direction TB
        subgraph MACHINE["The machine"]
            FLAKE["Flake + flake.lock"] --> ND["nix-darwin<br/>system"]
            FLAKE --> HM["home-manager<br/>user"]
            HM --> FILES["Linked, rendered<br/>and seeded files"]
        end

        subgraph CUSTODY["Secret Custody"]
            AV[("Automic Vault")] --> INJ["inject"]
        end

        MATE["mate"] --> FM["First mate"]
        FM --> CM["Crewmates"]
        FM --- SUP["Supervision branch"]

        subgraph SBX["Host-side sandbox services"]
            PROXY["Egress proxy"]
            BROKER["Token broker"]
        end
    end

    subgraph GUEST["Guest: the crew VM"]
        AGENT["agent account<br/>no privilege"]
    end

    INJ -. "key per process" .-> FM
    FILES -. "settings, AGENTS.md, skills" .-> FM
    CM -. "run as" .-> AGENT
    AGENT -- "only way out" --> PROXY
    AV -. "App private key" .-> BROKER
    BROKER -. "one repo, under an hour" .-> CM
```

## A to Z index

[agent account](#agent-account) · [agentic-dev-env link](#agentic-dev-env-link) · [Activation](#activation) · [ADR](#adr) · [Additive](#additive-homebrew) · [AGENTS.md](#agentsmd) · [Approval](#approval) · [Automic Vault](#automic-vault) · [av](#av) · [Captain](#captain) · [Cask](#homebrew-brew-cask) · [check](#check) · [Companion CLIs](#companion-clis) · [crew-dispatch.json](#crew-dispatchjson) · [crew VM](#crew-vm) · [Crewmate](#crewmate) · [Declarative](#declarative) · [egress proxy](#egress-proxy) · [Effort](#effort-thinking-level) · [First mate](#first-mate) · [Firstmate](#firstmate) · [Flake](#flake) · [guest](#guest) · [hardening](#hardening) · [harness](#harness) · [herdr](#herdr) · [home-manager](#home-manager) · [host](#host) · [identity](#identity) · [Impure evaluation](#impure-evaluation) · [inject](#inject) · [isotope](#isotope) · [Lima](#lima) · [mate](#mate) · [model gateway](#model-gateway) · [model policy](#model-policy) · [nix-darwin](#nix-darwin) · [Nix store](#nix-store) · [personal.nix](#personalnix) · [pi](#pi) · [pi wrapper](#pi-wrapper) · [principle skill](#principle-skill) · [Rebuild](#rebuild) · [rendered file](#rendered-file) · [scan finding](#scan-finding) · [Secret Custody](#secret-custody) · [seeded file](#seeded-file) · [Skill](#skill) · [supervision branch](#supervision-branch) · [tap](#tap) · [token broker](#token-broker) · [Worktree](#worktree)

---

## 1. The machine

How the Mac itself is defined and built.

### declarative

You describe _what_ the machine should look like (these packages, these settings, these apps) rather than listing the steps to get there. The tooling works out the steps, and re-running it converges on the same result.

### flake

A Nix project with a standard entry file, `flake.nix`, that lists its **inputs** (nixpkgs, nix-darwin, home-manager, nix-homebrew, the Automic Vault tap, pi) and what it produces. Here it produces the macOS system configuration. `flake.lock` pins every input to an exact version, so updating one is a deliberate act (for example `nix flake update pi`, then `./rebuild.sh`).

### nix-darwin

Declares the **system layer** of macOS: defaults, fonts, the Tailscale daemon and Homebrew. Lives in `modules/darwin/configuration.nix` and `modules/darwin/tailscale.nix`.

### home-manager

Declares the **user layer**: packages, zsh, starship, git config and the links that put files into `$HOME`. Lives in `modules/home/home.nix`. It runs _last_ during a rebuild.

### Nix store

The read-only directory where Nix keeps everything it builds. A program that must rewrite its own config cannot write through a link into it, which is why a [seeded file](#seeded-file) exists.

### impure evaluation

Nix normally evaluates a flake without looking at your environment. This repo evaluates **impurely** (`nix build --impure`) so that [identity](#identity) can be read from environment variables. The result is that the configuration belongs to whoever runs the script.

### identity

The triple of username, home directory and host the configuration is built for. `identity.nix` reads it from the environment at evaluation time, so the same clone configures whoever runs `./rebuild.sh`.

### host

Two meanings, depending on context:

- **The configuration name.** The `darwinConfigurations` attribute the flake builds, chosen with `./rebuild.sh --mini` on the mini, defaulting to `primary` (or `AGENTIC_DEV_ENV_HOST` for automation). It is not necessarily the machine hostname; it only names the configuration in this repo.
- **The macOS machine.** The side that runs the crew VM, as opposed to the [guest](#guest).

### rebuild

Running `./rebuild.sh`: build as you, activate as root. It is the only entry point, for a fresh machine and for re-applying changes, and it is idempotent (safe to run repeatedly).

### activation

The final rebuild step, run as root, that switches the machine to the newly built configuration. It is why you see one `sudo` prompt. See [ADR-0004](docs/adr/0004-build-as-user-activate-as-root.md).

### agentic-dev-env link

The symlink `~/.agentic-dev-env` that points at the clone. Every config path in this repo resolves through it, so `modules/home/home.nix` can name files without knowing where the clone lives.

### Homebrew, brew, cask

Homebrew handles **GUI apps** (a _cask_ is a packaged app such as VS Code or wezterm) and a few command-line tools (_brews_). Nix handles the rest.

### additive (Homebrew)

With `homebrew.onActivation.cleanup = "none"`, Homebrew only adds; an installed version is left where it is, because activation never upgrades. Anything not listed is left alone. The catch: **deleting an entry does not uninstall it**, so run `brew uninstall --cask <name>` yourself. See [ADR-0006](docs/adr/0006-homebrew-is-additive.md) and [ADR-0015](docs/adr/0015-homebrew-taps-are-immutable.md).

### tap

A Homebrew repository of formulae and casks outside homebrew-cask, declared here as `automic-vault/isotopes`. Its content is pinned as a flake input and linked on disk as an immutable store symlink, so activation never refreshes or re-clones it; see [ADR-0015](docs/adr/0015-homebrew-taps-are-immutable.md).

### isotope

A signed Homebrew formula or cask shipped by a tap; the one used here is `automic-vault/isotopes`. Homebrew loads it only because the cask entry is fully qualified and `trusted`.

---

## 2. How config files are delivered

Every config file reaches `$HOME` one of three ways, and the way decides whether an edit needs a rebuild.

```mermaid
flowchart LR
    Q{"Which kind<br/>of file?"} --> A["Linked file<br/>points at the repo<br/>edit it: instant on the laptop"]
    Q --> B["Rendered file<br/>Nix generates it<br/>edit the module or<br/>personal.nix, rebuild"]
    Q --> C["Seeded file<br/>written once,<br/>then owned by the app"]
```

### linked file

A symlink from `$HOME` back into this repo. Edit the file in the repo and the change is live: **no rebuild**. Examples: wezterm, neovim, herdr, pi's `AGENTS.md`, skills.

The headless [mini](docs/guides/mini-bringup.md) does not link these: `crew.liveLinks` is `false` there, so the same files are copied into the read-only store and an edit needs `./rebuild.sh --mini`. The files and their source of truth are the same; only whether the machine may rewrite them in place differs.

### rendered file

A file whose content Nix generates, unlike a linked file that only points at the repo. Rendered files need `./rebuild.sh` after an edit. Examples: `~/.config/git/config`, edited in `modules/home/home.nix`, and the model files (`~/.pi/agent/settings.json`, `~/firstmate/config/crew-dispatch.json`, the supervision pins), generated from `personal.nix`.

### personal.nix

The one gitignored file at the repo root holding everything personal about this machine: the first mate's model block (`firstmateModel`: provider, model, thinking level, key secret name, supervision pin) and the crew's (`crewModel`: provider, model, thinking level, key secret name, proxy upstream), because the two roles need not run the same model, the GitHub App id, the installation id and repository allowlist the [token broker](#token-broker) mints against, and the firstmate fork. Copy `personal.nix.example` to create it. `nix/personal.nix` is the tracked loader that merges it over generic defaults and hands it to every module as `personal`. Because a flake in a git repo cannot see an untracked file, `rebuild.sh` and `.githooks/check` export its absolute path as `AGENTIC_DEV_ENV_PERSONAL`.

### seeded file

A file Nix writes once into `$HOME` as a real, user-owned file and then leaves alone on later rebuilds, because the application itself writes it. VS Code's `settings.json` is the only one: its atomic saves cannot write through a link into the read-only store, so a rebuild seeds it only when it is missing or still the old store link. To restore defaults, delete it and run `./rebuild.sh`. See [ADR-0008](docs/adr/0008-vscode-owns-its-settings.md).

---

## 3. Secrets

### Secret Custody

The Automic Vault store that holds every secret this machine needs, behind its own approval. Tools read from it through [inject](#inject); the secret itself is never written to a dotfile.

### Automic Vault

The macOS menu bar app that fronts Secret Custody. It must be running for any `av` command that needs approval, otherwise you get `approval service is not running`.

### av

The Automic Vault command-line tool, installed by the app's **Install av CLI** button into a root-owned `/usr/local/bin/av`.

### inject

`av inject NAME -- command` runs a command with one vault secret in its environment for the life of that process. It is how secrets reach tools here: nothing becomes ambient in the shell.

### approval

The prompt Automic Vault shows when something asks for a secret. Granting **Allow Launcher** to WezTerm for the secret named by `firstmateModel.keySecret` (`MODEL_API_KEY` in the example) stops it asking on every `mate` launch.

### hardening

`av harden`: replacing a tool's own credential handling with a launcher that asks the vault for approval. A hardened tool keeps no usable secret of its own. Check with `av doctor gh`.

### scan finding

A result reported by `av scan`, with a severity such as HIGH or medium. A finding is fixed, accepted with a reason, or left as a manual step. The current list is the [scan findings](docs/guides/secrets.md#security-scan-findings) in the secrets guide.

---

## 4. The agent crew

### harness

The agent program that runs a model, such as pi. Here pi is the only one, for the first mate and for crewmates alike, so the model can change without the harness changing. See [ADR-0005](docs/adr/0005-pi-only-harness.md).

### pi

The harness. It comes from its own flake input, so its version moves only when `flake.lock` does. Update it with `nix flake update pi` then `./rebuild.sh`, never `pi update pi`.

### pi wrapper

`home/.local/bin/pi`, a thin script that shadows the real `pi`. A fresh crewmate pane has no model key, so the wrapper reads both roles' secret names from `~/.config/agentic-dev-env/firstmate-model-key-secret` and `~/.config/agentic-dev-env/crew-model-key-secret` (generated from `personal.nix`), picks by launch shape - a dispatched crewmate launch carries `--model` and gets the crew key, any other launch gets the first mate key - and re-runs itself under `av inject`. If `av` fails the launch stops rather than running signed out. Probes that need no key (`--help`, `--version`, `--list-models`, `auth`, `update`) pass straight through.

### mate

The shell alias that starts the crew. It injects the first mate's key into the first mate only: roughly `av inject +<firstmateModel.keySecret> -- env FM_BACKEND=herdr pi`, where the secret's name comes from `personal.nix`.

### Firstmate

The open-source project ([kunchenguid/firstmate](https://github.com/kunchenguid/firstmate)) that `./rebuild.sh` clones from the `firstmate.fork` in `personal.nix` to `~/firstmate`, then pins to `home/firstmate/expected-commit`. After that first clone the tree is firstmate's own: it updates itself with `/updatefirstmate`, so a rebuild never updates it.

### first mate

The pi session started by `mate` inside `~/firstmate`. It is the only agent you talk to: it turns a request into parallel tasks and hands them to crewmates.

### crewmate

An agent a first mate spawns for one task, in its own herdr tab and git worktree. Here it is pi on the crew model (`crewModel` in `personal.nix`), named explicitly in `crew-dispatch.json`.

### captain

The human in the main conversation with the first mate. "Captain-worthy" means something that needs a human decision.

### supervision branch

Firstmate's second conversation, beside the captain's chat, that triages fleet wakes in a model and escalates only what the captain should see. This repo pins it to the `firstmateModel.supervision` values at `low` effort through the generated `~/firstmate/config/supervision-branch-*` files, while the captain's own conversation keeps `settings.json`'s model and effort. (Inside the guest the pins follow the crew model, the only provider the guest configures.)

### crew-dispatch.json

`~/firstmate/config/crew-dispatch.json`, generated from `personal.nix`. It declares the harness, provider and model crewmates use (the `crewModel` block), so they never inherit the first mate's model from `settings.json`.

### effort (thinking level)

How hard a model is asked to think before answering. The default is `high` (`defaultThinkingLevel`); the supervision branch is pinned to `low`.

### herdr

The terminal multiplexer that hosts the first mate and crewmates in tabs and panes, and provides the event stream the fleet watcher listens to. Pinned in `nix/crew-tools` and installed by a rebuild.

### worktree

A git feature giving an extra working directory for the same repository. Each crewmate gets its own, so parallel tasks never collide.

### companion CLIs

Helper tools firstmate expects: `gh-axi`, `chrome-devtools-axi`, `tasks-axi`, `quota-axi`, `lavish-axi`, `treehouse`, `no-mistakes`. They are not in nixpkgs, so this repo builds each from its published artifact and pins it in [`nix/crew-tools/pins.nix`](nix/crew-tools/pins.nix); a rebuild installs them. See [the crew guide](docs/guides/crew.md#the-crews-tools).

### AGENTS.md

The single copy of the global agent instructions, `home/AGENTS.md`, linked to `~/.pi/agent/AGENTS.md`. The `~/.claude/CLAUDE.md` and `~/.claude/AGENTS.md` links remain for any agent that still looks there.

### skill

A folder of instructions an agent can load for a kind of work. Everything under `home/.agents/skills` is linked into `~/.agents/skills` and `~/.claude/skills`, so adding one needs **no change to `modules/home/home.nix`**.

### principle skill

One leaf skill under `home/.agents/skills/software-engineering-principles`, vendored from pstack (MIT, Lauren Tan) and linked into `~/.agents/skills`. It keeps `disable-model-invocation: true`, so it loads only on request; the local `engineering-principles` skill is the index that makes it apply, and `home/AGENTS.md` makes that index mandatory. See [ADR-0007](docs/adr/0007-engineering-principles-are-skills.md).

---

## 5. The crew sandbox

The sandbox is the isolation layer around the agents: one VM, one narrow way out to the network, and short-lived, single-repo GitHub credentials. It is driven by the `crew-sandbox` command.

```mermaid
flowchart LR
    subgraph GUEST["Guest: crew VM (Lima)"]
        AG["agent account<br/>no sudo, no privileged group,<br/>no readable firewall config"]
    end

    subgraph HOST["Host: macOS"]
        PX["egress proxy 3128<br/>+ model gateway 3130<br/>at 192.168.5.2"]
        BK["token broker"]
        V[("Vault<br/>GitHub App key")]
    end

    NET["Allowed hosts<br/>egress-allow, ports 443 and 80"]
    GHB["GitHub<br/>one repo from repos-allow"]

    AG -- "CONNECT and /model<br/>the only way out" --> PX
    PX -- "allowed" --> NET
    PX -. "everything else refused" .-> X(("blocked"))
    V --> BK
    BK -.- TOK["installation token, under 1 hour,<br/>revoked at teardown"]
    AG --> GHB
```

### crew VM

The one [Lima](https://lima-vm.io) guest defined by [`crew-sandbox` v0.1.0](https://github.com/aditya-sathish-rao/crew-sandbox/blob/v0.1.0/internal/lima/lima.yaml), which runs the untrusted lane; a crewmate on the [host](#host) lane runs with no boundary, as [ADR-0011](docs/adr/0011-mini-host-lane-is-trusted.md) records. It is **replaced rather than patched**: changing its definition means destroying it and creating it again.

### guest

The Linux side of the crew VM, as opposed to the [host](#host). A guest property is one asserted from inside, over SSH, not read from the definition file.

### agent account

The `agent` Linux user inside the crew VM. Commands run through `crew-sandbox run` use this account, which has no sudo, no privileged group, and no readable firewall configuration.

### egress proxy

`crew-sandbox proxy`, a CONNECT proxy on the host that the guest reaches at `192.168.5.2:3128`. It holds no credentials for the allowlist route and terminates no TLS; it allows the hosts in `egress-allow` on ports 443 and 80 and refuses everything else. It is the guest's only way out. Beside it, on port 3130, the same host process carries the [model gateway](#model-gateway), the one route that holds a credential.

### model gateway

The `/model` route beside the [egress proxy](#egress-proxy). The guest's [pi](#pi) points its configured provider at `http://host.lima.internal:3130/model` through the guest's `.pi/agent/models.json`, which `modules/guest/guest-pi.nix` renders from [personal.nix](#personalnix); the gateway checks the token in `/etc/crew-model-token`, replaces it with the real model key, the secret named by `crewModel.keySecret` in `personal.nix` (`CREW_MODEL_API_KEY` in the example) that only the proxy process holds, and forwards the request to the upstream set in `crew-sandbox.nix`. It is how the guest gets a model without ever holding the model key. `crew-sandbox check model` proves the route refuses an unauthenticated request and reaches the API with the host's key. `modules/guest/guest-pi.nix` renders the guest's `settings.json` from the same place, and `checks.aarch64-darwin.crew-sandbox-model-wiring` fails when the guest and the host services name different providers.

### model policy

Which provider/model each role may run, as data: `~/.config/agentic-dev-env/model-policy.json`, generated from the `firstmateModel` and `crewModel` blocks in [personal.nix](#personalnix) - the first mate's pair, the supervision pair, the crew pair, and the pair `settings.json`, `crew-dispatch.json` and the supervision pin must carry on this machine. One rule lives in code instead: no OpenRouter model runs unless the policy names that exact pair for a role (on this machine, `meta/muse-ember-1.1` on OpenRouter). The [pi wrapper](#pi-wrapper), the `model-policy` pi extension and `model-policy-check` judge launches, sessions and generated files against it and warn (terminal, `~/.local/state/agentic-dev-env/model-policy.log`, macOS notification) without ever blocking. See [ADR-0020](docs/adr/0020-model-policy-warning.md).

### token broker

The host-side GitHub App service, started as a launchd user agent by the `crew-sandbox` Darwin module. It holds the App private key from the vault; a crewmate never sees that key. It mints only for the repositories in `personal.nix`'s `githubApp.repos`, for the installation pinned by `githubApp.installationId`, and never for the example allowlist compiled into the binary. `crew-sandbox check broker` proves token scope and revocation against GitHub; `crew-sandbox down` stops the VM and revokes every token the broker still holds.

---

## 6. Quality and decisions

### check

The tracked `.githooks/check` module that formats and lints this repo. `--staged` is the default and what git runs through `.githooks/pre-commit`; `--all` checks every tracked file, runs the identity guard tests and also evaluates the flake.

| Tool                                   | Used on                             | Kind                                              |
| -------------------------------------- | ----------------------------------- | ------------------------------------------------- |
| nixfmt, shfmt, StyLua, Prettier, Taplo | Nix, shell, Lua, web and docs, TOML | Formatters                                        |
| statix, deadnix                        | Nix                                 | Linters (block the commit)                        |
| ShellCheck                             | Shell                               | Linter                                            |
| Selene                                 | Lua                                 | Linter (`.selene/vim.yml` defines Neovim globals) |
| swiftlint, swift-format                | Swift                               | Linters, run with `--strict`                      |

### ADR

Architecture Decision Record: a short note in `docs/adr/` explaining one decision that is not obvious from the code, and why it was made.

---

## Commands at a glance

| Command                                        | What it does                                               |
| ---------------------------------------------- | ---------------------------------------------------------- |
| `./rebuild.sh`                                 | Build and apply the whole configuration                    |
| `mate`                                         | Start the first mate and its crew                          |
| `nix run .#crew-sandbox -- run -- <cmd>`       | Run a command in the guest as `agent`                      |
| `nix run .#crew-sandbox -- up` / `down`        | Start or stop the guest; `down` also revokes broker tokens |
| `nix run .#crew-sandbox -- status` / `destroy` | Inspect or delete the guest                                |
| `nix run .#crew-sandbox -- check broker`       | Mint, scope and revoke a real token against GitHub         |
| `nix flake update <input>`                     | Move one pinned input forward, then rebuild                |
| `av save <NAME>`                               | Store a secret in Secret Custody                           |
| `av inject <NAME> -- <cmd>`                    | Run a command with a secret for that process only          |
| `av harden gh` / `av doctor gh`                | Harden the GitHub CLI / check it is healthy                |
| `av scan`                                      | Audit the machine for exposed secrets                      |
| `.githooks/check --staged` / `--all`           | Format and lint changed files / everything                 |
| `brew uninstall --cask <name>`                 | Remove an app you deleted from the config                  |
