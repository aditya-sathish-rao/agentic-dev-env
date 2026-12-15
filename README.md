# agentic-dev-env

**A whole macOS dev machine, defined as code, with a built-in crew of AI coding agents.**

Run one script on a fresh Mac and you get your shell, editors, terminal, CLI tools, GUI apps, secrets handling and an agent setup (`mate`) that splits a request into parallel tasks and ships them with a crew of agents. Change a config file and, most of the time, it takes effect immediately with no rebuild.

> **New here?** Read [The idea](#the-idea), skim [The big picture](#the-big-picture), then jump to the [setup guide](docs/guides/setup.md). Unfamiliar terms are defined in [GLOSSARY.md](GLOSSARY.md). Each topic also has its own guide, indexed under [Guides](#guides).

## The idea

This repo does two jobs, and it helps to keep them separate in your head.

| Layer                 | What it does                                                                                                                                            | Built with                                                                                                                                   |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| **1. The machine**    | Declares everything installed and configured on a Mac: packages, apps, shell, editor and terminal configs, system settings.                             | [nix-darwin](https://github.com/nix-darwin/nix-darwin), [home-manager](https://github.com/nix-community/home-manager), Homebrew for GUI apps |
| **2. The agent crew** | Wires up AI agents on top of that machine: one harness (`pi`), one model provider, a coordinator (the _first mate_) and parallel workers (_crewmates_). | `pi`, [firstmate](https://github.com/kunchenguid/firstmate), herdr, Automic Vault                                                            |

Three principles run through the whole repo:

- **Everything is declarative.** The repo is the source of truth. Re-running the rebuild always converges on the same machine.
- **Edits are cheap.** Config files live in this repo and are _linked_ into `$HOME` on the laptop, so most edits take effect without a rebuild. The headless mini copies them instead, so it cannot rewrite them.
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

## Quick start

```bash
git clone https://github.com/aditya-sathish-rao/agentic-dev-env.git ~/github/agentic-dev-env
cd ~/github/agentic-dev-env
cp personal.nix.example personal.nix   # then edit: model, provider, key secret, App id, fork
nix run .#rebuild             # this Mac; on the headless Mac mini: nix run .#rebuild -- --mini
                              # no nix yet? run ./rebuild.sh instead (see the setup guide)
mate                          # run this in a new terminal (see the setup guide)
```

Between the rebuild and `mate` are the steps only you can do: install the companion CLIs, start Automic Vault, store the model key, harden `gh` and encrypt the SSH key. The [setup guide](docs/guides/setup.md) has them in order, with a checklist at the end.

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
tools.nix             formatters and linters, shared by modules/home/home.nix and the dev shell
flake.nix             inputs pinned by flake.lock (nixpkgs, nix-darwin, home-manager,
                      nix-homebrew, automic-vault/isotopes tap, pi, crew-sandbox, headless);
                      evaluated impurely
lib/                  mk-darwin.nix builds a host file into a darwin configuration;
                      guest-home.nix is the guest's Linux home-manager configuration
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

## Guides

One guide per topic; this README stays what this is, the quick start and the layout.

| Guide                                                    | What it owns                                                                                                                  |
| -------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| [Setup guide](docs/guides/setup.md)                      | a fresh Mac: personal values, the five steps, the checklist, how a rebuild works                                              |
| [Day to day](docs/guides/day-to-day.md)                  | what needs a rebuild, the cheat sheet, the checks every commit runs                                                           |
| [The agent crew](docs/guides/crew.md)                    | the cast, what `mate` does, the model and effort settings, the GitHub App and its ruleset, the global instructions and skills |
| [Secrets](docs/guides/secrets.md)                        | the vault policy, per-launch injection, rotation, and the `av scan` findings                                                  |
| [Adapting this to your machine](docs/guides/adapting.md) | another user, home, host, config file, Homebrew app, tap or model, and where the [ADRs](docs/adr/README.md) are recorded      |
| [Troubleshooting](docs/guides/troubleshooting.md)        | symptom, cause and fix                                                                                                        |
| [Mini bring-up](docs/guides/mini-bringup.md)             | the headless Mac mini: what it adds, rebuilding it, the bring-up gates still open                                             |
| [Adding a machine](docs/guides/add-a-machine.md)         | a third machine, from the template                                                                                            |

## Glossary

Shared terms (first mate, crewmate, isotope, harness, and so on) are defined in [GLOSSARY.md](GLOSSARY.md).
