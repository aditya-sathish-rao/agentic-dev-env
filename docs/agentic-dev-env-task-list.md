# agentic-dev-env: hardening, verification and maintainability tasks

Source: review of branch `mini-single-user` (50 commits) on 2026-12-01, plus the earlier
crew-sandbox review. Line numbers refer to that checkout. Nothing here was evaluated with Nix,
so all code is **pseudo code**: check option names against the pinned modules before copying.

Task format: **Files** touched, **Size** (S under 1 hour, M half a day), **Depends on**,
**Done when** (the observable check), then pseudo code.

## How to parallelise

Tasks in the same wave touch different files and can run at the same time. A few tasks touch
the same file; those are chained and marked **same file**.

| Wave | Tasks                                                            | Notes                                                                                                            |
| ---- | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| 0    | D1, D2, D3                                                       | Decisions. 30 minutes total. They unblock Wave 2.                                                                |
| 1    | A1, A7, A8, B3a, B5, B7, X1, X2, X3, E1, E2, E3, C1, M7, M8, M11 | Disjoint files. Start all at once.                                                                               |
| 2    | A2, A3, B1, B2, B3b, B4, B8, A4, A5, A6, X4                      | Chains: `rebuild.sh` is A1 then A2 then A3 then B3b. `home.nix` is B1 then A4. `crew-sandbox.nix` is B2 then B6. |
| 3    | B6, B9, C2, C3, C4, C5, C6                                       | Needs the mini. Do in order C2, C3, C4, C5, C6. B6 and B9 can run beside them.                                   |
| 4    | M1, M2, M3a to M3d, M4, M5, M6, M9, M10, M12, M13, M14           | Restructuring. Start only when Waves 1 to 3 are merged, so moves do not conflict with fixes.                     |

---

## Decisions (Wave 0)

### D1: Decide the fate of the `user` target

- **Files:** none (writes a decision into the ADR from M8)
- **Size:** S
- **Context:** `crew-user.nix` and `crew-home.nix` are not imported by any host, but
  `crew-sandbox.nix` still runs `install -g crew` when `user` is selected, and the README calls
  the target optional. The mini now runs as the operator's single account.
- **Options:** (a) delete the target (recommended: less surface, one account);
  (b) keep it and import it from `crew-targets.nix` when selected.
- **Done when:** one line in the decision log says (a) or (b). B2 then executes it.

### D2: Decide where per-host personal values live

- **Files:** none
- **Size:** S
- **Options:**
  1. Keep `personal.nix` gitignored, add a per-host overlay `personal.<host>.nix` (B4). Cheapest.
  2. Put the values in a private repo used as a flake input, so both machines read the same file.
  3. Track values under `hosts/<host>/` in this public repo (they are names and endpoints, but
     they reveal your provider, model and fork).
- **Recommendation:** option 1 now, option 2 later.
- **Done when:** the choice is written down. B4 follows it.

### D3: Write the trust policy for the mini's host lane

- **Files:** none (feeds A5 and A6)
- **Size:** S
- **Content to decide:** host crewmates on the mini are trusted; the mini holds no personal
  data; every credential on it is scoped to the mini (capped model key, bot GitHub identity,
  App installed on named repos only); the VM is the default lane for untrusted work.
- **Done when:** the policy is a short paragraph you are willing to put in an ADR.

---

## A. Host-trust and activation hardening

### A1: Make activation race-free

- **Files:** `rebuild.sh` (lines ~161 to 166)
- **Size:** S
- **Depends on:** none. **Same file:** A2, A3, B3b
- **Problem:** `$SYSTEM` is an out-link in your home. `nix-env --set` and `activate` each resolve
  it separately, so a same-user process can repoint it in between.
- **Done when:** no user-owned symlink is read by `sudo` after the build.

```bash
# pseudo
SYSTEM=$("$NIX" build --impure --no-link --print-out-paths \
          "$DIR#darwinConfigurations.$HOST.system")
case "$SYSTEM" in /nix/store/*) ;; *) die "unexpected build output: $SYSTEM" ;; esac

sudo -H "${NIX%/*}/nix-env" --profile /nix/var/nix/profiles/system --set "$SYSTEM"
exec sudo -H /nix/var/nix/profiles/system/activate   # root-owned profile, not ~/
```

### A2: Refuse to rebuild from a dirty or unreviewed checkout

- **Files:** `rebuild.sh`
- **Size:** S
- **Depends on:** A1. **Same file:** A3, B3b
- **Problem:** on the host target, crewmates can edit the repo that root later activates.
- **Done when:** `./rebuild.sh --mini` exits non-zero on a dirty tree or when HEAD differs from
  `origin/main`. `--allow-dirty` works on `primary` only.

```bash
# pseudo
require_reviewed_checkout() {
  [[ $HOST == primary && $ALLOW_DIRTY == 1 ]] && return 0
  [[ -z $(git -C "$DIR" status --porcelain --untracked-files=no) ]] || die "dirty tree"
  git -C "$DIR" fetch --quiet origin main
  [[ $(git -C "$DIR" rev-parse HEAD) == $(git -C "$DIR" rev-parse origin/main) ]] \
    || die "HEAD is not origin/main; push and review first"
}
```

### A3: Record the last activated commit and show the diff

- **Files:** `rebuild.sh`
- **Size:** S
- **Depends on:** A2. **Same file:** B3b
- **Done when:** before building, the script prints `git diff --stat <last>..HEAD` and asks for
  confirmation; after activation it writes the new commit to a root-owned file.

```bash
# pseudo
STATE=/var/db/agentic-dev-env/last-activated      # root-owned, not user-writable
last=$(cat "$STATE" 2>/dev/null || true)
[[ -n $last ]] && git -C "$DIR" diff --stat "$last"..HEAD && confirm "activate this?"
# ... activate ...
sudo install -d -m 0755 /var/db/agentic-dev-env
git -C "$DIR" rev-parse HEAD | sudo tee "$STATE" >/dev/null
```

### A4: Store links instead of live links on the mini

- **Files:** `home.nix` (link table near line 179), new option in `crew-targets.nix`
- **Size:** M
- **Depends on:** B1. **Same file:** B1
- **Problem:** `home/` files are `mkOutOfStoreSymlink`s into the repo, so any process running as
  you can rewrite `AGENTS.md`, the skills, the `pi` wrapper and the wezterm Lua.
- **Done when:** on the mini those files are read-only store paths; on the laptop edits still
  apply without a rebuild.

```nix
# pseudo
options.crew.liveLinks = lib.mkOption { type = lib.types.bool; default = true; };
# mini.nix:    crew.liveLinks = false;
# home.nix link table:
mkLink = source:
  if liveLinks
  then { source = config.lib.file.mkOutOfStoreSymlink "${agenticDevEnv}/${source}"; }
  else { source = ./. + "/${source}"; };     # copied into the store
```

### A5: Supersede ADR-0003 (writable Homebrew prefix)

- **Files:** `docs/adr/0003-accepted-homebrew-writable-risk.md`, new ADR
- **Size:** S
- **Depends on:** D3, M8
- **Done when:** ADR-0003 has status "superseded by ADR-00NN", and the new ADR states whether
  the host lane on the mini accepts agent-writable `/opt/homebrew` (for example, the hardened
  `gh` binary can be replaced).

### A6: Scope the mini's credentials

- **Files:** none in code; checklist in `docs/guides/mini-credentials.md`
- **Size:** S (manual)
- **Depends on:** D3
- **Done when:** each item is ticked and the doc records dates.

```text
- [ ] model key: create a dedicated key with a hard spend limit at the provider; av save it
- [ ] GitHub: bot or fine-grained identity for the mini; not your personal gh login
- [ ] GitHub App: installed on the named repos only; permissions contents + pull requests
- [ ] vault on the mini holds only the above; no personal secrets
```

### A7: Validate the key name in the `pi` wrapper

- **Files:** `home/.local/bin/pi`
- **Size:** S
- **Problem:** the wrapper reads a secret name from a file and uses `${!key}`. A name such as
  `a[$(cmd)]` makes bash evaluate the subscript.
- **Done when:** a malformed name makes the wrapper exit with an error and never expands it.

```bash
# pseudo
[[ $key =~ ^[A-Z][A-Z0-9_]*$ ]] || { echo "pi: bad key name" >&2; exit 2; }
```

### A8: Remove your email from the published SSH key comment

- **Files:** `mini.nix` (line 47)
- **Size:** S
- **Done when:** the key comment is a neutral label (for example `operator@laptop`). The key
  itself is public and stays.

---

## B. Correctness gaps

### B1: Gate the home config on `crew.targets`

- **Files:** `home-manager.nix`, `home.nix`
- **Size:** M
- **Same file:** A4
- **Problem:** nothing in `home.nix` reads `crew.targets`, so `mate`, the `pi` wrapper and the
  no-mistakes daemon install everywhere.
- **Done when:** a throwaway host with `crew.targets = [ ]` evaluates with no `mate` alias, no
  `pi` wrapper and no daemon.

```nix
# pseudo: home-manager.nix
{ config, ... }: {
  home-manager.extraSpecialArgs = { inherit identity piPackage hostName personal;
                                    crewTargets = config.crew.targets; };
}
# home.nix
runsHost = builtins.elem "host" crewTargets;
programs.zsh.shellAliases = lib.optionalAttrs runsHost { mate = "..."; };
home.file = lib.optionalAttrs runsHost { ".local/bin/pi" = piWrapperLink; };
launchd.agents = lib.optionalAttrs runsHost { "com.kunchenguid.no-mistakes.daemon" = ...; };
```

### B2: Execute decision D1

- **Files:** (a) `crew-user.nix`, `crew-home.nix`, `crew-targets.nix`, `crew-sandbox.nix`,
  `flake.nix`, `README.md`, `docs/host-split-plan.md`; or (b) `crew-targets.nix`
- **Size:** M
- **Depends on:** D1. **Same file:** B6, M1 (`crew-sandbox.nix`, `flake.nix`)
- **Done when (a):** the files are gone, `user` is not in the enum, the token-directory
  activation script and `runsUser` code are gone, the `hasCrewUser/hasCrewGroup/hasTokenFile`
  checks are removed, and no doc mentions the target.
- **Done when (b):** selecting `user` imports `crew-user.nix` automatically.

```nix
# pseudo (b)
imports = lib.optional (elem "user" config.crew.targets) ./crew-user.nix;
```

### B3a: Placeholder detection in the personal loader

- **Files:** `nix/personal.nix`
- **Size:** S
- **Problem:** a partial `personal.nix` silently keeps `<provider>`, `MODEL_API_KEY`,
  `<app-id>` and `api.example.com`.
- **Done when:** `nix eval --json --expr '(import ./nix/personal.nix)._placeholders'` lists
  every leftover placeholder path.

```nix
# pseudo
placeholders = [ "<provider>" "<model>" "<app-id>" "MODEL_API_KEY" "api.example.com" ];
leaves = collectStringLeaves merged;                  # [ { path; value; } ]
bad = filter (l: any (p: hasInfix p l.value) placeholders) leaves;
in merged // { _placeholders = map (l: l.path) bad; }
```

### B3b: Fail the rebuild on placeholders

- **Files:** `rebuild.sh`
- **Size:** S
- **Depends on:** B3a, A3. **Same file:** rebuild chain
- **Done when:** a rebuild with any placeholder exits non-zero and names the path. CI sets
  `AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS=1` so it still evaluates with defaults.

```bash
# pseudo
bad=$(nix eval --impure --json --expr "(import $DIR/nix/personal.nix)._placeholders")
[[ $bad == "[]" || ${AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS:-} == 1 ]] || die "personal.nix: $bad"
```

### B4: Per-host personal overlay

- **Files:** `nix/personal.nix`, `rebuild.sh`, `.gitignore`, `personal.nix.example`
- **Size:** S
- **Depends on:** D2, B3a
- **Done when:** `personal.mini.nix` overrides `personal.nix` on the mini only, is gitignored,
  and an example exists.

```nix
# pseudo
files = [ ../personal.nix (../. + "/personal.${host}.nix") ];
merged = foldl' merge defaults (map importIfExists files);
```

### B5: Stop Homebrew from bypassing the lock

- **Files:** `configuration.nix` (lines ~64, ~87)
- **Size:** S
- **Problem:** the tap is a locked flake input, but `mutableTaps = true` and
  `autoUpdate = true` let `brew` update it from the network on every rebuild, including the
  vault cask.
- **Done when:** a rebuild changes no Homebrew version unless `flake.lock` changed.

```nix
# pseudo
nix-homebrew.mutableTaps = false;
homebrew.onActivation = { autoUpdate = false; upgrade = false; cleanup = "none"; };
# bump flow: nix flake update automic-vault-tap && git diff flake.lock   # review, then rebuild
```

### B6: Broker policy from `personal.nix`

- **Files:** `crew-sandbox.nix`, `personal.nix.example`, `flake.nix` (model-wiring check)
- **Size:** M
- **Depends on:** B2 (**same file:** `crew-sandbox.nix`)
- **Problem:** only the App ID is configured, so the broker uses the embedded example allowlist
  containing only `crew-broker`.
- **Done when:** the allowlist and installation ID come from `personal.nix`, and the wiring
  check fails if the allowlist is empty or equals the example.

```nix
# pseudo
broker = {
  appID = personal.githubApp.id;
  reposAllow = pkgs.writeText "repos-allow" (concatStringsSep "\n" personal.githubApp.repos);
  extraArgs = [ "--installation-id" personal.githubApp.installationId ];  # confirm flag name
};
```

### B7: Remove the duplicate guest model files

- **Files:** `modules/guest/guest-fleet.nix`
- **Size:** S
- **Problem:** `guest-fleet.nix` and `guest-pi.nix` both define `.pi/agent/models.json` and
  `settings.json`; `mkForce` makes `guest-pi.nix` win, so the other copy is dead.
- **Done when:** only `guest-pi.nix` defines them and the model-wiring check still passes.

### B8: Verify firstmate self-update is really off in the guest

- **Files:** `modules/guest/guest-fleet.nix`
- **Size:** S
- **Problem:** the module removes `origin` but adds an `upstream` remote; it is unverified
  whether `/updatefirstmate` fetches from it.
- **Done when:** a recorded run of the updater inside the guest does nothing, or the remote is
  removed and the URL kept only in config.

```bash
# pseudo (inside the guest)
grep -rn "git fetch\|git pull\|git remote" ~/firstmate/bin/*update* ~/firstmate/**/update* 2>/dev/null
git -C ~/firstmate remote -v
# if the updater uses `upstream`: drop the remote in activation and store the URL as a file
```

### B9: GitHub App scope and branch protection

- **Files:** none (applied with `gh api`); ruleset JSON ships in crew-sandbox at
  `verify/gates/broker-ruleset.json`
- **Size:** S (manual)
- **Done when:** the App is installed on named repos only, with contents and pull-request
  permissions; each repo's default branch requires a PR and one approving review with no bypass
  for the App token (the repository-admin role is the solo maintainer's bypass - see the
  correction below); the broker gate passes.

```bash
# pseudo, per repo
gh api -X POST "repos/$OWNER/$REPO/rulesets" --input verify/gates/broker-ruleset.json
```

**Applied 2026-12-15:** the `crew-gate: human merge only` ruleset is active on `crew-sandbox`
and `career-pilot`, and the default branch of each reads back as `pull_request`,
`non_fast_forward` and `deletion`. The App's permission set and its repository access are App
settings with no API behind them, so they remain captain steps and this item stays open: the
installation is still scoped to all repositories rather than named ones. Both console screens
and the command-line readback are in [the crew guide](guides/crew.md#the-github-app).

**Corrected 2026-12-15 (solo deadlock):** as first applied - one approving review, stale reviews
dismissed on push, `bypass_actors: []` - the ruleset made every pull request on a one-account
repository permanently unmergeable, found when
[crew-sandbox PR #12](https://github.com/aditya-sathish-rao/crew-sandbox/pull/12) could not be
merged by the only account that could approve it. "Requires a PR with no bypass" above was that
trap stated as a goal. The fix keeps the review requirement (dropping it to `0`, as
agentic-dev-env's own ruleset does, would let a `pull_requests: write` broker token merge its
own pull request) and grants the repository-admin role the sole bypass
(`actor_id` 5, `RepositoryRole`, `bypass_mode: always`), so the solo maintainer merges with
`gh pr merge --admin` while the App token gets no bypass. Both rulesets were read back active
with the bypass present and `current_user_can_bypass: always` for the owner account; the
procedure and the failure mode are spelled out in
[Protecting the default branch](guides/crew.md#protecting-the-default-branch).

---

## C. Verification on the mini (needs the hardware)

### C1: One health command for the mini

- **Files:** new `scripts/verify-mini.sh`, `tests/verify-mini.test.sh`, the `verify-mini` app in
  `flake.nix`
- **Size:** M
- **Depends on:** none (Wave 1)
- **Done when:** the script prints one PASS or FAIL line per check and exits non-zero if any
  fails. It names which of Tailscale, SSH, auto-login, proxy, broker or VM is down.
- **Built 2026-12-15:** `nix run .#verify-mini` runs the script; the app supplies `limactl` and
  `jq`. The lines, and the reasons the checks are shaped this way, are in
  [the bring-up guide](guides/mini-bringup.md#the-health-check). The pseudo code below is kept
  only to show what the real script replaced.
- **Extended 2026-12-15:** Remote Login and Screen Sharing, the machine's two remote-access
  doors, are declared in `modules/darwin/remote-access.nix` and checked against
  `/etc/remote-access.conf`, so neither can change without a failing line. See
  [ADR-0018](adr/0018-remote-access-is-declared-and-checked.md).

```bash
# pseudo, superseded by scripts/verify-mini.sh
check "tailscale running"   '[[ $(tailscale status --json | jq -r .BackendState) == Running ]]'
check "ssh key-only"        'sudo sshd -T | grep -qi "^passwordauthentication no"'
check "auto-login user set" 'defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser'
check "proxy listening"     'lsof -nP -iTCP:3128 -sTCP:LISTEN'
check "gateway listening"   'lsof -nP -iTCP:3130 -sTCP:LISTEN'
check "broker listening"    'lsof -nP -iTCP:3129 -sTCP:LISTEN'
check "vm running"          'limactl list --json | jq -e "select(.name==\"crew-sandbox\").status==\"Running\""'
check "services not erroring" '! grep -qi "approval required" ~/Library/Logs/crew-sandbox/*.log'
```

What the real script changed from that pseudo code: the daemon and the node's login are two
lines; `sudo sshd -T` is replaced by reading the declared sshd configuration, because it needs a
password on this machine; the log check looks only after each service's last successful start,
so an old approval failure that a later approved start fixed is not reported forever; and
`limactl list --json` is read as one object per line, which is what lima emits.

### C2: Reboot and unattended-vault test

- **Depends on:** C1, and the vault secrets saved (A6). **Order:** first in Wave 3.
- **Done when:** after a real reboot with no display and nobody logging in, `verify-mini.sh`
  passes within a few minutes, including that the gateway has its key and the broker has its
  App key. If not, record the failure and pick the fallback from the security review (a
  service-specific vault grant, or a host-bound secret backend with its at-rest risk).

```text
1. sudo reboot                         # screen unplugged
2. from the laptop over Tailscale: ssh mini, then from its checkout: nix run .#verify-mini
3. PASS -> record the date in docs/STATUS.md; FAIL -> open an issue per failing line
```

### C3: Tailscale join, ACL and key-only SSH

- **Depends on:** C1
- **Done when:** the mini is joined with a tagged, least-privilege identity; the tailnet ACL lets
  you reach it but not the reverse; SSH password auth stays off after a reboot; the steps are
  in `docs/guides/mini-bringup.md`.

### C4: Power-cut and break-glass recovery

- **Depends on:** C2, C3
- **Done when:** cutting power with the screen disconnected, then restoring it, brings the mini
  back to a passing `verify-mini.sh`; and a documented break-glass path (Screen Sharing or
  another route that does not depend on the VM) was used once.

### C5: Run the crew-sandbox gates against a guest built from this flake

- **Depends on:** X4 (pin updated), A6
- **Done when:** the output of `check all` is saved under `docs/evidence/` with the date and
  the flake revision.

```bash
# pseudo
nix run .#crew-sandbox -- up
nix run .#crew-sandbox -- check all \
  --expected-tools "pi gh git herdr" \
  --model-upstream "$UPSTREAM" --app-id "$APP_ID" --other-repo "$OWNER/$OTHER_REPO"
```

### C6: Egress allowlist for the real workload

- **Depends on:** C5
- **Done when:** the allowlist contains exactly the hosts your projects need (package
  registries, git hosts, the model upstream), each with a one-line reason, and nothing broader
  than required.

```bash
# pseudo: collect denies from a real task, then review each before adding
grep -i deny ~/Library/Logs/crew-sandbox/proxy*.log | awk '{print $NF}' | sort | uniq -c | sort -rn
```

---

## X. crew-sandbox follow-ups (separate repo; verify at the pinned commit first)

I did not receive a new crew-sandbox zip, so first check each item at commit `4137d87`.

### X1: Broker must survive malformed requests

- **Files:** `internal/broker/broker.mjs`
- **Size:** S
- **Check first:** is there a try/catch around `new URL(request.url, ...)` and around
  `decodeURIComponent(revokeRoute[1])`? Earlier they were unguarded, so a request such as
  `GET // HTTP/1.1` or `DELETE /token/%E0%A4%A` could kill the broker and strand its tokens.
- **Done when:** both requests return 400 and the process stays up; a fatal error revokes
  tokens (best effort, 3 second cap) before exiting.

```js
// pseudo
let route;
try {
  route = new URL(request.url, "http://broker");
} catch {
  return send(response, 400, "bad url");
}
let task;
try {
  task = decodeURIComponent(match[1]);
} catch {
  return send(response, 400, "bad task");
}

process.on("unhandledRejection", async (err) => {
  log(err);
  await Promise.race([revokeAll(), sleep(3000)]);
  process.exit(1);
});
// test: printf 'GET // HTTP/1.1\r\n\r\n' | nc 127.0.0.1 3129 ; curl -X DELETE 'http://127.0.0.1:3129/token/%E0%A4%A'
```

### X2: Workspace roots as an allowlist

- **Files:** `cmd/crew-sandbox/main.go` (`checkWorkspace`), `nix/modules/darwin.nix` (option)
- **Size:** M
- **Problem:** the check is a denylist, so `~/.config`, `~/.gnupg`, `~/.kube` and `~/Library`
  are accepted.
- **Done when:** a workspace outside the configured roots is refused after symlink resolution,
  and a test covers `~/.config`.

```go
// pseudo
roots := splitEnv("CREW_WORKSPACE_ROOTS")        // empty => refuse everything
resolved := mustEvalSymlinks(workspace)
if !anyWithin(resolved, roots) { return fmt.Errorf("%s is outside the allowed roots", resolved) }
// keep the existing denylist as a second check
```

### X3: Cancelling `run` must not orphan the guest process

- **Files:** `internal/lima/lima.go`, test
- **Size:** M
- **Check first:** with `--tty=false`, killing `limactl` may leave the guest command running.
- **Done when:** `run -- sleep 600` then Ctrl-C leaves no `sleep` in `ps` inside the guest, or
  the behaviour is documented and the wrapper adds a guest-side timeout.

```text
# manual repro
crew-sandbox run -- sleep 600     # Ctrl-C
crew-sandbox run -- pgrep sleep   # must print nothing
# fix idea: wrap the guest command: timeout --signal=TERM "$MAX" argv...  or use ssh -tt
```

### X4: Bump the pin in this repo

- **Files:** `flake.nix`, `flake.lock`
- **Size:** S
- **Depends on:** X1, X2, X3 merged and tagged
- **Done when:** the input points at a tag (for example `v0.2.0`), not a bare commit.

---

## E. CI

### E1: Run every flake check

- **Files:** `.githooks/check` (lines ~200 to 227)
- **Size:** S
- **Problem:** the `--all` section builds two named checks. A new check is silently skipped.
- **Done when:** adding a check to `flake.nix` makes CI run it without editing the hook.

```bash
# pseudo
for c in $(nix eval --impure --json ".#checks.aarch64-darwin" --apply builtins.attrNames | jq -r '.[]'); do
  nix build --impure --no-link ".#checks.aarch64-darwin.$c" || fail "$c"
done
```

### E2: Build the guest home on Linux

- **Files:** new `.github/workflows/guest.yml`
- **Size:** S
- **Problem:** the guest home is only evaluated on the macOS runner, so a broken Linux pin (for
  example herdr) is not caught.
- **Done when:** a Linux job builds the guest activation package on every PR.

```yaml
# pseudo
jobs:
  guest:
    runs-on: ubuntu-24.04-arm
    steps:
      - uses: actions/checkout@<sha>
      - uses: cachix/install-nix-action@<sha>
      - run: nix build '.#homeConfigurations."agent@aarch64-linux".activationPackage' # pure, no --impure
```

### E3: Pin actions by commit and enable Dependabot

- **Files:** `.github/workflows/*.yml`, new `.github/dependabot.yml`
- **Size:** S
- **Done when:** every `uses:` has a full commit SHA with the tag in a comment, and Dependabot
  opens weekly PRs for them.

```yaml
# pseudo: dependabot.yml
version: 2
updates:
  - package-ecosystem: github-actions
    directory: "/"
    schedule: { interval: weekly }
```

---

## M. Keeping the codebase maintainable as it grows

Today `flake.nix` holds about 300 lines of check logic, the README is over 600 lines, there are
roughly 15 `.nix` files at the repo root, and plans go stale (`docs/host-split-plan.md`, the
review's own mention of removing a file that still exists). These tasks address that in small
steps. **Rule for every restructuring task:** a move contains no behaviour change, and CI
(both host evaluations plus all checks) passes before and after.

### M1: Table-driven invariants

- **Files:** new `checks/invariants.nix`, `checks/default.nix`; remove the let-bindings from
  `flake.nix`
- **Size:** M
- **Depends on:** B2 (so you do not move code that is about to be deleted). **Same file:** `flake.nix`
- **Why:** each check is one big boolean, so a failure does not say which clause broke.
- **Done when:** each invariant is its own derivation with its own message, and `flake.nix`
  only imports `checks/default.nix`.

```nix
# pseudo: checks/invariants.nix
[
  { name = "guest-uses-gateway";   ok = guestProvider.baseUrl == gatewayUrl;
    msg = "guest pi must point at the host gateway"; }
  { name = "guest-has-herdr";      ok = hasGuestTool "herdr";   msg = "herdr missing from guest"; }
  { name = "mini-targets";         ok = targetsOf "mini" == [ "host" "vm" ]; msg = "..."; }
]
# checks/default.nix
mkCheck = i: runCommand "inv-${i.name}" {} (if i.ok then "mkdir $out" else "echo '${i.msg}' >&2; exit 1");
checks = listToAttrs (map (i: { name = i.name; value = mkCheck i; }) invariants);
```

### M2: Thin `flake.nix`

- **Files:** `flake.nix`, new `lib/mk-darwin.nix`, `lib/guest-home.nix`
- **Size:** M
- **Depends on:** M1
- **Done when:** `flake.nix` is under about 120 lines: inputs, then calls into `lib/`.

```nix
# pseudo
let
  mkDarwin  = import ./lib/mk-darwin.nix  { inherit inputs identity personal; };
  guestHome = import ./lib/guest-home.nix { inherit inputs personal; };
in {
  darwinConfigurations = { primary = mkDarwin "primary" ./hosts/primary; mini = mkDarwin "mini" ./hosts/mini; };
  homeConfigurations."agent@aarch64-linux" = guestHome;
  checks = import ./checks { inherit inputs self; };
}
```

### M3: Restructure the directory layout (four small PRs)

- **Depends on:** M2 and all of Waves 1 to 3 merged. Do M3a to M3d in order; each is one PR.

Target layout:

```text
flake.nix
hosts/primary/default.nix   hosts/mini/default.nix   hosts/_template/default.nix
modules/darwin/  base.nix  homebrew.nix  tailscale.nix  crew-targets.nix  crew-sandbox.nix
modules/home/    base.nix  vscode.nix    fleet.nix
modules/guest/   pi.nix    fleet.nix
lib/  checks/  scripts/
docs/ adr/  guides/  archive/
home/          (dotfiles, unchanged)
```

- **M3a: hosts.** `git mv primary.nix hosts/primary/default.nix`, same for `mini.nix`; fix imports.
- **M3b: darwin modules.** Move `configuration.nix`, `tailscale.nix`, `crew-targets.nix`,
  `crew-sandbox.nix` into `modules/darwin/`.
- **M3c: home modules.** Move `home.nix`, `home-vscode.nix`, `home-manager.nix` into `modules/home/`.
- **M3d: guest modules.** Move `nix/guest-*.nix` into `modules/guest/`; update `rebuild.sh`
  and the docs that name paths (M7 catches the misses).

**Done when (each):** `git mv` only plus import fixes; `nix eval` of both hosts has an
identical `drvPath` before and after (a pure move should not change the output).

```bash
# pseudo: prove a move changed nothing
before=$(nix eval --impure --raw .#darwinConfigurations.mini.system.drvPath)
# ... do the move ...
after=$(nix eval --impure --raw .#darwinConfigurations.mini.system.drvPath)
[[ $before == "$after" ]] || echo "behaviour changed: investigate"
```

### M4: One task runner

- **Files:** new `justfile` (or flake `apps`)
- **Size:** S
- **Done when:** the README's commands are `just rebuild`, `just check`, `just update-pins`,
  `just verify-mini`, and nothing else is documented as a raw command.

```make
# pseudo
rebuild host="primary":   ./rebuild.sh --{{host}}
check:                    nix develop --impure --command ./.githooks/check --all
update-pins tool:         ./nix/crew-tools/update.sh {{tool}}
verify-mini:              nix run .#verify-mini
```

### M5: Test `rebuild.sh`

- **Files:** split `rebuild.sh` into `scripts/lib/rebuild-lib.sh` plus a thin entry; new `tests/rebuild.bats`
- **Size:** M
- **Depends on:** A1, A2, A3, B3b (the logic must settle first)
- **Done when:** flag parsing, the host conflict rule, the dirty-tree guard, the placeholder
  guard and the firstmate pin logic each have a bats test, run in CI.

```bash
# pseudo: tests/rebuild.bats
@test "flag conflicts with env" {
  AGENTIC_DEV_ENV_HOST=mini run parse_host --primary
  [ "$status" -ne 0 ]
}
@test "dirty tree refused on mini" {
  touch "$REPO/x.nix"; git -C "$REPO" add x.nix
  run require_reviewed_checkout mini
  [ "$status" -ne 0 ]
}
```

### M6: Split the README

- **Files:** `README.md` to about 150 lines; new `docs/guides/{setup,day-to-day,crew,secrets,adapting,troubleshooting,mini-bringup}.md`
- **Size:** M (mechanical; one guide per commit so reviews stay small)
- **Depends on:** M3 (so paths are final)
- **Done when:** the README has what it is, a quick start, a layout summary and an index of
  guides; each guide owns one topic; no content is lost (compare headings before and after).

### M7: Documentation drift check

- **Files:** new `scripts/check-docs.sh`; add to `.githooks/check --all` and CI
- **Size:** S
- **Depends on:** none (Wave 1)
- **Done when:** CI fails if a doc links to a file that does not exist, or names a repo path in
  backticks that does not exist (this would have caught the stale `GLOSSARY.md` and
  `nix/crew-sandbox` references).

```bash
# pseudo
for f in $(git ls-files '*.md'); do
  grep -oE '\]\(([^)#:]+)' "$f" | sed 's/](//' | while read -r p; do
    [[ -e $(dirname "$f")/$p ]] || echo "$f: dead link $p"
  done
  grep -oE '`[A-Za-z0-9_./-]+\.(nix|sh|md|json|toml)`' "$f" | tr -d '`' | while read -r p; do
    git ls-files --error-unmatch "$p" >/dev/null 2>&1 || echo "$f: missing path $p"
  done
done | tee /dev/stderr | { ! grep -q . ; }
```

### M8: ADR hygiene

- **Files:** `docs/adr/README.md`, `docs/adr/0000-template.md`, new ADRs
- **Size:** S
- **Depends on:** none (Wave 1)
- **Done when:** there is a template with a status line (`proposed`, `accepted`, `superseded by`),
  an index table, a new ADR recording the single-account mini decision, and ADR-0003 is marked
  superseded once A5 lands.

```markdown
# ADR-00NN: Title

Status: accepted | superseded by ADR-00MM
Date: YYYY-MM-DD
Context: ... Decision: ... Consequences: ... Checks: which test or invariant enforces it
```

### M9: Retire finished plans and keep one status page

- **Files:** move `docs/host-split-plan.md` (and similar) to `docs/archive/`; new `docs/STATUS.md`
- **Size:** S
- **Depends on:** C2 to C5 (so "done" is real)
- **Done when:** `STATUS.md` is under 40 lines (done, open, next, last verified date per
  machine), and archived plans carry a "historical" banner.

### M10: Update automation with review gates

- **Files:** new `.github/workflows/update-lock.yml`, `.github/CODEOWNERS`, `.github/pull_request_template.md`
- **Size:** M
- **Done when:** a weekly PR bumps `flake.lock`; changes to `flake.lock`, `nix/crew-tools/pins.nix`,
  `rebuild.sh` and `docs/security-review.md` require your review; the PR template has the
  checklist below. Bumps stay human-merged, as `update.sh` intends.

```markdown
<!-- pull_request_template.md -->

- [ ] both hosts evaluate (CI green)
- [ ] I read the flake.lock diff (inputs younger than 14 days flagged)
- [ ] security review updated if trust boundaries changed
```

### M11: Secret scanning

- **Files:** new `.github/workflows/gitleaks.yml`, optional hook entry
- **Size:** S
- **Depends on:** none. Use a separate workflow so it does not touch `.githooks/check`.
- **Done when:** a pushed fake key fails CI.

### M12: Option descriptions are mandatory

- **Files:** `checks/` (new invariant)
- **Size:** S
- **Depends on:** M1
- **Done when:** CI fails if any `mkOption` under `modules/` lacks a `description`.

```bash
# pseudo
for f in $(git ls-files 'modules/**/*.nix'); do
  awk '/mkOption/{o=1} o&&/description/{o=0} /};/{ if(o){print FILENAME": option without description"; o=0} }' "$f"
done
```

### M13: Add-a-machine template

- **Files:** `hosts/_template/default.nix`, `docs/guides/add-a-machine.md`, a CI fixture
- **Size:** M
- **Depends on:** M3a
- **Done when:** a third machine is "copy the template, name its targets, add a skills
  directory, rebuild", and CI evaluates the template so it cannot rot.

```nix
# pseudo: hosts/_template/default.nix
{ identity, ... }: {
  imports = [ ../../modules/darwin/base.nix ../../modules/darwin/crew-targets.nix ];
  crew.targets = [ "host" ];          # host | vm
  # per-machine apps:  homebrew.casks = [ ... ];  homebrew.taps = [ ... ];
  # per-machine skills: home/.agents/skills-<host>/
}
```

### M14: Known-good tags

- **Files:** new `scripts/tag-known-good.sh`
- **Size:** S
- **Depends on:** C2, C5
- **Done when:** after the mini passes `verify-mini.sh` and `check all`, one command tags the
  commit `known-good-YYYYMMDD` and records it in `docs/STATUS.md`, so a rollback target exists.
- **Built 2026-12-15:** `nix run .#tag-known-good` runs `scripts/tag-known-good.sh`, which runs
  `nix run .#verify-mini` and `nix run .#check -- --all` (or records exit codes a caller supplies
  with `--verify-mini-status`/`--check-status`) and creates the annotated tag
  `known-good-<host>-<date>` on HEAD only when both exited 0. The tag message is the record: the
  commit, the host, both commands and their exit statuses. It stays local, and `git push origin
<tag>` is the documented follow-through. `docs/STATUS.md` is not created here: the tag message
  is the rollback record, and that file belongs to a wider status task. No tag exists on the
  mini yet, because `verify-mini.sh` fails there today.

```bash
# pseudo, superseded by scripts/tag-known-good.sh
./scripts/verify-mini.sh && nix run .#crew-sandbox -- check all ... \
  && git tag -a "known-good-$(date +%Y%m%d)" -m "mini verified" && git push origin --tags
```

---

## Traceability: review item to task

| Review item                                              | Tasks            |
| -------------------------------------------------------- | ---------------- |
| Agents can edit the config that root activates           | A2, A3, A4, D3   |
| Symlink race in `rebuild.sh`                             | A1               |
| ADR-0003 is stale                                        | A5, M8           |
| Mini credentials and trust decision                      | D3, A6           |
| `crew.targets` only gates the services                   | B1               |
| `user` target is half-wired                              | D1, B2           |
| `personal.nix` outside git and the lock                  | D2, B3a, B3b, B4 |
| Homebrew defeats the pin                                 | B5               |
| Broker policy is still the example                       | B6, B9           |
| Duplicate guest pi config                                | B7               |
| "Self-update disabled" unverified                        | B8               |
| CI coverage (checks, guest build, SHA pins)              | E1, E2, E3       |
| `pi` wrapper key name, email in key comment              | A7, A8           |
| Unattended vault, Tailscale, power-cut, VM gates, egress | C1 to C6         |
| crew-sandbox: broker crash, workspace allowlist, cancel  | X1, X2, X3, X4   |
| Codebase growth                                          | M1 to M14        |

## Done for the whole effort

- Every item in `docs/security-review.md`'s deployment checklist is ticked or explicitly accepted.
- `verify-mini.sh` and `check all` pass on the mini after a real reboot, and a known-good tag exists.
- A third machine can be added from the template without reading the source.
- `flake.nix` is under about 120 lines and docs cannot drift silently.
