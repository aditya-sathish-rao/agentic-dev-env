# agentic-dev-env

A whole macOS dev machine, defined as code, with a crew of AI coding agents on top.

Run one command on a fresh Mac and it builds itself: shell, terminal, editor, CLI tools, GUI
apps, secrets handling, and a crew you can hand a request to instead of driving one agent at a
time. Most config files stay in this repo and are linked into `$HOME` on the laptop, so most
changes there need no rebuild; the headless mini copies them into the read-only store instead, so
there every config edit needs a rebuild. It is for anyone starting from nothing who wants a reproducible machine - a second
machine is a name in a file, not a weekend - and who wants to ship with agents in parallel.
[GLOSSARY.md](GLOSSARY.md) defines the words used here in their own narrow sense.

## What you get

| Group        | What lands on the machine                                                                                    |
| ------------ | ------------------------------------------------------------------------------------------------------------ |
| **Packages** | ripgrep, fd, fzf, jq, lazygit, neovim, Hack Nerd Font, the harness `pi`, herdr, Node, formatters and linters |
| **Apps**     | WezTerm, VS Code (primary only), Automic Vault (`av`, which holds every secret), hardened `gh` CLI           |
| **Shell**    | zsh with autosuggestions, syntax highlighting and starship, git aliases, `mate`                              |
| **Configs**  | wezterm, neovim, herdr, VS Code (primary only), pi's agent directory and model, skills, git and ssh          |
| **The crew** | `mate` → first mate → one crewmate per task, each in its own herdr tab and worktree                          |

```mermaid
flowchart TB
    You(["You"]) --> FL
    subgraph Repo["This repo: the source of truth"]
        FL["flake.nix + flake.lock<br/>every input pinned"]
        FL --> CFG["modules/ + hosts/<br/>system and user layers"]
        DOT["home/<br/>configs, skills, AGENTS.md"]
    end
    subgraph Mac["Your Mac"]
        CFG --> SYS["System<br/>macOS defaults, Homebrew, Tailscale"]
        CFG --> USR["User<br/>packages, zsh, linked configs"]
        CREW["mate → first mate<br/>→ one crewmate per task"]
    end
    DOT -. "linked on the laptop: no rebuild; copied on the mini" .-> USR
    You --> CREW
    AV[("Automic Vault<br/>every secret")] -. "av inject, one launch" .-> CREW
    CREW --> LLM["Model API"]
```

**Reading it:** `nix run .#rebuild` builds the machine and `mate` uses the crew; everything in
between is wiring those two commands trigger. Nothing about the crew floats on a registry: pi is
a flake input, and its tools (the `-axi` CLIs, herdr, `treehouse`, `no-mistakes`, graphify,
`chrome-devtools-mcp`) come from [`nix/crew-tools/pins.nix`](nix/crew-tools/pins.nix). [The crew
guide](docs/guides/crew.md) owns the cast and the launch path.

## Security

Secrets, credentials and what the crew can reach are guarded on purpose. Each guard is owned by
one guide and one ADR, so change it there.

| Guard            | What it guarantees                                                                                                                                                                                                                                     |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Secrets**      | live in Automic Vault; `av inject` gives one process its key for its life ([guide](docs/guides/secrets.md), [ADR-0005](docs/adr/0005-pi-only-harness.md))                                                                                              |
| **`gh` token**   | is gated by a hardening isotope, so `security` cannot read it ([findings](docs/guides/secrets.md#security-scan-findings))                                                                                                                              |
| **Crew work**    | in the `vm` target runs in a Linux guest with no home mount beyond a `--workspace` you pass, no root and default-deny egress ([guide](docs/guides/crew.md#where-the-crew-runs), [ADR-0010](docs/adr/0010-crew-runs-in-one-vm.md))                      |
| **Model key**    | never enters the guest; the host proxy adds it on the model gateway (3130) only ([ADR-0010](docs/adr/0010-crew-runs-in-one-vm.md))                                                                                                                     |
| **GitHub token** | is minted by the host broker for one allowlisted repository, `contents` and `pull_requests` only; binding it to the task that asked is still open ([guide](docs/guides/crew.md#where-the-crew-runs), [ADR-0010](docs/adr/0010-crew-runs-in-one-vm.md)) |
| **Root**         | is asked for once, at activation; the build runs as you ([setup](docs/guides/setup.md#how-a-rebuild-works), [ADR-0004](docs/adr/0004-build-as-user-activate-as-root.md))                                                                               |

What is deliberately **not** guarded, and why:

- **The host lane has no boundary.** On the laptop, `primary` runs the crew on this lane. A
  crewmate runs as you, with your personal files, your `gh` token and your network, and nothing
  bounds it; no scoped-credential acceptance applies there. That acceptance is the mini's alone:
  the mini is dedicated and its credentials are scoped to it
  ([ADR-0011](docs/adr/0011-mini-host-lane-is-trusted.md)); a machine that holds personal data
  needs a new decision. The VM is the lane for untrusted work.
- **The Homebrew prefix stays writable by your account**, so `brew` needs no `sudo` and a program
  in it is yours to replace
  ([ADR-0016](docs/adr/0016-homebrew-prefix-stays-writable-bounded-at-the-account.md)).
- **TLS inside the egress proxy is opaque**: a guest reaches allowlisted hostnames, not only
  ordinary traffic to them, unless the proxy terminates TLS
  ([ADR-0010](docs/adr/0010-crew-runs-in-one-vm.md)).
- **There is no pi hardener.** The launch is where the key enters, and there is nothing to scrub
  from a process that only ever had it for its own life ([ADR-0005](docs/adr/0005-pi-only-harness.md)).

## Customize

One place per kind of change; each row links to the guide that owns it.

| To change                                | Where it lives, and who owns it                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Model, provider, key name, App ids, fork | `personal.nix`, from `personal.nix.example` ([setup](docs/guides/setup.md#your-personal-values-personalnix))                                                                                                                                                                                                                                                                                                                                                                  |
| A value that differs on one machine      | `personal.<host>.nix` ([adding a machine](docs/guides/add-a-machine.md#3-add-what-only-this-machine-needs))                                                                                                                                                                                                                                                                                                                                                                   |
| A linked config file                     | the file under `home/`, no rebuild ([day to day](docs/guides/day-to-day.md#how-config-files-reach-your-machine))                                                                                                                                                                                                                                                                                                                                                              |
| A generated config file                  | `~/.config/git/config`, `~/.zshrc`, `~/.config/starship.toml`, `~/.ssh/config` from `modules/home/home.nix`; `~/.pi/agent/settings.json`, `~/.config/agentic-dev-env/firstmate-model-key-secret` and `~/.config/agentic-dev-env/crew-model-key-secret`, `~/.config/agentic-dev-env/model-policy.json`, `~/firstmate/config/crew-dispatch.json` and the two supervision pins from `personal.nix` ([day to day](docs/guides/day-to-day.md#how-config-files-reach-your-machine)) |
| A new config file                        | add a target and repo path to the link table in `modules/home/home.nix` ([day to day](docs/guides/day-to-day.md#day-to-day-cheat-sheet))                                                                                                                                                                                                                                                                                                                                      |
| A secret                                 | `av save NAME` in Automic Vault, never a repo file ([secrets](docs/guides/secrets.md))                                                                                                                                                                                                                                                                                                                                                                                        |
| A Homebrew app                           | `modules/darwin/configuration.nix`, or a host file for one machine only ([adding a machine](docs/guides/add-a-machine.md#3-add-what-only-this-machine-needs))                                                                                                                                                                                                                                                                                                                 |
| A skill, for every machine or for one    | `home/.agents/skills*` ([adding a skill](docs/adding-a-skill.md))                                                                                                                                                                                                                                                                                                                                                                                                             |
| Another user, home or host               | nothing: identity is read from the environment ([adapting](docs/guides/adapting.md))                                                                                                                                                                                                                                                                                                                                                                                          |
| A third machine                          | `hosts/_template/` ([adding a machine](docs/guides/add-a-machine.md))                                                                                                                                                                                                                                                                                                                                                                                                         |

Most files under `home/` are linked, so editing them needs no rebuild.
`home/.config/vscode/settings.json` is the exception: it is seeded once and then owned by VS
Code, so delete the real file and rebuild. Anything personal is a value in the gitignored
`personal.nix` or a per-host `personal.<host>.nix` overlay.
[Day to day](docs/guides/day-to-day.md#how-config-files-reach-your-machine) has the full
delivery table.

## Setup

On a fresh Mac - Apple Silicon or Intel, an admin user, about 30 minutes:

```bash
git clone https://github.com/aditya-sathish-rao/agentic-dev-env.git ~/github/agentic-dev-env
cd ~/github/agentic-dev-env
cp personal.nix.example personal.nix   # then edit: model, provider, key secret, App id, fork
nix run .#rebuild                      # on the headless Mac mini: nix run .#rebuild -- --mini
                                       # no nix yet? ./rebuild.sh installs it and takes over
```

That is the only entry point, and it is idempotent: it installs Nix if the machine has none,
clones firstmate, builds as you, activates as root with one `sudo` prompt. Then come the steps
only a human can do: start Automic Vault, install its `av` CLI, store the model key, allow the
launcher, `av harden gh`, encrypt your SSH key. Open a new terminal and start the crew:

```bash
mate
```

[The setup guide](docs/guides/setup.md) is the long form: every personal value, what a rebuild
does step by step, the Automic Vault commands, and a checklist. If a step fails,
[troubleshooting](docs/guides/troubleshooting.md) is symptom, cause and fix.

## Layout

```text
flake.nix, flake.lock   inputs pinned; the apps a person runs: rebuild, check, update-pins, verify-mini, tag-known-good
identity.nix            username, home and host, read from the environment
rebuild.sh              what nix run .#rebuild runs, with the rules in scripts/lib/
hosts/                  one directory per machine: primary, mini, _template for a third
modules/                darwin (system, crew targets, sandbox), home (user), guest (the VM)
home/                   app configs, skills and AGENTS.md; most linked
nix/                    the personal.nix loader, and crew-tools (pins and builders)
checks/, tests/         the invariants and tests nix run .#check runs
docs/                   guides/ (one per topic), adr/ (one per decision), and plans
GLOSSARY.md             shared terms
```

## Guides

Each topic has exactly one guide:

| Guide                                                    | What it owns                                                                                                             |
| -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| [Setup guide](docs/guides/setup.md)                      | a fresh Mac: personal values, the steps, the checklist, how a rebuild works                                              |
| [Day to day](docs/guides/day-to-day.md)                  | what needs a rebuild, the cheat sheet, the checks every commit runs                                                      |
| [The agent crew](docs/guides/crew.md)                    | the cast, `mate`, model and effort settings, the GitHub App and its ruleset, the skills, and where the crew runs         |
| [Secrets](docs/guides/secrets.md)                        | the vault policy, per-launch injection, rotation, and the `av scan` findings                                             |
| [Adapting this to your machine](docs/guides/adapting.md) | another user, home, host, config file, Homebrew app, tap or model, and where the [ADRs](docs/adr/README.md) are recorded |
| [Troubleshooting](docs/guides/troubleshooting.md)        | symptom, cause and fix                                                                                                   |
| [Mini bring-up](docs/guides/mini-bringup.md)             | the headless Mac mini: what it adds, rebuilding it, the bring-up gates still open                                        |
| [Adding a machine](docs/guides/add-a-machine.md)         | a third machine, from the template                                                                                       |

Decisions that are not obvious from the code are in [docs/adr/](docs/adr/README.md), one record
per decision with its status. [docs/README.md](docs/README.md) only indexes the directory.

## Glossary

Shared terms (first mate, crewmate, isotope, harness, rendered file, and so on) are defined in
[GLOSSARY.md](GLOSSARY.md).
