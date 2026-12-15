# The agent crew

One agent you talk to, a crew that ships the work: the cast, the launch path, how the model is
declared once, and what a rebuild wires up for it.

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

> _Talk to one agent, ship with a crew._

## Cast

| Role                   | What it is                                                                                                                                                            |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`mate`**             | A shell alias that launches the first mate with the right environment.                                                                                                |
| **First mate**         | `pi` running inside your clone of [firstmate](https://github.com/kunchenguid/firstmate) at `~/firstmate`. You talk to it. It splits a request into parallel tasks.    |
| **Crewmates**          | Worker agents, one per task, each in its own herdr tab and its own git worktree.                                                                                      |
| **Supervision branch** | A second, cheaper conversation beside your chat that triages fleet wake-ups, so the first mate is only interrupted by things that matter.                             |
| **`pi`**               | The one agent harness. Its package ships its own Node runtime and model catalog, so there is no global npm install and its version moves only when `flake.lock` does. |
| **herdr**              | The terminal multiplexer that hosts the tabs and panes.                                                                                                               |

## What happens when you run `mate`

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

## Model and effort settings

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

## What a rebuild automates and what it does not

| Automated by `nix run .#rebuild`                                                                                 | Manual, once                         |
| ---------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| Determinate Nix, then the firstmate clone from `personal.nix`'s fork, pinned to `home/firstmate/expected-commit` | Install the companion CLIs           |
| `pi` from the flake input                                                                                        | Store the key and allow the launcher |
| herdr from the pinned crew-tools set                                                                             | Harden `gh`                          |
| Generated model files (`settings.json`, `crew-dispatch.json`, supervision pins) and the `AGENTS.md` link         | Encrypt the SSH key                  |
| `~/.local/bin` on `PATH`                                                                                         |                                      |
| The `mate` alias in `.zshrc`                                                                                     | Scope the GitHub App and its ruleset |

Homebrew no longer prunes, so the `claude-code` cask from the old harness survives a rebuild. Run `brew uninstall --cask claude-code` once. The `opencode` package needs nothing, because it came from nix and activation replaces the profile.

## The GitHub App

The broker mints one App installation token per task, for one repository named in `personal.nix`'s `githubApp.repos`. Three things make that token safe, and all three are set on GitHub rather than here: the App's permissions, the repositories its installation reaches, and the ruleset on each of those repositories' default branches. Two of the three are web-only, so they are captain steps; the third applies with `gh api`.

The App is `crew-token-broker`, id `5853565` in `personal.nix`'s `githubApp.id`. The settings URLs below are under your own account, so they name the App and the installation directly instead of describing how to find them.

### Permissions: contents and pull requests, both at write

| Repository permission | Level          | What the token does with it                 |
| --------------------- | -------------- | ------------------------------------------- |
| Contents              | Read and write | clone the repository, push an agent branch  |
| Pull requests         | Read and write | open the pull request, read its check state |

Everything else, Actions, Administration, Secrets and Workflows included, stays **No access**: a token that can write contents is already enough to push a branch, and each extra permission widens what a compromised caller can reach. `metadata: read` is not a choice, because GitHub grants it to every App.

Set the two permissions on [the App's permissions page](https://github.com/settings/apps/crew-token-broker/permissions): **Repository permissions** → Contents = **Read and write**, Pull requests = **Read and write** → **Save changes**. A changed permission leaves every installation holding a review request, so open [the installation](https://github.com/settings/installations/184143859) and press **Review request** → **Approve**, or the App keeps running on the old set. The permission set has no API: `gh api /app` reads it, and the REST API has no update for an App, so the settings page is the only place that writes it.

### Scoping the installation to named repositories

An installation set to **All repositories** reaches every repository the account has and every one it creates later, so a repository nobody chose for the crew is reachable before anyone writes it into the broker's allowlist. Set **Repository access** → **Only select repositories** on [the installation's settings](https://github.com/settings/installations/184143859), pick the repositories that are in `personal.nix`'s `githubApp.repos`, and **Save**. No endpoint makes that switch: `PUT /user/installations/{id}/repositories` adds to an already-selected set, and only the console turns `all` into `selected`.

Pick at least two repositories. `check broker` proves the token's scope by writing to a repository the App is installed on but the token is not scoped to (`--other-repo`); against the repository the token is for, a 404 says the App never saw it, which proves nothing about scope.

### Reading the scope back

Use the App's own key from the vault, not your own `gh` token: `gh api /user/installations` answers 403 for the account token, because that endpoint takes a user-to-server token issued for the App.

```bash
app_id=5853565   # personal.nix's githubApp.id
jwt=$(APP_ID=$app_id av inject +GITHUB_APP_PRIVATE_KEY -- bash -c '
  b64() { openssl base64 -A | tr "+/" "-_" | tr -d "="; }
  now=$(date +%s)
  header=$(printf %s "{\"alg\":\"RS256\",\"typ\":\"JWT\"}" | b64)
  payload=$(printf "{\"iat\":%d,\"exp\":%d,\"iss\":\"%s\"}" "$((now - 60))" "$((now + 540))" "$APP_ID" | b64)
  signature=$(printf %s "$header.$payload" \
    | openssl dgst -sha256 -sign <(printf %s "$GITHUB_APP_PRIVATE_KEY") | b64)
  printf %s "$header.$payload.$signature"')

gh api /app --header "Authorization: Bearer $jwt" \
  --jq '{slug, permissions, installations_count}'
gh api /app/installations --header "Authorization: Bearer $jwt" \
  --jq '.[] | {id, repository_selection, permissions}'
```

The JWT is good for nine minutes, so build it and spend it at once. The second call prints the installation: `repository_selection` reads `selected` once the scope is named, and `all` before that. For the repository list itself, mint an installation token from the same JWT and ask with it:

```bash
id=184143859   # from the call above; it changes only if the App is reinstalled
token=$(gh api -X POST "/app/installations/$id/access_tokens" \
  --header "Authorization: Bearer $jwt" --jq .token)
GH_TOKEN=$token gh api /installation/repositories --jq '.repositories[].full_name'
```

### Protecting the default branch

`contents: write` can push a branch, so without a ruleset the token can push the default branch too, and `pull_requests: write` can merge a pull request nobody else opened. The ruleset is the half of the backstop GitHub enforces on the App itself. crew-sandbox ships the file it expects, with an empty `bypass_actors` list so neither the App nor the repository admin is exempt, and `check broker` reads the applied rules back and fails, naming the file, when the `pull_request` rule is missing.

```bash
repo=aditya-sathish-rao/crew-sandbox   # once per repository the App reaches
gh api /repos/aditya-sathish-rao/crew-sandbox/contents/verify/gates/broker-ruleset.json \
  --jq .content | base64 -d > /tmp/broker-ruleset.json
gh api -X POST "/repos/$repo/rulesets" --input /tmp/broker-ruleset.json
```

Read it back from the rules that apply to the branch, not from the request:

```bash
gh api "/repos/$repo/rulesets" --jq '.[] | {id, name, enforcement, target}'
gh api "/repos/$repo/rules/branches/main" --jq '[.[].type]'
```

The second call prints `pull_request`, `non_fast_forward` and `deletion` once the ruleset is active, and the rule condition is `~DEFAULT_BRANCH`, so it follows the repository if the branch is renamed. Keep `branches/main/protection` out of the readback: that endpoint reports the older classic protection only, so it answers 404 `Branch not protected` while a repository ruleset is active. A 404 there is not evidence that the branch is unprotected.

The shipped file requires one approving review and a fresh approval after the last push. GitHub never lets an author approve their own pull request, so on a repository with one collaborator that approval cannot come from anywhere and every pull request waits, the captain's included. Either add a reviewer or drop `required_approving_review_count` to `0` in a copy of the file; agentic-dev-env runs the same ruleset with zero approvals for that reason. The count is also what binds the agents: with zero approvals the ruleset still refuses a direct write to the default branch, which is what `check broker` asserts, but a `pull_requests: write` token can then merge its own pull request.

## Global instructions and skills

`home/AGENTS.md` is the single copy of the global agent instructions. Pi reads it as `~/.pi/agent/AGENTS.md`. The `~/.claude/CLAUDE.md` and `~/.claude/AGENTS.md` links are kept for any agent that still looks there.

Skills live under `home/.agents/skills`. Every directory there is linked one level deep into both `~/.agents/skills` (pi and Copilot) and `~/.claude/skills` (Claude Code), so **adding a skill needs no change to `modules/home/home.nix`**.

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

To add a skill, see [docs/adding-a-skill.md](../adding-a-skill.md).

The engineering principles apply to every agent and task. Their leaves stay exactly as pstack ships them, including `disable-model-invocation: true`, so the local `engineering-principles` skill is the model-invocable index that routes to them, and `home/AGENTS.md` makes that index mandatory for harnesses that do not surface skills. See [ADR-0007](../adr/0007-engineering-principles-are-skills.md).
