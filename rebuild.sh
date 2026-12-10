#!/usr/bin/env bash
# One entry point: provision a fresh macOS machine or re-apply changes. Safe to re-run.
# The rules it applies live in scripts/lib/rebuild-lib.sh, which tests call
# directly; this file is the order they run in, and the steps that change
# something. Nothing here may run for an identity that is not the process.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# The identity guard and the rebuild rules are separate sourceable files so tests
# can exercise them without running the rebuild.
# shellcheck source=/dev/null
source "$DIR/identity-guard.sh"
# shellcheck source=/dev/null
source "$DIR/scripts/lib/rebuild-lib.sh"

USER_NAME="${AGENTIC_DEV_ENV_USER:-$(id -un)}"
HOME_DIR="${AGENTIC_DEV_ENV_HOME:-$HOME}"

# Which machine this is: a configuration name from flake.nix, not the macOS
# hostname. Defaults to primary so a bare ./rebuild.sh works on the Mac you sit
# at; the mini has to ask for itself with --mini.
parse_flags "$@"
apply_host_env

# Nothing below this point may run for an identity that is not the process.
verify_identity || exit 1

# Impure evaluation reads these, so the flake follows whoever is logged in. USER
# and HOME name the verified account too, so identity.nix agrees with the guard
# even when the caller's HOME is stale from a non-login session.
export USER="$USER_NAME"
export HOME="$HOME_DIR"
export AGENTIC_DEV_ENV_USER="$USER_NAME"
export AGENTIC_DEV_ENV_HOME="$HOME_DIR"
export AGENTIC_DEV_ENV_HOST="$HOST"
# personal.nix is gitignored, so a flake in a git repo cannot see it as a tracked
# file. nix/personal.nix imports it by this absolute path instead.
export AGENTIC_DEV_ENV_PERSONAL="$DIR/personal.nix"

# First, before any git call: on a fresh Mac /usr/bin/git is a stub that prompts
# for the Xcode tools, and that prompt aborts the script under set -e.
if ! xcode-select -p >/dev/null 2>&1; then
  echo "==> tools: Xcode command line tools missing - the installer was started." >&2
  echo "    Re-run ./rebuild.sh when it finishes." >&2
  xcode-select --install || true
  exit 1
fi

# Before the first step that changes anything, and before the build that hands a
# store path to root: refuse a checkout no human reviewed.
require_reviewed_checkout "$DIR" "$HOST" "$ALLOW_DIRTY"

# A rebuild says what it is about to change and records what it activated. The
# record lives under /var/db, which the build user cannot write, so nothing
# running as that user can rewrite the baseline the next diff compares against.
STATE_DIR=/var/db/agentic-dev-env
STATE="$STATE_DIR/last-activated"

# The diff and the confirmation are the last refusals before the machine is
# touched, so a run that is declined leaves it exactly as it was.
show_pending_changes "$DIR" "$STATE"
confirm_activation

echo "==> link: $HOME_DIR/.agentic-dev-env -> $DIR"
if [[ -e "$HOME_DIR/.agentic-dev-env" && ! -L "$HOME_DIR/.agentic-dev-env" ]]; then
  echo "==> link: $HOME_DIR/.agentic-dev-env exists and is not a symlink; move it aside first." >&2
  exit 1
fi
ln -sfn "$DIR" "$HOME_DIR/.agentic-dev-env"

git -C "$DIR" config core.hooksPath .githooks

NIX=/nix/var/nix/profiles/default/bin/nix

# Nix installs first. The firstmate block below reads personal.nix through nix
# itself, so on a machine the script has to install Nix on, that install cannot
# wait until afterwards: the read would come back empty and look like a bad file.
echo "==> nix: $NIX"
if [[ ! -x "$NIX" ]]; then
  echo "    installing Determinate Nix..."
  curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix |
    sh -s -- install --determinate
  if [[ ! -x "$NIX" ]]; then
    echo "==> nix: install did not complete; re-run ./rebuild.sh." >&2
    exit 1
  fi
fi

# Nix can read personal.nix now, so refuse a placeholder file before the build and
# before the firstmate clone, which reads the same values.
require_complete_personal "$DIR" "$NIX" "$HOST"

FIRSTMATE="$HOME_DIR/firstmate"
# The fork and upstream come from personal.nix, the same file the flake reads, so
# no tracked file names a personal repository. The host is passed in so the loader
# applies this machine's personal.<host>.nix overlay, exactly as the flake does; a
# missing personal.nix falls back to the generic defaults in nix/personal.nix,
# which have no fork to clone.
personal() {
  AGENTIC_DEV_ENV_PERSONAL="$DIR/personal.nix" "$NIX" eval --impure --raw \
    --expr "let p = import $DIR/nix/personal.nix { host = \"$HOST\"; }; in p.$1" 2>/dev/null || true
}
FIRSTMATE_URL="$(personal firstmate.fork)"
FIRSTMATE_UPSTREAM="$(personal firstmate.upstream)"
if [[ -z "$FIRSTMATE_URL" ]]; then
  # A Nix that cannot evaluate reads the fork as empty, exactly like a file that
  # does not set it. Name the cause that applies instead of always blaming the
  # file: the messages above only prove the install wrote something executable.
  if ! "$NIX" eval --impure --raw --expr '"1"' >/dev/null 2>&1; then
    echo "==> firstmate: nix is not usable ($NIX), so personal.nix cannot be read; fix the Nix install and re-run ./rebuild.sh." >&2
  else
    echo "==> firstmate: personal.nix has no firstmate.fork; copy personal.nix.example and set it." >&2
  fi
  exit 1
fi
EXPECTED_COMMIT="$(<"$DIR/home/firstmate/expected-commit")"
ensure_firstmate_checkout "$FIRSTMATE" "$FIRSTMATE_URL" "$FIRSTMATE_UPSTREAM" "$EXPECTED_COMMIT"
report_firstmate_head "$FIRSTMATE" "$EXPECTED_COMMIT"

# Build as the user who owns the clone, then escalate only for activation. Root
# cannot evaluate a git flake owned by another user (libgit2: "repository path is
# not owned by current user"), which is exactly what a fresh clone is.
#
# No out-link: one in $HOME is user-writable, so another process running as the
# same user could repoint it between the check below and the root-only activation.
# Capture the built store path once, validate it, and hand that exact string to
# root, which activates through the root-owned system profile rather than $HOME.
echo "==> build: $DIR#darwinConfigurations.$HOST.system"
SYSTEM=$(
  "$NIX" build --impure --no-link --print-out-paths \
    "$DIR#darwinConfigurations.$HOST.system"
)
if [[ ! $SYSTEM =~ ^/nix/store/[^[:space:]]+$ ]]; then
  echo "==> build: unexpected output '$SYSTEM'; expected one /nix/store path." >&2
  exit 1
fi

echo "==> activate: $SYSTEM"
sudo -H "${NIX%/*}/nix-env" --profile /nix/var/nix/profiles/system --set "$SYSTEM"
# Not exec: the record has to be written after activation succeeds. A failed
# activation still exits non-zero before it, because this script is set -e.
sudo -H /nix/var/nix/profiles/system/activate
record_activated_commit "$DIR" "$STATE_DIR" "$STATE"
