# Day to day

What needs a rebuild and what does not, the commands for the changes you make most, and the
checks every commit runs.

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

## How config files reach your machine

Not every config file is delivered the same way. There are three delivery modes, and knowing which one a file uses tells you whether an edit needs a rebuild.

```mermaid
flowchart LR
    subgraph REPO["Repo"]
        P["home/... configs<br/>wezterm, nvim, herdr, pi's AGENTS.md, skills"]
        G["Content written in a module or personal.nix<br/>git, ssh, zsh, starship, model files"]
        V["home/.config/vscode/settings.json"]
    end

    subgraph HOME["Your $HOME"]
        L1["Symlink into the repo"]
        L2["Generated file<br/>read-only, from the store"]
        L3["Real file<br/>seeded once, then owned by VS Code"]
    end

    P -- "mkOutOfStoreSymlink<br/>or a store copy on the mini" --> L1
    G -- "rendered at rebuild" --> L2
    V -- "copied once if missing" --> L3

    L1 -. "edit in the repo: instant" .-> L1
    L2 -. "edit the module or personal.nix, then nix run .#rebuild" .-> L2
    L3 -. "VS Code edits it directly.<br/>Delete it and rebuild to reset" .-> L3
```

| Mode          | Used for                                                                                                                                                                                                                                                                                                                                      | To change it                                                                                                        |
| ------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| **Linked**    | wezterm, neovim, herdr, pi's `AGENTS.md`, skills                                                                                                                                                                                                                                                                                              | Edit the file in the repo. **No rebuild on the laptop.** On the mini, `nix run .#rebuild -- --mini` after the edit. |
| **Generated** | `~/.config/git/config`, `~/.zshrc`, `~/.config/starship.toml`, `~/.ssh/config` from `modules/home/home.nix`; `~/.pi/agent/settings.json`, `~/.config/agentic-dev-env/firstmate-model-key-secret`, `~/.config/agentic-dev-env/crew-model-key-secret`, `~/firstmate/config/crew-dispatch.json` and the two supervision pins from `personal.nix` | Edit the module or `personal.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                               |
| **Seeded**    | VS Code `settings.json`                                                                                                                                                                                                                                                                                                                       | VS Code owns it after the first seed. Delete it and run `nix run .#rebuild` to restore defaults                     |

Where a linked file points is the one thing the two machines disagree about, and
`crew.liveLinks` is that switch ([crew-targets.nix](../../modules/darwin/crew-targets.nix)).
On the laptop it is `true`: the link points back into your checkout, so an edit is instant. On
the mini it is `false`: `AGENTS.md`, the skills, the `pi` wrapper and the terminal config are
copied into the read-only Nix store, so no process running as the operator can rewrite them
and every edit to one needs a rebuild. See [the mini's bring-up](mini-bringup.md).

VS Code is the odd one out because its atomic saves cannot write through a link into the read-only Nix store. See [ADR-0008](../adr/0008-vscode-owns-its-settings.md).

## Quality checks

Every commit is formatted and linted automatically, and CI runs the same checks on
aarch64 Linux.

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

    PUSH(["Push or pull request"]) --> CI[".github/workflows/checks.yml<br/>on aarch64 Linux"]
    CI --> DEV["nix develop --impure --command<br/>./.githooks/check --all"]
    DEV --> ALL["Every tracked file,<br/>the identity and doc checks,<br/>the invariants, and a flake evaluation"]
```

```bash
nix run .#check              # every tracked file, identity tests and a flake evaluation
nix run .#check -- --staged  # changed files, what the hook runs
```

- `--staged` leaves unstaged hunks in a partially staged file out of the commit.
- `--all` also runs the identity guard tests, checks that every doc link and repo path resolves, and evaluates the flake. The evaluation catches Nix errors that formatting and linting cannot, and is skipped when `nix` is not on `PATH`.
- CI uses the dev shell, which takes its tools from the pinned `nixpkgs` input, so CI and your machine run the same versions even before `nix run .#rebuild` has installed anything.
- `nix run .#rebuild` sets `core.hooksPath` for you. On any other clone, run `git config core.hooksPath .githooks`.

### What CI proves, and what it leaves to a Mac

The required job is `checks (aarch64-linux)`. It is not on a macOS runner on purpose: a
hosted macOS job that cannot acquire a runner is held queued and then dropped, which leaves
a pull request red with no step run and no verdict - 34 runs did exactly that on 2026-12-15
([ADR-0019](../adr/0019-the-checks-gate-runs-on-linux.md)). Every step here is a format, a
lint, a test or an _evaluation_, and both Darwin configurations evaluate to text on any
system, so a Linux runner produces the same verdict in minutes. The one thing that needs
naming there is the platform: a Darwin configuration is built for the machine evaluating it
(`lib/target-system.nix`), so the hook names `aarch64-darwin` when it is not running on a
Mac.

- **Proven on every pull request:** formatting and lint, doc links and repo paths, the
  identity, pi-key-name, rebuild, verify-mini and tag-known-good tests, the `home-links`
  posture, the evaluation of both Darwin configurations and the guest's home, and every
  invariant row in `checks/invariants.nix`.
- **Proven only on a Mac:** `tests/home-links.test.sh` builds the four home-file entries per
  host and reads the store back, and `graphify-grammars-load` imports four tree-sitter
  grammars in one process ([ADR-0013](../adr/0013-graphify-is-a-crew-tool.md)). Both need a
  Darwin builder. `nix run .#check -- --all` runs them, and `nix run .#tag-known-good`
  refuses to tag unless that gate passed, so a green pull request is not the whole proof -
  it is the proof a Linux machine can produce.

A pin-changing pull request additionally waits on the `crew-tools` job that builds the set
for `aarch64-darwin`. That job is still on macOS and can be cancelled the same way.

## Day to day cheat sheet

| I want to...                                                                                 | Do this                                                                                                                                                                                          |
| -------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Apply a change to `modules/home/home.nix`, `modules/darwin/configuration.nix` or `flake.nix` | `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                                                                    |
| Change wezterm, neovim, herdr, pi's `AGENTS.md` or skill configs                             | Edit the file under `home/`. No rebuild on the laptop; `nix run .#rebuild -- --mini` after the edit on the mini                                                                                  |
| Change the default model                                                                     | Edit `personal.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                                          |
| Change VS Code settings                                                                      | Edit `home/.config/vscode/settings.json`, delete `~/Library/.../settings.json` (the real file), then `nix run .#rebuild`                                                                         |
| Change git config                                                                            | Edit `modules/home/home.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                                 |
| Update pi                                                                                    | `nix flake update pi`, then `nix run .#rebuild` (`-- --mini` on the mini). **Do not** run `pi update pi`: the installed copy lives in the read-only store                                        |
| Update the Automic Vault tap                                                                 | `nix flake update automic-vault-tap`, `nix run .#rebuild` (`-- --mini` on the mini), then `brew upgrade --cask automic-vault/isotopes/automic-vault` (never automatic)                           |
| Add a skill for every machine                                                                | Add a directory under `home/.agents/skills`. No `modules/home/home.nix` change; the mini needs a rebuild to copy it                                                                              |
| Add a skill for one machine only                                                             | Add a directory under `home/.agents/skills-primary` or `home/.agents/skills-mini`. No `modules/home/home.nix` change; the mini needs a rebuild to copy it                                        |
| Add a new config file                                                                        | Add a `$HOME`-relative target and repo path to the link table in `modules/home/home.nix`; `crew.liveLinks` picks a live link or a store copy. Then `nix run .#rebuild` (`-- --mini` on the mini) |
| Add a Homebrew app                                                                           | Add it to `modules/darwin/configuration.nix`, then `nix run .#rebuild` (`-- --mini` on the mini)                                                                                                 |
| Remove a Homebrew app                                                                        | Remove it from `modules/darwin/configuration.nix`, **and** `brew uninstall --cask <name>` (Homebrew is additive)                                                                                 |
| Store or rotate a secret                                                                     | `av save NAME`                                                                                                                                                                                   |
| Run the checks by hand                                                                       | `nix run .#check`                                                                                                                                                                                |
| Bump a crew tool                                                                             | `nix run .#update-pins -- gh-axi 0.1.52`                                                                                                                                                         |
| Check the mini                                                                               | `nix run .#verify-mini`; one PASS, FAIL or SKIP line per check, exit 1 if anything fails                                                                                                         |
| Record the current commit as known-good                                                      | `nix run .#tag-known-good`; it runs both checks and tags nothing unless they pass, and the tag stays local                                                                                       |
