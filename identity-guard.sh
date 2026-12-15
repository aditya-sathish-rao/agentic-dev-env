# shellcheck shell=bash
# Sourced by rebuild.sh before evaluation, and by tests/identity.test.sh on its
# own. It refuses an identity that is not the account running the process.

# The home directory the account really has, as the system records it. dscl is
# authoritative on macOS and getent on Linux; id -P is the fallback when neither has an
# entry. The guard runs in CI, on a Linux runner as well as on a Mac, so it cannot
# assume either tool exists.
account_home() {
  local user=$1 home
  home=$(dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | awk '/^NFSHomeDirectory:/ {print $2; exit}')
  if [[ -z "$home" ]]; then
    home=$(getent passwd "$user" 2>/dev/null | cut -d: -f6)
  fi
  if [[ -z "$home" ]]; then
    home=$(id -P "$user" 2>/dev/null | cut -d: -f9)
  fi
  printf '%s\n' "$home"
}

# verify_identity [running_user [running_home]]
#
# Refuse when the identity the rebuild would write is root, is not the account
# running it, or names a home that is not that account's real home. The optional
# arguments exist so the guard can be exercised for a sudo-shaped run without
# actually being root; the real invocation passes neither.
verify_identity() {
  local running_user running_home configured_user configured_home
  running_user="${1-$(id -un)}"
  running_home="${2-$(account_home "$running_user")}"
  configured_user="${AGENTIC_DEV_ENV_USER:-$running_user}"
  configured_home="${AGENTIC_DEV_ENV_HOME:-$HOME}"

  if [[ -z "$running_user" || -z "$running_home" ]]; then
    cat >&2 <<EOF
==> identity: could not read the account running this rebuild.
    account: ${running_user:-unknown} (home ${running_home:-unknown})
    Check that directory services answer for this account, then run ./rebuild.sh again.
EOF
    return 1
  fi

  if [[ "$configured_user" == root ]]; then
    cat >&2 <<EOF
==> identity: refusing to configure root as the login account.
    configuring: $configured_user (home $configured_home)
    running:     $running_user (home $running_home)
    Run ./rebuild.sh as the account it should configure, not through sudo.
EOF
    return 1
  fi

  if [[ "$configured_user" != "$running_user" ]]; then
    cat >&2 <<EOF
==> identity: the rebuild is configuring a different account than the one running it.
    configuring: $configured_user (home $configured_home)
    running:     $running_user (home $running_home)
    Run ./rebuild.sh as $configured_user, or unset AGENTIC_DEV_ENV_USER and AGENTIC_DEV_ENV_HOME.
EOF
    return 1
  fi

  if [[ "$configured_home" != "$running_home" ]]; then
    local advice="Run ./rebuild.sh from a login session for $running_user."
    if [[ -n "${AGENTIC_DEV_ENV_HOME:-}" ]]; then
      advice="Unset AGENTIC_DEV_ENV_HOME so the home follows the running account."
    fi
    cat >&2 <<EOF
==> identity: the rebuild is configuring a home that is not the running account's.
    configuring: $configured_user (home $configured_home)
    running:     $running_user (home $running_home)
    $advice
EOF
    return 1
  fi
}
