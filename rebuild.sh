#!/usr/bin/env bash
# One entry point: provision a fresh macOS machine or re-apply changes. Safe to re-run.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# The identity guard is a separate sourceable file so tests can exercise it
# without running the rebuild.
# shellcheck source=/dev/null
source "$DIR/identity-guard.sh"

usage() {
  cat <<'EOF'
usage: ./rebuild.sh [--primary | --mini] [--allow-dirty]

  --primary     build and activate the primary Mac's configuration (the default)
  --mini        build and activate the headless Mac mini's configuration
  --allow-dirty build from a checkout with modified tracked files (primary only)

The host is a configuration name from flake.nix, not the macOS hostname. With no
flag it defaults to primary, so a bare ./rebuild.sh works on the Mac you sit at.
On the mini, pass --mini: the default would build the wrong machine.
AGENTIC_DEV_ENV_HOST is still honoured for automation, but a flag and that
variable must agree.

A host target builds only a reviewed checkout: nothing with modified tracked
files, and nothing whose HEAD is not origin/main, because a crewmate there can
edit the tree root then activates. The primary Mac checks the tree but not
HEAD, since local main runs ahead of origin/main between pushes; --allow-dirty
is its way past the tree check and is refused on a host target.

Before it builds, it prints the diff since the commit you last activated and
waits for a yes; a declined answer changes nothing. After a successful
activation it records the new commit under /var/db/agentic-dev-env, which only
root can write, so a rebuild always shows what changed since the last one.

It refuses a personal.nix that still holds a generic default, and names every
path that does, because a machine built from one only looks configured.
AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS=1 is its way past that refusal, for a caller
that evaluates the defaults on purpose: CI has no personal.nix at all.
EOF
}

USER_NAME="${AGENTIC_DEV_ENV_USER:-$(id -un)}"
HOME_DIR="${AGENTIC_DEV_ENV_HOME:-$HOME}"

# Which machine this is: a configuration name from flake.nix, not the macOS
# hostname. Defaults to primary so a bare ./rebuild.sh works on the Mac you sit
# at; the mini has to ask for itself with --mini.
HOST=""
ALLOW_DIRTY=0
for arg in "$@"; do
  case "$arg" in
    --primary) HOST=primary ;;
    --mini) HOST=mini ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "==> host: unknown option '$arg'." >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -n "${AGENTIC_DEV_ENV_HOST:-}" ]]; then
  if [[ -n "$HOST" && "$HOST" != "$AGENTIC_DEV_ENV_HOST" ]]; then
    echo "==> host: --$HOST conflicts with AGENTIC_DEV_ENV_HOST=$AGENTIC_DEV_ENV_HOST." >&2
    exit 1
  fi
  HOST="$AGENTIC_DEV_ENV_HOST"
fi

HOST="${HOST:-primary}"

case "$HOST" in
  primary | mini) ;;
  *)
    echo "==> host: AGENTIC_DEV_ENV_HOST must be primary or mini, got '$HOST'." >&2
    exit 1
    ;;
esac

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

# A crewmate on a host target can edit the checkout root later activates, so a
# build there must come from what a human reviewed. The primary Mac is the
# machine a human sits at, so it checks the tree only: local main legitimately
# runs ahead of origin/main between pushes. One message per refusal, so a
# failure names the rule that broke.
require_reviewed_checkout() {
  if [[ $ALLOW_DIRTY == 1 && $HOST != primary ]]; then
    echo "==> checkout: --allow-dirty is valid on the primary Mac only; $HOST builds a reviewed commit." >&2
    exit 1
  fi

  if [[ $ALLOW_DIRTY == 0 ]] && [[ -n "$(git -C "$DIR" status --porcelain --untracked-files=no)" ]]; then
    echo "==> checkout: $DIR has modified tracked files; commit them, or pass --allow-dirty on the primary Mac." >&2
    exit 1
  fi

  [[ $HOST == primary ]] && return 0

  if ! git -C "$DIR" fetch --quiet origin main; then
    echo "==> checkout: cannot fetch origin/main, so HEAD cannot be confirmed as reviewed." >&2
    exit 1
  fi

  local head reviewed
  head=$(git -C "$DIR" rev-parse HEAD)
  reviewed=$(git -C "$DIR" rev-parse origin/main)
  if [[ $head != "$reviewed" ]]; then
    echo "==> checkout: HEAD ${head:0:12} is not origin/main ${reviewed:0:12}; push it and have it reviewed first." >&2
    exit 1
  fi
}

# A personal.nix that still holds a generic default builds a machine that only
# looks configured: a placeholder provider, model, key secret, App id or upstream.
# nix/personal.nix reports those as dotted paths, and this refuses every one of
# them. Called after the Nix install below rather than beside the guard above,
# because the file is read through Nix: on a machine the script installs Nix on,
# an earlier read would come back empty and refuse a file that is fine. The
# escape hatch is for a caller that evaluates the generic defaults on purpose,
# which is what CI does with no personal.nix at all.
require_complete_personal() {
  if [[ ${AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS:-} == 1 ]]; then
    return 0
  fi

  local expr bad path personal_file
  # The loader reads the file this variable names, so the message names that same
  # path rather than repeating where the script set it.
  personal_file=${AGENTIC_DEV_ENV_PERSONAL:-$DIR/personal.nix}
  expr="builtins.concatStringsSep \"\n\" (import $DIR/nix/personal.nix { host = \"$HOST\"; })._placeholders"
  if ! bad=$("$NIX" eval --impure --raw --expr "$expr" 2>/dev/null); then
    echo "==> personal: cannot read $personal_file, so its placeholders cannot be checked; nix reports:" >&2
    "$NIX" eval --impure --raw --expr "$expr" >/dev/null || true
    echo "    Fix that, or the Nix install, and re-run ./rebuild.sh." >&2
    exit 1
  fi

  if [[ -n $bad ]]; then
    echo "==> personal: $personal_file still holds generic defaults, so this build would activate a machine that only looks configured:" >&2
    while IFS= read -r path; do
      echo "    $path" >&2
    done <<<"$bad"
    echo "    Set each path above in $personal_file, or in its personal.$HOST.nix overlay when the value differs on this host, then re-run ./rebuild.sh." >&2
    echo "    The shape of every value is in $DIR/personal.nix.example." >&2
    exit 1
  fi
}

# Before the first step that changes anything, and before the build that hands a
# store path to root: refuse a checkout no human reviewed.
require_reviewed_checkout

# A rebuild says what it is about to change and records what it activated. The
# record lives under /var/db, which the build user cannot write, so nothing
# running as that user can rewrite the baseline the next diff compares against.
STATE_DIR=/var/db/agentic-dev-env
STATE="$STATE_DIR/last-activated"

# What this rebuild would change. A first run has no record to compare against,
# and says so instead of failing. An unreadable record is a refusal of its own:
# reading it as a first run would restart the history and hide every change
# since the last activation.
show_pending_changes() {
  local last
  if [[ -e "$STATE" && ! -r "$STATE" ]]; then
    echo "==> diff: $STATE exists but is not readable; fix its permissions and re-run." >&2
    exit 1
  fi
  last=$(head -n 1 "$STATE" 2>/dev/null || true)
  if [[ -z $last ]]; then
    echo "==> diff: no activation is recorded in $STATE yet; this is the first recorded rebuild."
    return 0
  fi
  if ! git -C "$DIR" cat-file -e "$last^{commit}" 2>/dev/null; then
    echo "==> diff: $STATE records $last, which is not a commit in $DIR; remove that file to start over." >&2
    exit 1
  fi
  echo "==> diff: $last..HEAD"
  git -C "$DIR" diff --stat "$last"..HEAD
}

# Activation replaces what root owns, so the operator answers after reading the
# diff. Anything but an explicit yes refuses: an empty answer, a typo, or a
# closed stdin must never activate a machine.
confirm_activation() {
  local reply
  printf '==> confirm: activate this build? [y/N] '
  if ! read -r reply || [[ ! $reply =~ ^[yY]([eE][sS])?$ ]]; then
    echo
    echo "==> confirm: not confirmed; nothing was built or activated." >&2
    exit 1
  fi
}

# Record the commit that is now active, so the next rebuild starts its diff
# here. Written as root through a temporary file, so a run that dies mid-write
# leaves the previous record intact rather than a truncated commit.
record_activated_commit() {
  local head
  head=$(git -C "$DIR" rev-parse HEAD)
  sudo install -d -m 0755 "$STATE_DIR"
  printf '%s\n' "$head" | sudo tee "$STATE.tmp" >/dev/null
  sudo chmod 0644 "$STATE.tmp"
  sudo mv "$STATE.tmp" "$STATE"
  echo "==> record: activated $head, recorded in $STATE"
}

# The diff and the confirmation are the last refusals before the machine is
# touched, so a run that is declined leaves it exactly as it was.
show_pending_changes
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
require_complete_personal

# Then firstmate, the one mutable tree: it fast-forwards itself on /updatefirstmate.
# Establish it here, before activation links into its config/, so a fresh machine
# never needs a manual clone first. HTTPS needs no SSH key or vault on a new Mac.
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
stub_backup=""
if [[ -d "$FIRSTMATE" && ! -d "$FIRSTMATE/.git" ]]; then
  # A previous activation can leave a config/ stub. Only a stub of links is safe
  # to move aside; any real file means a human owns this directory.
  unexpected=$(find "$FIRSTMATE" -type f -print -quit)
  if [[ -n "$unexpected" ]]; then
    echo "==> firstmate: $FIRSTMATE is not a git checkout and contains $unexpected; move it aside first." >&2
    exit 1
  fi
  stub_backup="${FIRSTMATE}.hm-stub.$(date +%s)"
  mv "$FIRSTMATE" "$stub_backup"
  echo "==> firstmate: moved the activation stub to $stub_backup"
fi
if [[ ! -d "$FIRSTMATE/.git" ]]; then
  echo "==> firstmate: clone $FIRSTMATE_URL -> $FIRSTMATE"
  git clone "$FIRSTMATE_URL" "$FIRSTMATE"
  git -C "$FIRSTMATE" remote add upstream "$FIRSTMATE_UPSTREAM"
  # The pin has to sit on the fork's default branch. Resetting the branch to a
  # commit off it would leave the clone unable to fast-forward on /updatefirstmate,
  # which is the one workflow this clone exists for.
  default_ref=$(git -C "$FIRSTMATE" symbolic-ref --quiet --short refs/remotes/origin/HEAD || echo origin/main)
  if ! git -C "$FIRSTMATE" merge-base --is-ancestor "$EXPECTED_COMMIT" "$default_ref"; then
    echo "==> firstmate: $EXPECTED_COMMIT is not on $default_ref; update home/firstmate/expected-commit." >&2
    exit 1
  fi
  git -C "$FIRSTMATE" reset --hard "$EXPECTED_COMMIT"
  if [[ -n "$stub_backup" ]]; then
    rm -rf "$stub_backup"
    echo "==> firstmate: removed the stub backup after a clean clone"
  fi
fi
actual=$(git -C "$FIRSTMATE" rev-parse HEAD)
if [[ "$actual" == "$EXPECTED_COMMIT" ]]; then
  echo "==> firstmate: HEAD == expected $EXPECTED_COMMIT"
else
  echo "==> firstmate: HEAD $actual differs from expected $EXPECTED_COMMIT (reported only; self-update owns this tree)."
fi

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
record_activated_commit
