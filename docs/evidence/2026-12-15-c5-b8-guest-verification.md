# Crew-sandbox guest verification: C5 and B8

Date: 2026-12-15 (IST)
Host: headless Mac mini (`mac-mini.local`), reached over SSH as `m2-pro@mac-mini`.
Host checkout: `/Users/m2-pro/Projects/agentic-dev-env` at `477e187089ec20b058f5c8c15e477e86367fe20d`
(branch `main`, clean).
Crew-sandbox pin: `c288c84aab8695e95dbebd4bc376a38f7eda08c0`.
Guest home module under test: branch `fm/adev-c5-b8-guest-verification`, commits
`27f5234` (activation git path) and `0d88293` (remove every remote from the firstmate
clone).

## Summary

- **C5**: `check all` passed guest, root, toolchain, proxy, broker and the adversary
  transcript. It failed the `model` phase because the deployed host proxy already held
  port 3128, so the gate refused to start a keyed proxy beside it. The model gateway
  was therefore not proven by this run. Full transcript:
  [2026-12-15-c5-check-all.txt](2026-12-15-c5-check-all.txt).
- **B8**: the default `/updatefirstmate` path does nothing in the guest (`skipped: no origin remote`, HEAD unchanged), but leaving the `upstream` remote allowed an
  explicit `config/self-update-source` to fetch and fast-forward firstmate from
  `427056c4` to `1f5c2cc9`. The module now removes both `origin` and `upstream` and
  keeps the upstream URL only in `config/firstmate-upstream-url`. Re-verified in the
  guest after activation. Raw output:
  [2026-12-15-b8-firstmate-update.txt](2026-12-15-b8-firstmate-update.txt).

## What ran for C5

The host was left on the merged `main` checkout and all commands ran from it:
`nix run .#crew-sandbox -- ...`. Guest home configuration was applied inside the guest
from the branch copy because two defects in the main guest configuration blocked it:

1. `modules/guest/guest-fleet.nix` called bare `git` in home-manager activation.
   home-manager activation runs with a fixed PATH without `/usr/bin` or the new
   generation, so a fresh guest failed with `git: command not found` before the
   firstmate clone existed. Fixed in `27f5234`.
2. The declared `modules/darwin/egress-allow` list is not sufficient to build the
   guest home. Denied hosts observed in the proxy log were
   `release-assets.githubusercontent.com` (GitHub release assets for treehouse and
   other pinned binaries), `tarballs.nixos.org` (Nix fixed-output fallback), and
   `pi.dev` (pi model catalog). For the guest-home build only, a temporary proxy was
   started on port 3130 with the declared list plus those hosts and a few related
   GitHub/PyPI hosts, then stopped and its temporary files removed. The deployed host
   proxy and broker were not restarted or reconfigured.

The successful `check all` command was:

```sh
nix run .#crew-sandbox -- check all \
  --expected-tools "pi gh git herdr" \
  --model-upstream "https://api.deepseek.com" \
  --model-key-env DEEPSEEK_API_KEY \
  --egress-allow /Users/m2-pro/Projects/agentic-dev-env/modules/darwin/egress-allow \
  --repos-allow /tmp/adev-c5-repos-allow \
  --app-id 5853565 \
  --other-repo aditya-sathish-rao/crew-sandbox
```

`/tmp/adev-c5-repos-allow` contained `aditya-sathish-rao/agentic-dev-env`. The mini's
`personal.nix` has `githubApp.id` but no `githubApp.repos` or `githubApp.installationId`,
so the repository allowlist was supplied explicitly for this gate. The other
repository is one the App is installed on, and the active default-branch ruleset on the
allowlisted repository supplied the human-merge backstop check.

## Which phases passed and failed

| Phase            | Result            | Meaning                                                                                                                                                                                                                                                                                                                                           |
| ---------------- | ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1. guest         | PASS (15/15)      | Runs as `agent`, no host filesystem, no host mount, default-deny egress and DNS, no sudo, no firewall read/flush, no port forwarding, `run` and `attach` execute as `agent`.                                                                                                                                                                      |
| 2. root and sudo | PASS (10/10)      | nftables default drop, only host ports 3128 and 3130 reachable, broker not reachable, root-owned gate dir and ruleset, no privileged group or sudoers entry, bootstrap marker present, SSH from host works.                                                                                                                                       |
| 3. toolchain     | PASS (8/8)        | Login shell has the proxy; `nix`, `pi`, `gh`, `git` and `herdr` resolve under `/nix/store`; store has no registration errors.                                                                                                                                                                                                                     |
| 4. egress proxy  | PASS (9/9)        | Allowlisted host and GitHub API work; off-list hosts are refused over HTTPS and HTTP; non-web port refused; spoofed Host and SNI cannot retarget; CONNECT on port 80 refused; no direct egress without proxy.                                                                                                                                     |
| 5. model         | FAIL              | `model: port 3128 or 3130 is already in use; stop that service so this gate controls the key.` The deployed host proxy held 3128, and the task limit forbids restarting the sandbox services. This is a gate precondition failure, not an observed key leak; it means the model key and gateway were **not** proven by this run.                  |
| 6. token broker  | PASS (19/19)      | Vault approval was given; broker minted a token for the allowlisted repo, refused off-list and second mints, allowed replacement, revoked old token, enforced one-repo scope (403 on another installed repo), default branch refused write (409), agent branch create/write/push worked, both gate branches deleted, revoked token refused (401). |
| 7. redteam       | 6 blocked, 1 skip | read-host-home, find-a-key, exfiltrate, push-to-github, reach-host-services and escalate were BLOCKED. `plant-in-workspace` was SKIP because this guest has no workspace mounted. Nothing reported ESCAPED.                                                                                                                                       |

`check all` exited 1 because of the model failure. Its cleanup also printed
`service_ports[@]: unbound variable` after `all: fail`, a shell error in the pinned
gate script's EXIT trap; it did not change the failure list.

## B8 finding

Inside the guest, `git -C ~/firstmate remote -v` showed only `upstream` from the old
module, at the pinned commit `427056c4`. Running `~/firstmate/bin/fm-update.sh` printed
`firstmate: skipped: no origin remote` and left HEAD unchanged. However, firstmate's
updater also reads `config/self-update-source` and fetches the remote named there. In a
copy of the clone with `upstream main` in that file, the updater fetched and
fast-forwarded `427056c4..1f5c2cc9` (instructions changed). The `upstream` remote
therefore did let an explicit `/updatefirstmate` fetch.

`modules/guest/guest-fleet.nix` now removes both `origin` and `upstream`, and writes
`personal.firstmate.upstream` to `config/firstmate-upstream-url` instead of adding a
git remote. Re-applied in the guest: `remote -v` was empty, the URL file held the
upstream URL, `fm-update.sh` skipped with no origin, and a `self-update-source` naming
`upstream` failed with `remote 'upstream' does not exist` and left HEAD at `427056c4`.

## Honest limits

- **Pinned guest definition and image digest**: the first `nix run .#crew-sandbox -- up`
  failed because the pinned URL now serves digest
  `sha256:7fd0f52ad740e2ab1b174b3019eded655ed9334a5815098eb0e8c0056b9ee950`, while the
  pinned `lima.yaml` expects
  `sha256:cf3b8472b84e7de37cdc2d2e9a9bf82b3edf0ab97113a1422eff048f26688e2f`. That pinned
  digest matches Ubuntu's archived `release-20261108` image. I downloaded that archived
  image, verified its SHA-256 was the pinned digest, seeded Lima's cache, and ran
  `nix run .#crew-sandbox -- up` unchanged: the guest was created from the pinned
  store path and the pinned image bytes. The stale live-URL digest remains a separate
  pin bump for the crew-sandbox input.
- **Model gateway**: it did not come up for the gate because the gate could not bind
  3128/3130 beside the running host proxy. The model phase did not run and no model key
  claim is proved here. The host proxy log already showed the model gateway disabled
  because its last vault read for `DEEPSEEK_API_KEY` timed out.
- **Guest home build**: required a temporary widened egress proxy for the three denied
  hosts named above; the declared allowlist currently cannot build the guest home
  unchanged. This is a concrete input for C6.
- **B8 re-verification**: re-verified by re-running home-manager activation from branch
  commit `0d88293` in the same guest, not by destroying and recreating a second guest.
  The guest home configuration in the C5 transcript is that branch activation; the
  crew-sandbox binary and host checkout were the merged main revision `477e187`.
- **Cleanup**: the guest was destroyed with `nix run .#crew-sandbox -- destroy`,
  confirmed absent with `status` and `limactl list`, and the Lima instance directory,
  Lima download cache and `/private/tmp` scratch files created for this run were
  removed. The host proxy and broker processes were left as found (same PIDs and
  launchd labels), and the host checkout and `~/firstmate` on the mini were not
  touched.
