# 0011. The mini's host lane is trusted, and the VM is the boundary for untrusted work

- Status: Accepted
- Date: 2026-11-30
- Amends: [ADR-0010](0010-crew-runs-in-one-vm.md)
- Amended by: [ADR-0018](0018-remote-access-is-declared-and-checked.md)

## Context

The mini runs everything as the operator's single macOS account. The `user` target and the
dedicated `crew` account it declared are retired, so the host crew starts as the operator's
account and shares its login session, vault, `gh` identity and files. That is not an accident of the
migration and it is not an isolation the VM supplies: the Lima guest bounds the work placed
inside it, and nothing bounds a crewmate running on the host lane.

The alternative - a second macOS account, or no host lane at all - was considered and
rejected. A macOS account is the weakest boundary anyway, the mini is a dedicated machine, and
the mini's credentials are scoped to it. This record states the trust decision so the next
reader knows what was accepted rather than inferring an isolation that is not there.

ADR-0010 remains the record for the guest itself: its Lima definition, account split, egress
rule and other accepted properties are unchanged. This record scopes that record's one-VM
placement to the isolation lane, so the host crew is not claimed to have been eliminated.

## Decision

**Host crewmates on the mini are trusted. The VM is the default lane for untrusted work.**

- A crewmate on the mini's host lane runs with the operator's authority on that machine, and
  that is accepted. It can reach the account's files, vault session and credentials.
- The mini holds no personal data. There is nothing on that machine worth exfiltrating except
  the credentials scoped to it.
- Every credential on the mini is scoped to the mini: a spend-capped model key, a bot GitHub
  identity, and the GitHub App installed only on named repositories. A crewmate that leaks one
  of them loses access on that machine, not the operator's identity.
- Untrusted work - any input the operator did not author, such as issue text or a third-party
  repository - belongs in the `vm` target. The guest runs as an unprivileged `agent` account,
  mounts nothing from the host, and reaches the model through the host gateway with a token
  created inside the VM. The host lane is for work the operator already trusts.

Two facts about the mini's machine state are part of this acceptance:

- FileVault is off on the mini and automatic login is enabled for the operator's account,
  because the crew-sandbox proxy and broker are launchd user agents and need a GUI session
  after a reboot. Automatic sign-in cannot work with FileVault on, so the disk is unencrypted.
  Physical access to the machine is therefore full compromise of the account, the vault session
  and every credential on it. That is accepted because the mini holds no personal data.
- Remote Login is declared: `mini.nix` gives the headless module the operator's SSH key, and
  the module enables key-only sshd, so a rebuild re-establishes it. Screen Sharing is enabled
  on the machine by hand; Nix does not manage it. Both doors are now declared as machine state
  and checked by the health command, so key-only SSH is not read as the only way in:
  [ADR-0018](0018-remote-access-is-declared-and-checked.md).

## Consequences

- A compromised host crewmate is a compromise of the operator's account on the mini, bounded
  only by the credentials being scoped to that machine and the machine holding no personal
  data. No code in this repo narrows that further.
- Physical access to the mini is full compromise: the disk is unencrypted and the machine
  signs itself in. Locking the machine away is part of the policy, not something the
  configuration enforces.
- Screen Sharing authenticates with the account password, so key-only SSH is not the machine's
  only way in. Screen Sharing is machine state to re-check after a rebuild; Remote Login is not,
  because the configuration declares its key and the rebuild re-establishes sshd.
- The VM remains the isolation boundary for untrusted work. A task that must be isolated has
  to run in the guest; running it on the host lane gets no boundary at all.
- Retiring the `user` target removed the only macOS-account boundary this repo could draw. A
  future untrusted host lane, or a machine that must hold personal data, needs a new decision
  rather than this one extended.
