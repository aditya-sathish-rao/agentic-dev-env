# Security review: single-user headless Mac mini

- Date: 2026-12-01
- Scope: the uncommitted single-user mini changes and the directly related headless,
  credential, SSH, Tailscale, VM, broker, and rebuild configuration
- Status: findings recorded only; no remediation applied

## Summary

| #   | Severity | File                              | Lines          | Finding                                                                    | Confidence |
| --- | -------- | --------------------------------- | -------------- | -------------------------------------------------------------------------- | ---------- |
| 1   | High     | `mini.nix`, `home/.local/bin/pi`  | 33-40; 43-44   | Host crewmates run with the operator's authority and credentials           | 10/10      |
| 2   | Medium   | `mini.nix`, `crew-user.nix`       | 22-36; 23-48   | The old `crew` account and token may survive the migration                 | 9/10       |
| 3   | Medium   | `crew-sandbox.nix`, `mini.nix`    | 34-60; 50-53   | Automatic login does not guarantee unattended vault access                 | 9/10       |
| 4   | Medium   | `crew-sandbox.nix`                | 51             | Broker repository policy remains the embedded example                      | 9/10       |
| 5   | Medium   | `tailscale.nix`, `mini.nix`       | 9; 42-61       | Headless access is enabled but not joined, restricted, and recovery-tested | 8/10       |
| 6   | Medium   | `rebuild.sh`, `configuration.nix` | 139-150; 61-88 | Mutable and unverified inputs weaken rebuild integrity                     | 9/10       |

Findings 1 and 2 concern the current single-user migration. Findings 3-6 are
pre-existing design or deployment risks exposed by that review.

## 1. Host crewmates inherit the operator's authority

**Severity: High. Confidence: 10/10.**

The mini now enables the `host` crew target as the automatically signed-in operator.
Every host crewmate can invoke the `pi` wrapper, which uses `av inject` to supply the
real model key. The same macOS account owns the login session, vault session, GitHub
credentials, SSH agent, and files. Automatic login makes that session available after
reboot without anyone present.

A prompt-injected host crewmate can therefore act with the operator's privileges. The
Lima VM does not isolate this host lane. This is a deliberate consequence of choosing
one macOS user, but it must not be mistaken for VM isolation.

**Evidence:**

- `mini.nix:33-36` enables `host` and `vm`.
- `mini.nix:40` selects the operator as the automatic-login user.
- `home.nix` installs the vault-injecting `pi` wrapper and the `mate` alias.
- `home/.local/bin/pi:43-44` injects the model key into crewmate processes.
- The broker separately reads `GITHUB_APP_PRIVATE_KEY` from the operator's vault.

**Recommended direction:**

Do not run untrusted host crewmates as the operator. Keep the fleet in the VM, or use
a separate non-admin macOS worker without the operator's vault, SSH agent, GitHub
credential, or login-session access. If a host Apple-build lane is required, scope its
credentials separately rather than injecting the operator's model key into every
worker.

If fully trusted host crewmates are intentional, document that trust decision and keep
sensitive personal data and credentials off the mini.

## 2. The old `crew` account and token may survive

**Severity: Medium. Confidence: 9/10.**

Removing `crew-user.nix` stops declaring the `crew` account, but it is not a reliable
one-time migration for an account that already exists. In the pinned nix-darwin user
management model, deletion is derived from names retained in `knownUsers` and
`knownGroups`; simply removing the module does not guarantee deletion.

The old account may retain its shell and home. `/etc/crew-sandbox/model-token` may
also remain after the new configuration stops managing it. That would violate the
intended single-user state and leave an unnecessary login and bearer credential.

**Recommended direction:**

Before or after the first rebuilt configuration, inspect whether the account, group,
home, and token actually exist. If they do, perform an explicit one-time migration:
disable authentication and the shell, preserve anything needed, remove the obsolete
token and directory, then remove the account and group. Do not re-add the account to
`knownUsers` merely to trigger deletion without first disabling access.

## 3. Automatic login does not guarantee unattended vault access

**Severity: Medium. Confidence: 9/10.**

Automatic login starts the GUI session and its LaunchAgents, but it does not authorize
unattended vault reads. The pinned `crew-sandbox` module records that LaunchAgent
reads required manual approval, including through a blessed script.

After reboot, the broker can repeatedly fail because it cannot resolve
`GITHUB_APP_PRIVATE_KEY`. The proxy can start with its model gateway disabled when the
model key is unavailable. The documented launcher approval covers interactive `av
inject`; it does not establish automatic authorization for these LaunchAgents.

**Recommended direction:**

Perform a real reboot test and inspect both service health and vault authorization
history. Establish and document a persistent service-specific grant for the exact
signed jobs, or deliberately choose a host-bound secret backend and record its at-rest
risk. Missing credentials should produce a loud failed health check rather than an
apparently running but incomplete service.

## 4. Broker repository policy remains the example

**Severity: Medium. Confidence: 9/10.**

Only the GitHub App ID is configured. No repository allowlist or installation ID is
provided, so the broker uses the pinned example allowlist containing only
`crew-broker`. Real project token requests will fail unless that policy is replaced.
The broker also expects to discover exactly one App installation when no installation
ID is pinned.

The broker listens on loopback and has no caller authentication. Any process running
as the operator can request or revoke tokens for repositories admitted by its policy.
The guest firewall correctly blocks the broker port, but the new host crew runs on the
broker's loopback side.

**Recommended direction:**

Provision an explicit per-host repository allowlist and pin the intended installation
ID. Install the App only on required repositories and grant only required permissions.
Apply branch protection that prevents direct default-branch writes and self-merges.
Keep port 3129 closed to the guest and do not expose it to host crewmates without
per-task caller authentication.

## 5. Headless access needs enrollment, restriction, and recovery testing

**Severity: Medium. Confidence: 8/10.**

The configuration starts `tailscaled` and key-only SSH, but Nix does not join the
machine to a tailnet. It also does not verify `BackendState=Running`, restrict SSH to
the tailnet, or configure the Screen Sharing recovery path claimed by the host-split
plan.

A fresh or erased mini can therefore boot with SSH listening but remain unreachable
through the only expected access path. Tailscale ACLs remain external state and must
be reviewed separately.

**Recommended direction:**

Document and verify the one-time Tailscale join using a tagged, least-privilege device
identity. Test key-only SSH after reboot and confirm that password authentication has
not silently fallen back. Restrict exposure with tailnet ACLs and host firewall
policy. Configure and test Screen Sharing or another break-glass path, then run the
headless verification and a screen-disconnected power-cut recovery test before
deployment.

## 6. Rebuild executes mutable and unverified inputs

**Severity: Medium. Confidence: 9/10.**

A fresh rebuild pipes a mutable Determinate Nix installer URL directly into `sh`
without a version or digest check. Existing firstmate checkouts may differ from
`expected-commit` with only a warning. Homebrew taps are mutable and activation
auto-update is enabled, so identical flake inputs can install different vault and
GitHub tooling over time.

These choices weaken reproducibility and allow upstream or local drift to become
executed code.

**Recommended direction:**

Pin and hash-verify the Nix installer before execution. Fail closed on unexpected
firstmate commits, or make self-update an explicit reviewed operation. Prefer
immutable taps and disable activation auto-update; update vault and `gh` through
reviewed lockfile changes with recorded versions and artifact hashes. Where mutable
Homebrew behavior is intentionally retained, record the accepted risk explicitly.

## Positive controls verified

- SSH password and keyboard-interactive authentication are disabled by the pinned
  headless module; root SSH login is disabled.
- The declared SSH credential is a public key, not a private key.
- Tailscale is declared as a system daemon and can start before login.
- The broker and proxy bind to `127.0.0.1`, not all interfaces.
- The broker refuses an empty repository allowlist and requests repository-scoped,
  expiring GitHub App installation tokens.
- The VM definition has no host home mounts and disables SSH-agent forwarding.
- The guest firewall does not open the broker port to guest agents.
- The model gateway requires a client token and does not start without the model key,
  token, and upstream.
- The guest uses an unprivileged `agent` account; its Lima administration `crew`
  account is separate from macOS users.

## Deployment checklist

- [ ] Decide and document whether host crewmates are fully trusted.
- [ ] Remove any legacy macOS `crew` account, group, home, and model token explicitly.
- [ ] Save `OPENROUTER_API_KEY` and `GITHUB_APP_PRIVATE_KEY` in Automic Vault.
- [ ] Configure the GitHub App ID, installation ID, repository allowlist, permissions,
      and branch protection.
- [ ] Configure an explicit VM egress allowlist appropriate for the workload.
- [ ] Join Tailscale and apply least-privilege tailnet ACLs.
- [ ] Verify the laptop public key in `headless.sshKeys` and test key-only SSH.
- [ ] Configure and test a break-glass recovery path.
- [ ] Reboot with no display attached and verify Tailscale, SSH, automatic login,
      vault authorization, proxy, broker, and VM health.
- [ ] Pin or explicitly accept the remaining mutable rebuild inputs.
