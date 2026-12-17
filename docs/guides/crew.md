# The agent crew

One agent you talk to, a crew that ships the work: the cast, the launch path, how the model is
declared once, and what a rebuild wires up for it.

Part of the [agentic-dev-env README](../../README.md), which indexes every guide.

A rebuild is shown as `nix run .#rebuild`, with `-- --mini` on the mini.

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
    Mate->>AV: av inject + the secret named by firstmateModel.keySecret -- env FM_BACKEND=herdr pi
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

- The **first mate** gets its key from `mate`. **Crewmates** get theirs from the `pi` wrapper,
  because herdr's server never saw the key. The wrapper reads both roles' secret names from
  `~/.config/agentic-dev-env/firstmate-model-key-secret` and
  `~/.config/agentic-dev-env/crew-model-key-secret` (generated from `personal.nix`): a
  dispatched crewmate launch carries `--model` and gets the crew key, any other launch gets
  the first mate key. It re-runs itself under `av inject`, so each worker holds its key only
  while it runs, and if `av` fails the launch stops instead of running signed out. Probes that cannot use a key (`--help`,
  `--version`, `--list-models`, `auth`, `update`) pass straight through, so firstmate's version
  detection never waits on a vault approval.
- Fleet polling never reaches a model. A bash watcher blocks on herdr's event stream, absorbs benign wake-ups itself, and wakes the supervision branch only for a real transition or decision.

## Model and effort settings

```mermaid
flowchart LR
    P["personal.nix<br/>(gitignored)<br/>firstmateModel and crewModel:<br/>provider, model, thinking level,<br/>key secret; crew upstream, App id, fork"]
    S["~/.pi/agent/settings.json<br/>the first mate's model<br/>provider: &lt;provider&gt;<br/>model: &lt;model&gt;<br/>thinking: high"]
    D["~/firstmate/config/crew-dispatch.json<br/>profile: harness pi<br/>provider &lt;crew-provider&gt;<br/>model &lt;crew-model&gt;"]
    SB["~/firstmate/config/supervision-branch-model<br/>and supervision-branch-effort<br/>&lt;provider&gt;/&lt;model&gt; at low"]

    P -- "generated at activation" --> S
    P -- "generated at activation" --> D
    P -- "generated at activation" --> SB
    S --> FM["First mate<br/>(captain's chat)"]
    D --> CM["Crewmates"]
    SB --> SUP["Supervision branch<br/>(fleet triage)"]
```

- `personal.nix` is the single source, in two blocks because the first mate and the crew need not run the same model. `nix/personal.nix` merges it over generic defaults and hands it to every module as `personal`.
- `~/.pi/agent/settings.json` is generated from `firstmateModel` and owns the first mate's own model: `defaultProvider`, `defaultModel`, `defaultThinkingLevel`. To try another model, edit `personal.nix` and run `nix run .#rebuild`. The file is generated rather than linked because pi writes `lastChangelogVersion` into it, so a hand edit would be overwritten anyway.
- `~/firstmate/config/crew-dispatch.json` is generated too, from `crewModel`. It declares one profile naming the harness, provider and model explicitly, so crewmates run the crew model rather than inheriting `settings.json`'s first mate model. With `shared_quota: true`, the `quota-array-dispatch` skill resolves the declared profile in order and makes no quota call, since there is one provider and one budget.
- `supervision-branch-model` and `-effort` pin the supervision branch to the `firstmateModel.supervision` values at `low` effort, while the captain keeps `high`. Routine triage is cheap, and anything captain-worthy still reaches the main conversation. A pin applies when the next `mate` session opens. `/supervision-model` rewrites these files in place, so run `nix run .#rebuild` afterwards to put the declarative pins back.
- **Model policy warnings.** The same blocks also render `~/.config/agentic-dev-env/model-policy.json`: the first mate's pair, the supervision pair, the crew pair, and the pair each generated file above must carry on this machine (in the guest every role is the crew pair, the only provider its pi configures). One rule is code, not data, because it is about a provider rather than a role's values: no OpenRouter model runs unless the policy names that exact pair for a role - on this machine the crew pair, provider OpenRouter with the one Muse Ember model id `meta/muse-ember-1.1`, and every other OpenRouter model (the older pricier `meta/muse-ember` included) warns. The free-tier slug suffix (`:free`) is stripped before comparison: it is the same crew model id on OpenRouter's free tier (live crew sessions report it), not another model; every other variant suffix still warns. Three surfaces judge against that policy and warn - never block: the `pi` wrapper at launch (an explicit `--model`/`--provider`, or a drifted `settings.json` on a bare launch), the `model-policy` pi extension inside a session (`session_start` catches a launch or resume on a previous model and re-checks the generated files; `model_select` catches a `/model` or Ctrl+P switch), and `model-policy-check` on demand, which is also how an already-running stale session is found: run it, then restart or reload that session. A warning appears in the terminal, in `~/.local/state/agentic-dev-env/model-policy.log`, and as a macOS notification (`ADE_MODEL_POLICY_NOTIFY=0` turns the notification off). See [ADR-0020](../adr/0020-model-policy-warning.md).

## What a rebuild automates and what it does not

| Automated by `nix run .#rebuild`                                                                                 | Manual, once                         |
| ---------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| Determinate Nix, then the firstmate clone from `personal.nix`'s fork, pinned to `home/firstmate/expected-commit` | Store the key and allow the launcher |
| `pi` from the flake input                                                                                        | Harden `gh`                          |
| herdr and the rest of the crew tools, pinned in `nix/crew-tools`                                                 | Encrypt the SSH key                  |
| Generated model files (`settings.json`, `crew-dispatch.json`, supervision pins) and the `AGENTS.md` link         |                                      |
| `~/.local/bin` on `PATH`                                                                                         |                                      |
| The `mate` alias in `.zshrc`                                                                                     | Scope the GitHub App and its ruleset |

Homebrew no longer prunes, so the `claude-code` cask from the old harness survives a rebuild. Run `brew uninstall --cask claude-code` once. The `opencode` package needs nothing, because it came from nix and activation replaces the profile.

## The crew's tools

Every tool binary is a Nix derivation; firstmate is the one mutable tree. The record is
[ADR-0009](../adr/0009-crew-tooling-is-nix-owned.md).

- **One data file.** [`nix/crew-tools/pins.nix`](../../nix/crew-tools/pins.nix) holds a version
  and hash per artifact: the five `-axi` CLIs, `chrome-devtools-mcp`, `treehouse`, `no-mistakes`,
  herdr and graphify. Its `node = "24.22.1"` scalar is version-only and nothing reads it: the
  packages use `nodejs_24` from nixpkgs, the one Node runtime the npm CLIs run on.
- **Built, not installed.** npm CLIs are built from the published tarball and the committed
  lock, both hash-pinned and fetched at build time; nothing is installed globally, and nothing
  reaches a registry at run time. Three binaries carry a per-system hash: `treehouse` and
  `no-mistakes` come from their published `checksums.txt`, and herdr is a bare binary from its
  own org, `herdrdev`. graphify is built from its GitHub tag. Nothing runs `npm install -g` or
  `curl | sh`.
- **The daemon moves with them.** `no-mistakes` is declared as a `launchd.agents` entry that
  points at the store binary, so bumping the tool moves its daemon too.

### Bumping a crew tool

Do not edit `pins.nix` by hand for anything the writer covers. `update.sh` covers the npm tools,
treehouse, no-mistakes and graphify; herdr is not covered by it, so its pin is edited by hand
until a writer handles it. Run the writer:

```sh
nix run .#update-pins -- gh-axi 0.1.52   # or with no version, the latest that passes
```

It refuses a version published less than 14 days ago, cross-checks the release assets against
the publisher's own `checksums.txt` where one exists, audits the npm signatures for the lock it
generates, prints the lock diff, and refetches both hashes. A python tool pinned from its GitHub
tag has no `checksums.txt`; its tag is checked against the PyPI index instead. Review the diff,
then `nix run .#check` and `nix run .#rebuild`.

`treehouse update`, `no-mistakes update` and the `-axi` update subcommands try to replace their
own read-only store binary and fail. The bump path is the command above.

The three `-axi setup hooks` lines are not part of setup: they install SessionStart hooks for
Claude Code, Codex, OpenCode and Copilot CLI, and pi reads skills instead, getting the same
guidance from the `lavish` skill under `~/.agents/skills`. Run them by hand only if you also
drive one of those harnesses.

If `mate` still reports anything as `MISSING:`, that line is upstream text from
`~/firstmate/bin/fm-bootstrap.sh`: the fix is `nix run .#rebuild`, not the npm or curl command it
suggests.

<details>
<summary>Removing the old installer copies, after a soak</summary>

A machine that predates the Nix-owned tools keeps copies in `~/.local/bin` and
`/opt/homebrew/bin`, where they shadow the pinned ones, so `command -v` keeps answering with the
old path until they are gone. Deletion is deliberately separate from the switch. Once a week has
passed since the rebuild that switched this machine to the pinned tools:

```sh
npm uninstall -g gh-axi chrome-devtools-axi tasks-axi quota-axi lavish-axi
rm -f ~/.local/bin/treehouse ~/.local/bin/no-mistakes
rm -f ~/.local/bin/graphify
brew uninstall herdr
brew uninstall node
rm -rf ~/.no-mistakes/bin
```

Then confirm every tool resolves under `/etc/profiles/per-user/<user>/bin`:

```sh
for t in gh-axi chrome-devtools-axi tasks-axi quota-axi lavish-axi chrome-devtools-mcp treehouse no-mistakes herdr graphify node; do
  printf '%s\t%s\n' "$t" "$(command -v "$t")"
done
```

The daemon's own state in `~/.no-mistakes` is untouched by these commands.

</details>

### The one mutable tree: firstmate

firstmate is the one tree this repo does not own outright. It clones from
`personal.nix`'s `firstmate.fork` with upstream as a second remote, and then it updates itself
with `/updatefirstmate`; a rebuild reports an existing checkout's HEAD against
`home/firstmate/expected-commit` and never moves it. A firstmate bump is a review, not a
fetch: read the upstream diff, merge it into the fork, then update `expected-commit`.

## Where the crew runs

Worktrees isolate git state, not authority. A crewmate runs as you: your files, your `gh` token,
your network. The `vm` target is the one thing that changes that, and which targets a machine
offers is `crew.targets` in its host file.

- **`host`**: the crew runs in the operator's own macOS account. **No boundary.** On `primary`
  that means the crew has your files and credentials, and no decision accepts it. The mini's
  host lane is accepted because the mini is dedicated and its credentials are scoped to it
  ([ADR-0011](../adr/0011-mini-host-lane-is-trusted.md)).
- **`vm`**: the crew runs in the Lima guest as `agent`, and the guest kernel, its nftables rules
  and the host proxy are the boundary ([ADR-0010](../adr/0010-crew-runs-in-one-vm.md)).

[`crew-sandbox`](https://github.com/aditya-sathish-rao/crew-sandbox) defines that VM: Lima on
Apple's `vz` driver, Ubuntu 26.04 LTS pinned by image digest. This flake consumes its CLI and
guest/host modules; the guest fleet is passed from this repository. The proxy and broker run as
launchd user agents after the Darwin configuration is activated.

```mermaid
flowchart LR
    subgraph GUEST["Guest: the crew works here"]
        CM["agent account<br/>herdr, first mate,<br/>crewmates, worktrees"]
    end
    subgraph HOST["Host: keys, and the only way out"]
        GX["egress proxy 3128<br/>model gateway 3130"]
        BR["token broker"]
        V[("Automic Vault")]
    end
    NET["allowlisted hosts<br/>443 and 80"]
    GH["GitHub<br/>one repo from<br/>the allowlist"]

    CM -- "CONNECT, and /model" --> GX
    GX -- "allowlisted" --> NET
    GX -. "everything else" .-> X(("refused"))
    V --> GX
    V --> BR
    BR -.- TOK["one task, one token, kept on the host<br/>repository work moves as bundles"]
    BR -- "one repo, one PR" --> GH
```

The guest has no host `$HOME` mount beyond a `--workspace` you pass, no agent forwarding, and
nothing it listens on reaches the host. A workspace is the one deliberate exception:
`run --workspace DIR` exposes exactly that directory, read-only unless `--writable` is passed.
The refusal is directional. The home directory itself, or a path that contains it, is refused; a
directory inside home is the ordinary allowed case, because that is where a project normally
lives. `~/.ssh`, `~/.aws` and Lima's instance store are refused in both directions, as is `/`.
The check is a denylist, so other sensitive directories such as `~/.config`, `~/.gnupg` or
`~/.kube` are not refused yet;
[the task list](../agentic-dev-env-task-list.md#x2-workspace-roots-as-an-allowlist) records that
open gap. `--writable` is a host code execution path, not a convenience: a crewmate that can
write a git hook, git config, a `Makefile` or an `.envrc` gets code running on the host the next
time git or make runs there.

Run these from the host:

```sh
nix run .#crew-sandbox -- up               # create it on first use, then start it
nix run .#crew-sandbox -- run -- <command> # run a command as agent in the guest
nix run .#crew-sandbox -- check guest      # verify the guest boundary
nix run .#crew-sandbox -- check root       # no root, no writable firewall
nix run .#crew-sandbox -- check proxy      # the name-checked egress proxy
nix run .#crew-sandbox -- check model      # the model key stays on the host
nix run .#crew-sandbox -- check toolchain  # the guest's tools
nix run .#crew-sandbox -- check broker     # one repo, one token, revocable
nix run .#crew-sandbox -- check redteam    # the adversarial transcript
nix run .#crew-sandbox -- check all --expected-tools "pi gh" \
  --model-upstream <crewModel.upstream> --model-key-env <crewModel.keySecret> \
  --app-id <githubApp.id> --other-repo <owner>/<name>
nix run .#crew-sandbox -- down              # stop the VM and revoke broker tokens
nix run .#crew-sandbox -- destroy           # delete the guest and its disk
```

The `<...>` values are the ones you set in `personal.nix`, and `--other-repo` is a second
repository your App is installed on, which is what proves the broker's scoping.

The host proxy and broker are launchd user agents, so on every machine that runs a crew they
start at login and hold their ports: the proxy on `3128`, the model gateway it carries on `3130`,
and the broker on `3129`. `check proxy`, `check model` and `check all` cannot run beside the
proxy: `check model` refuses while either of its ports is in use ("stop that service so this
gate controls the key"), and `check proxy` would reuse the deployed keyed listener instead of
proving a keyless one. Stop the proxy first, run the gate, then start it again:

```sh
launchctl bootout gui/$(id -u)/org.nixos.crew-sandbox-proxy
nix run .#crew-sandbox -- check model  # or check proxy, or check all
launchctl load -w ~/Library/LaunchAgents/org.nixos.crew-sandbox-proxy.plist
```

Both hosts set `crew.targets`, so both start the proxy at login and both need this step. A
rebuild does not restart an agent you booted out, because its plist is unchanged; the
`launchctl load` above does, and so does logging out and back in.

The CLI has no `shell` or `kill` subcommands: use `run -- <command>` for guest commands. To
switch the guest to this flake's pinned generation, use `crew-sandbox apply --flake
<ref>#agent@aarch64-linux --expected-tools "pi git gh herdr"`, which verifies the landed
activation; `attach` is the interactive counterpart to `run`.

What the definition and the two host services guarantee, and what each gate re-proves:

- **Nothing from `$HOME` is mounted except a `--workspace` you pass, and nothing the guest
  listens on reaches the host.**
  `mounts: []`, no agent forwarding, and an `ignore` port-forward rule over the whole range.
  That rule is not decoration: `portForwards: []` does **not** disable Lima's forwarding. The
  host agent always appends a fallback that publishes every listener inside the guest on the
  host's own `127.0.0.1`, on the same port, for TCP and UDP alike, and it dials the guest
  through the guest agent rather than the network, so the guest's input chain never sees the
  connection - any crewmate could have put a service on the operator's loopback with one
  command. `check guest` starts a listener as `agent`, bound both to `0.0.0.0` and to
  `127.0.0.1`, and fails if the host loopback answers. The only host-to-guest channel left is
  SSH, which `limactl shell` uses.
- **Agents get no root.** `agent` is created without sudo and in no privileged group, so
  `sudo -n true`, `nft flush ruleset` and writing `/etc/nftables.conf` all fail.
- **Egress is default-deny, and one allowlist wide.** One root-owned nftables table drops
  everything except SSH from the host subnet and two host ports: 3128 is the credential-free
  `crew-sandbox proxy`, and 3130 is the model gateway, the one route that holds the model key.
  The proxy refuses any destination
  [the declared egress allowlist](../../modules/darwin/egress-allow)
  does not name, and allows exactly two shapes of traffic to a named host: a TLS tunnel on 443
  and a plain request on 80. DNS is closed with the rest of the internet rather than left open as
  a covert channel. The proxy binds `127.0.0.1`, which the guest reaches at `192.168.5.2`
  because Lima forwards loopback to the guest's gateway, so nothing is exposed to the LAN.
- **The allowlist is declared here, one host and one reason per line.**
  `modules/darwin/crew-sandbox.nix` copies `modules/darwin/egress-allow` into the Nix store
  and passes it as `--egress-allow`, so the proxy enforces this repository's list and never
  the example compiled into the pinned binary. Every line names the concrete need it serves,
  marked `evidence:` where something here proves it or `provisional:` where only the guest run
  of task C5 can. Each line is an exact host: no wildcard, no bare TLD, nothing broader than
  the work needs. `checks.aarch64-darwin.crew-sandbox-egress-allow` fails when a line has no
  reason, is not one host, or is not the file the proxy is given.
- **The allowlist names hosts, and the proxy enforces the name.** An allowlisted destination is
  not enough on its own, because one CDN address can serve thousands of unrelated sites. So
  over plain HTTP the proxy discards the guest's `Host` and sets it from the destination, and
  over TLS it reads the server name out of the ClientHello and refuses a tunnel whose SNI is not
  the name that was allowed; `CONNECT` is refused on port 80, where that check cannot see
  anything. A wildcard entry therefore grants the subdomains it names and nothing else.
  `check proxy` proves both halves against a host that is off the allowlist and shares a CDN
  address with one that is on it, and `proxy.mjs --selftest` proves the parser without a
  network. The residual limit is honest: TLS content is opaque to a CONNECT proxy, so the
  guarantee is that a guest can only reach allowlisted _hostnames_, not that it can only send
  them ordinary traffic. A client that skips certificate validation can present an allowed SNI
  and a different inner `Host`; closing that would require terminating TLS inside the proxy,
  which the model gateway exists to avoid.
- **No agent holds the model key.** pi 1.5.2 can point a built-in provider at another endpoint
  through `models.json`, so the guest does not need a TLS-terminating proxy. Its configured
  provider points at `http://host.lima.internal:3130/model`, a gateway route beside the host
  proxy. The guest presents a random token created inside the VM (`/etc/crew-model-token`), and
  only the host proxy process ever holds the real key, the secret named by `crewModel.keySecret` in
  `personal.nix` (`CREW_MODEL_API_KEY` in the example), injected from the vault when the host proxy
  agent starts. The gateway strips the guest's `Authorization` header, adds the
  real one, forwards only `GET /models` and `POST /chat/completions` to the upstream set in
  `crew-sandbox.nix`, and refuses the route when either half is missing. `check model` proves a
  request without the token is refused, a request with it reaches the API, and no environment
  value in the guest is the real key.

  Both halves come from the crew block in `personal.nix`: `modules/darwin/crew-sandbox.nix`
  passes `crewModel.upstream` and `crewModel.keySecret` to the host services, and
  `modules/guest/guest-pi.nix` renders the guest's `models.json` and `settings.json` from
  `crewModel.provider`, `crewModel.name` and `crewModel.thinkingLevel` - the guest runs
  crewmates, so it follows the crew model, and the guest's dispatch and supervision pins do
  the same. `checks.aarch64-darwin.crew-sandbox-model-wiring` reads the settled
  values from both and fails when they disagree, so the two cannot drift apart again. The
  upstream must be the provider's OpenAI-compatible base, because the gateway appends
  `/chat/completions` to whatever base it is given: OpenRouter needs the trailing `/api/v1`,
  DeepSeek's `https://api.deepseek.com` does not.

  The broker's policy comes from `personal.nix` too: `modules/darwin/crew-sandbox.nix` passes
  `githubApp.repos` as the `--repos-allow` file and `githubApp.installationId` as
  `--installation`, so the broker never falls back to the example `crew-broker` compiled into
  the binary. The same check fails while that allowlist is empty, still that example, or not a
  list of `owner/name` entries.

- **No agent holds a GitHub credential.** `crew-sandbox broker` mints one App installation token
  per request, for one repository from the allowlist in `personal.nix`'s `githubApp.repos`, with
  `contents` and `pull_requests` only. GitHub refuses a token for anything outside the App's
  installation, so the scope survives a compromised caller. The App private key stays in the
  vault and is injected at start with `av inject`, never written to disk. `check broker` runs on
  the host without the VM. It asserts two opposite things, and both must hold: the token
  **can** create an `agent/gate-*` branch and write to it, and the **default branch refuses**
  the same token. The second half is the point. A `contents: write` token that could write the
  default branch could also merge its own pull request, so the human-merge backstop would not
  exist. [The pinned broker ruleset](https://github.com/aditya-sathish-rao/crew-sandbox/blob/v0.1.0/verify/gates/broker-ruleset.json)
  is that backstop: a repository ruleset requiring one approving review, a fresh approval after
  the last push, resolved threads, and no force-push or deletion. Its only bypass actor is the
  repository-admin role, so the App is not exempt and an agent token still cannot merge its own
  pull request; the admin bypass exists for the solo maintainer, without whom one approving
  review plus no bypass is a deadlock. Apply it with `gh api`, once per repository; the CLI has
  no ruleset-application command. The commands and the readback are in
  [Protecting the default branch](#protecting-the-default-branch). The gate fails, naming the
  ruleset, when it is missing. Binding a token to the task that asked is the one 3b item left:
  it needs the spawn path that moves in with phase 4, which is what knows each task's repository.
- **A kill switch stops, then revokes.** `crew-sandbox down` stops the VM first and only then
  asks a running broker to revoke every token it issued. The order is the point: while the
  broker is unauthenticated (C1), revoking first leaves a window where a crewmate mints a fresh
  token after the sweep and outlives it. With the guest down nothing can ask, so the revoke
  sweeps a set that can no longer grow. A failed stop does not skip the revoke: the failure is
  reported, the revoke still runs, and the command exits non-zero because either half alone
  leaves a credential alive. Tokens are kept in the broker's memory only, so a broker restart
  also strands them.
- **Bootstrap cannot reopen any of it.** Lima re-runs provision scripts on every boot, so the
  script touches `/etc/crew-provisioned` and exits early next time, when there is no network
  left to install from.

The VM is replaced, not patched: change its definition in the pinned `crew-sandbox` input, then
`destroy` and `up`, and run the gate against the new one. `crew-sandbox` is deliberately not in
`home.packages`, so it never lands on an agent's `PATH`. The gates start temporary services only
where required and stop the services they started.

`check all` runs every guest phase in one process, which is the only way to catch a boundary
that holds in isolation and fails in combination. It also runs the allowlist assertions against
the keyed proxy, so `check model` cannot report a key that stays home while the allowlist is
wrong. The gate stages its scripts in `/run/crew-gate`, a root-owned directory on tmpfs that
`agent` cannot write; a failed copy is reported as tampering rather than as an rsync error.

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

`contents: write` can push a branch, so without a ruleset the token can push the default branch too, and `pull_requests: write` can merge a pull request nobody else opened. The ruleset is the half of the backstop GitHub enforces on the App itself. crew-sandbox ships the file it expects, and `check broker` reads the applied rules back and fails, naming the file, when the `pull_request` rule is missing. The applied ruleset differs from the shipped file in one place: `bypass_actors` names the repository-admin role (`actor_id` 5, `RepositoryRole`, `bypass_mode: always`) and nobody else. The App is not a repository admin, so the App token gets no bypass; the human account that owns the repository does.

**The solo deadlock, named:** one approving review required, stale reviews dismissed on push, `bypass_actors: []`, and every branch pushed by the single account that owns the repository. GitHub never lets an author approve their own pull request, so no approval can ever exist and no merge can ever happen - the captain's pull requests included. That is not extra protection; it is a permanently unmergeable repository, and it is what the `crew-gate: human merge only` ruleset did to crew-sandbox and career-pilot when it was first applied with an empty bypass list. "Human merge only" with one human needs the human to be the bypass actor.

**What a solo maintainer does:** keep the one-approving-review requirement (it is what stops an agent token merging its own pull request), patch the repository-admin bypass into the shipped file before applying it, and merge your own pull requests with the admin flag:

```bash
gh pr merge <number> --admin   # in the solo repository; the agent token cannot do this
```

Add a second reviewer instead and the bypass matters less; drop the review count to `0` and a `pull_requests: write` token can merge its own pull request, which is the hole the ruleset exists to close on App repositories. (agentic-dev-env itself runs `0` approvals, but no broker token reaches it.)

```bash
repo=aditya-sathish-rao/crew-sandbox   # once per repository the App reaches
gh api /repos/aditya-sathish-rao/crew-sandbox/contents/verify/gates/broker-ruleset.json \
  --jq .content | base64 -d > /tmp/broker-ruleset.json
jq '.bypass_actors = [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always"}]' \
  /tmp/broker-ruleset.json > /tmp/broker-ruleset-solo.json
# new repository ruleset:
gh api -X POST "/repos/$repo/rulesets" --input /tmp/broker-ruleset-solo.json
# existing `crew-gate: human merge only` ruleset (update in place, by its id):
gh api -X PUT "/repos/$repo/rulesets/<ruleset-id>" --input /tmp/broker-ruleset-solo.json
```

Read it back from the rules that apply to the branch, not from the request:

```bash
gh api "/repos/$repo/rulesets" --jq '.[] | {id, name, enforcement, target}'
gh api "/repos/$repo/rules/branches/main" --jq '[.[].type]'
```

The second call prints `pull_request`, `non_fast_forward` and `deletion` once the ruleset is active, and the rule condition is `~DEFAULT_BRANCH`, so it follows the repository if the branch is renamed. Keep `branches/main/protection` out of the readback: that endpoint reports the older classic protection only, so it answers 404 `Branch not protected` while a repository ruleset is active. A 404 there is not evidence that the branch is unprotected.

The readback must show all of: `enforcement: active`, `required_approving_review_count: 1` and `require_last_push_approval: true` in the `pull_request` rule, `bypass_actors` holding exactly the one `RepositoryRole` admin actor, and - when you read it with your own account - `current_user_can_bypass: always`. That last line is the proof the solo maintainer is not locked out. The bypass binds only the repository-admin role: a broker-minted App installation token is not a repository admin, has no bypass, and still cannot supply the approving review (nobody on the one account can approve their own pull request either), so agents open pull requests and stop there. If the readback shows `bypass_actors: []` with a review count of `1` on a one-account repository, the solo deadlock above is armed - fix the bypass before anyone needs to merge.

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
