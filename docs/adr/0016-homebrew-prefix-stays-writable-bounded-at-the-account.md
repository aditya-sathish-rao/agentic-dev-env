# 0016. The Homebrew prefix stays writable, bounded at the account

- Status: Accepted
- Date: 2026-12-10

## Context

`av scan` reports `/opt/homebrew` as writable by the current account.
[ADR-0003](0003-accepted-homebrew-writable-risk.md) accepted that finding: `av harden brew`
refuses while application casks are installed, and a hardened prefix is re-owned away from
the account.

Two things have changed since that record, and one has not. The mini's host lane is now a
stated trust decision of its own
([ADR-0011](0011-mini-host-lane-is-trusted.md)): a crewmate there runs as the operator's
account, the machine holds no personal data, and every credential on it is scoped to that
machine. And the vault cask now comes from a tap that `flake.lock` pins, with activation
that does not upgrade ([ADR-0015](0015-homebrew-taps-are-immutable.md)). What has not
changed is who may write the prefix: `bin`, `Cellar` and `Caskroom` belong to the account
that runs `brew`, so the programs in the prefix are that account's to replace, `gh`
included.

ADR-0015 does not answer this question, and does not need amending to. It settles where the
tap's content comes from, so `brew` can no longer refresh or re-clone that tap. The
prefix's writable directories are untouched by it. Those are two questions with one owner
each: the lock owns the tap source, this record owns the write permission on the prefix.

The alternative, a prefix the account cannot write, was reconsidered and is still refused,
for ADR-0003's reason and for a second one. During activation nix-darwin runs
`brew bundle` as `homebrew.user` (`nix-darwin`'s `homebrew` module, `nix-homebrew.user` in
`configuration.nix`), so the account that runs `brew` has to be able to write the prefix
for the declared formulae and casks to install at all.

## Decision

The Homebrew prefix stays writable by the account that runs `brew`, on every machine this
configuration activates it on. The mini's host lane accepts the `av scan` finding that
reports it. The acceptance is bounded at the account:

- **What is writable is the account's own tools.** `readlink /opt/homebrew/bin/gh` resolves
  into `/opt/homebrew/Cellar/gh-cli/<version>/bin/gh`, and that directory belongs to the
  account, so a same-account process can replace the binary. `av harden gh` gates the
  command through a launcher that asks the vault; it does not make the file unforgeable to
  the account that owns it. That is accepted, because on a lane where a crewmate already has
  the account's authority (ADR-0011) a tool the account can rewrite adds no authority the
  account does not already hold.
- **The prefix holds no secret.** Secrets stay behind `av inject`, as
  [ADR-0005](0005-pi-only-harness.md) puts it. What is writable here is programs, not
  credentials.
- **The finding stays visible.** `av scan` cannot acknowledge or suppress an item, so this
  record is the acknowledgement, exactly as ADR-0003 was.

The acceptance stops at the account. A step that runs as root must not resolve a command
through the prefix, because there writability becomes privilege, and `sudo` on these machines
asks for Touch ID or the account password
(`security.pam.services.sudo_local.touchIdAuth` in `configuration.nix`), neither of which an
unattended crewmate can supply. This record accepts user-level writability of the prefix. It
does not accept the prefix as a root boundary, and the one activation step that currently
treats it as one is named under Consequences as a defect against that boundary.

## Consequences

- `av scan` keeps reporting the item next to the six `PATH` ordering items ADR-0003
  describes. Neither is a defect to fix in this repository.
- A same-account process can replace any tool the prefix installs, the gated `gh` included.
  The gate deters a caller that does not already own the account; it constrains nothing that
  does.
- `brew` keeps working the way Homebrew requires it to: `brew install`, `brew reinstall`
  and the by-hand tap-bump commands from ADR-0015 all run as the account, and no prefix
  directory changes owner.
- The deliberate cost: a compromised crewmate on a host lane stays compromised until the
  account does. The prefix is not a second boundary under ADR-0011, and reading `av scan` as
  one would be wrong.
- **The one step that breaks this boundary today is a defect, not an accepted risk.** The
  root-run activation script nix-darwin generates for Homebrew prepends the prefix to `PATH`
  and then calls `sudo`:

  ```sh
  PATH="/opt/homebrew/bin:/nix/store/...-mas-.../bin:$PATH" \
  sudo --preserve-env=PATH --user=<account> --set-home env ... brew bundle
  ```

  The shell resolves `sudo` through that new `PATH`, so a writable prefix chooses which
  program runs as root. A same-account process can create `/opt/homebrew/bin/sudo` and be
  executed as root at the next rebuild, with no prompt in the way. Nothing here accepts that:
  it is a defect in the activation step, it belongs with the activation hardening this
  repository already does around `rebuild.sh`, and the Checks below reproduce it. Until it is
  closed, the writable prefix is also a same-account path to root, once per rebuild.

## Checks

Nothing automated enforces this decision, and the parts that matter are checkable by hand:

- The writability itself, which is the finding:

  ```sh
  stat -f '%Su:%Sg %Sp' /opt/homebrew/bin /opt/homebrew/Cellar
  ```

  prints the account and mode `775`. No option in `av scan` can record that this is
  accepted, which is why this record exists.

- The root read, on either host:

  ```sh
  nix eval --impure --raw \
    .#darwinConfigurations.mini.config.system.activationScripts.homebrew.text |
    grep -n -A2 'opt/homebrew/bin:'
  ```

  prints the `PATH=` line followed by the `sudo` it now resolves. Wiring an absolute
  `/usr/bin/sudo` into that step, or keeping the prefix off a root `PATH` altogether, makes
  the second line independent of the first; whoever closes the defect should extend this
  check into an assertion at that point.

- `.githooks/check --all` builds `homebrew-state-owner` from `flake.nix`, which asserts only
  that the `var/homebrew` ownership line survives in the mini's activation text. It says
  nothing about this boundary, and it cannot: the boundary is a posture, not a string.
