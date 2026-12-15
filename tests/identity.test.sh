#!/usr/bin/env bash
# Prove the rebuild refuses an identity that is not the account running it. The
# guard is sourced from identity-guard.sh, so this needs no root and touches no
# profile. The cases that need a non-root running account are skipped as root.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
run_user=$(id -un)

# shellcheck source=/dev/null
source "$root/identity-guard.sh"

status=0

fail() {
  printf 'identity.test: %s\n' "$*" >&2
  exit 1
}

# The home the system records for the running account, read independently of the
# guard. A failed read falls through to getent, then id -P, and a missing oracle fails
# loudly, so no assertion below can pass vacuously. This test runs in CI on a Linux
# runner, where dscl does not exist and getent answers.
run_home=$(dscl . -read "/Users/$run_user" NFSHomeDirectory 2>/dev/null | awk '/^NFSHomeDirectory: /{print $2; exit}') || true
if [[ -z "$run_home" ]]; then
  run_home=$(getent passwd "$run_user" 2>/dev/null | cut -d: -f6) || true
fi
if [[ -z "$run_home" ]]; then
  run_home=$(id -P "$run_user" 2>/dev/null | cut -d: -f9) || true
fi
[[ -n "$run_home" ]] || fail "could not read a home directory for $run_user"

if [[ "$run_user" == root ]]; then
  printf 'identity.test: running as root; skipping the cases that need a non-root account.\n' >&2
fi

assert_refused() {
  local description=$1
  shift
  [[ $status -ne 0 ]] || fail "$description: expected a refusal, got success"
  local needle
  for needle in "$@"; do
    [[ "$output" == *"$needle"* ]] || fail "$description: refusal does not name '$needle': $output"
  done
}

configured_user="not-$run_user"
configured_home="/tmp/identity-test-$configured_user"

if output=$(AGENTIC_DEV_ENV_USER="$configured_user" AGENTIC_DEV_ENV_HOME="$configured_home" verify_identity 2>&1); then
  status=0
else
  status=$?
fi
assert_refused "mismatched AGENTIC_DEV_ENV_USER" \
  "$configured_user" "$configured_home" "$run_user" "$run_home"

if [[ "$run_user" != root ]]; then
  if output=$(AGENTIC_DEV_ENV_USER="$run_user" AGENTIC_DEV_ENV_HOME="$configured_home" verify_identity 2>&1); then
    status=0
  else
    status=$?
  fi
  assert_refused "home that is not the running account's" \
    "$run_user" "$configured_home" "$run_home"
fi

# An unreadable oracle is unknown, not a match: with HOME set-but-empty (the
# automation shape) an empty running home must refuse instead of accepting "".
if output=$(unset AGENTIC_DEV_ENV_USER AGENTIC_DEV_ENV_HOME && HOME='' verify_identity "$run_user" "" 2>&1); then
  status=0
else
  status=$?
fi
assert_refused "an unreadable running home" "$run_user" "could not read"

# A sudo-shaped run: both the configured and running accounts are root, but the
# guard is called with those values instead of the test becoming root.
if output=$(AGENTIC_DEV_ENV_USER=root AGENTIC_DEV_ENV_HOME=/var/root verify_identity root /var/root 2>&1); then
  status=0
else
  status=$?
fi
assert_refused "root identity" root /var/root

if [[ "$run_user" != root ]]; then
  # A sudo-shaped run that still carries the operator's environment: the refusal
  # must name both accounts from the account-mismatch branch, not claim the
  # configuration names root.
  if output=$(AGENTIC_DEV_ENV_USER="$run_user" AGENTIC_DEV_ENV_HOME="$run_home" verify_identity root /var/root 2>&1); then
    status=0
  else
    status=$?
  fi
  assert_refused "sudo carrying the operator's environment" \
    "$run_user" "$run_home" root /var/root "different account than the one running it"
  [[ "$output" != *"refusing to configure root"* ]] ||
    fail "sudo carrying the operator's environment was refused as root: $output"

  if output=$(unset AGENTIC_DEV_ENV_USER AGENTIC_DEV_ENV_HOME && HOME="$run_home" verify_identity 2>&1); then
    status=0
  else
    status=$?
  fi
  [[ $status -eq 0 ]] || fail "the running account's own identity was refused: $output"
fi

# identity.nix enforces the same rule for a direct nix eval, not only through the
# script. The environment is pinned to the real account so a caller's exported
# values cannot make the mismatch test pass by accident.
if command -v nix >/dev/null 2>&1; then
  if output=$(AGENTIC_DEV_ENV_USER="$configured_user" AGENTIC_DEV_ENV_HOME="$configured_home" \
    USER="$run_user" HOME="$run_home" \
    nix --extra-experimental-features 'nix-command flakes' eval --impure --raw \
    --expr "import \"$root/identity.nix\"" 2>&1); then
    status=0
  else
    status=$?
  fi
  assert_refused "identity.nix with a mismatched environment" \
    "$configured_user" "$configured_home" "$run_user" "$run_home"

  # The same evaluation must accept the identity the guard just verified and
  # name the home the system records for that account.
  if output=$(AGENTIC_DEV_ENV_USER="$run_user" AGENTIC_DEV_ENV_HOME="$run_home" \
    USER="$run_user" HOME="$run_home" \
    nix --extra-experimental-features 'nix-command flakes' eval --impure --raw \
    --expr "(import \"$root/identity.nix\").homeDirectory"); then
    status=0
  else
    status=$?
  fi
  [[ $status -eq 0 ]] || fail "identity.nix refused the running account's own identity: $output"
  [[ "$output" == "$run_home" ]] || fail "identity.nix named home '$output', not '$run_home'"
fi

printf 'identity.test: ok\n'
