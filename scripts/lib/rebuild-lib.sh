#!/usr/bin/env bash
# The rules ./rebuild.sh applies, kept apart from the sequence that runs them so
# tests can exercise each rule without a build, root, a network or a real
# personal.nix. The entry point sources this file and calls the functions in
# order; nothing here runs at source time.
#
# Every function either returns 0 or exits non-zero with one message naming the
# rule that broke. Callers pass what each function needs, so no function reads a
# global of its own; the AGENTIC_DEV_ENV_* variables stay in the environment
# because Nix evaluation already reads them.
#
# parse_flags and apply_host_env report through the caller's HOST and ALLOW_DIRTY
# instead of printing, so a help request and a resolved host stay distinct: usage
# on stdout, the host as a value the entry point goes on to use.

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

# Read the flags into HOST and ALLOW_DIRTY. A flag and AGENTIC_DEV_ENV_HOST are
# checked against each other by apply_host_env, not here, so the conflict rule
# holds whether the host came from a flag, the environment or the default.
# ALLOW_DIRTY is one of this function's two outputs: the entry point hands it to
# require_reviewed_checkout, which is the only reader.
# shellcheck disable=SC2034
parse_flags() {
  local arg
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
}

# Resolve HOST from the flag and the environment, then refuse anything that is
# not a configuration name from flake.nix. A flag that disagrees with the
# environment is an error rather than a precedence puzzle: automation that sets
# the variable and a person who typed a flag should never silently disagree.
apply_host_env() {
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
}

# A crewmate on a host target can edit the checkout root later activates, so a
# build there must come from what a human reviewed. The primary Mac is the
# machine a human sits at, so it checks the tree only: local main legitimately
# runs ahead of origin/main between pushes. One message per refusal, so a
# failure names the rule that broke.
require_reviewed_checkout() { # dir host allow_dirty
  local dir=$1 host=$2 allow_dirty=$3

  if [[ $allow_dirty == 1 && $host != primary ]]; then
    echo "==> checkout: --allow-dirty is valid on the primary Mac only; $host builds a reviewed commit." >&2
    exit 1
  fi

  if [[ $allow_dirty == 0 ]] && [[ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]]; then
    echo "==> checkout: $dir has modified tracked files; commit them, or pass --allow-dirty on the primary Mac." >&2
    exit 1
  fi

  [[ $host == primary ]] && return 0

  if ! git -C "$dir" fetch --quiet origin main; then
    echo "==> checkout: cannot fetch origin/main, so HEAD cannot be confirmed as reviewed." >&2
    exit 1
  fi

  local head reviewed
  head=$(git -C "$dir" rev-parse HEAD)
  reviewed=$(git -C "$dir" rev-parse origin/main)
  if [[ $head != "$reviewed" ]]; then
    echo "==> checkout: HEAD ${head:0:12} is not origin/main ${reviewed:0:12}; push it and have it reviewed first." >&2
    exit 1
  fi
}

# A personal.nix that still holds a generic default builds a machine that only
# looks configured: a placeholder provider, model, key secret, App id or upstream.
# nix/personal.nix reports those as dotted paths, and this refuses every one of
# them. The caller runs it after the Nix install rather than before, because the
# file is read through Nix: on a machine the script installs Nix on, an earlier
# read would come back empty and refuse a file that is fine. The escape hatch is
# for a caller that evaluates the generic defaults on purpose, which is what CI
# does with no personal.nix at all.
require_complete_personal() { # dir nix host
  local dir=$1 nix=$2 host=$3

  if [[ ${AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS:-} == 1 ]]; then
    return 0
  fi

  local expr bad path personal_file
  # The loader reads the file this variable names, so the message names that same
  # path rather than repeating where the script set it.
  personal_file=${AGENTIC_DEV_ENV_PERSONAL:-$dir/personal.nix}
  expr="builtins.concatStringsSep \"\n\" (import $dir/nix/personal.nix { host = \"$host\"; })._placeholders"
  if ! bad=$("$nix" eval --impure --raw --expr "$expr" 2>/dev/null); then
    echo "==> personal: cannot read $personal_file, so its placeholders cannot be checked; nix reports:" >&2
    "$nix" eval --impure --raw --expr "$expr" >/dev/null || true
    echo "    Fix that, or the Nix install, and re-run ./rebuild.sh." >&2
    exit 1
  fi

  if [[ -n $bad ]]; then
    echo "==> personal: $personal_file still holds generic defaults, so this build would activate a machine that only looks configured:" >&2
    while IFS= read -r path; do
      echo "    $path" >&2
    done <<<"$bad"
    echo "    Set each path above in $personal_file, or in its personal.$host.nix overlay when the value differs on this host, then re-run ./rebuild.sh." >&2
    echo "    The shape of every value is in $dir/personal.nix.example." >&2
    exit 1
  fi
}

# What this rebuild would change. A first run has no record to compare against,
# and says so instead of failing. An unreadable record is a refusal of its own:
# reading it as a first run would restart the history and hide every change
# since the last activation.
show_pending_changes() { # dir state
  local dir=$1 state=$2 last

  if [[ -e "$state" && ! -r "$state" ]]; then
    echo "==> diff: $state exists but is not readable; fix its permissions and re-run." >&2
    exit 1
  fi
  last=$(head -n 1 "$state" 2>/dev/null || true)
  if [[ -z $last ]]; then
    echo "==> diff: no activation is recorded in $state yet; this is the first recorded rebuild."
    return 0
  fi
  if ! git -C "$dir" cat-file -e "$last^{commit}" 2>/dev/null; then
    echo "==> diff: $state records $last, which is not a commit in $dir; remove that file to start over." >&2
    exit 1
  fi
  echo "==> diff: $last..HEAD"
  git -C "$dir" diff --stat "$last"..HEAD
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
record_activated_commit() { # dir state_dir state
  local dir=$1 state_dir=$2 state=$3 head
  head=$(git -C "$dir" rev-parse HEAD)
  sudo install -d -m 0755 "$state_dir"
  printf '%s\n' "$head" | sudo tee "$state.tmp" >/dev/null
  sudo chmod 0644 "$state.tmp"
  sudo mv "$state.tmp" "$state"
  echo "==> record: activated $head, recorded in $state"
}

# Then firstmate, the one mutable tree: it fast-forwards itself on
# /updatefirstmate. Establish it here, before activation links into its config/,
# so a fresh machine never needs a manual clone first. HTTPS needs no SSH key or
# vault on a new Mac.
#
# The pin has to sit on the fork's default branch. Resetting the branch to a
# commit off it would leave the clone unable to fast-forward on
# /updatefirstmate, which is the one workflow this clone exists for.
ensure_firstmate_checkout() { # firstmate url upstream expected
  local firstmate=$1 url=$2 upstream=$3 expected=$4
  local stub_backup="" unexpected default_ref

  if [[ -d "$firstmate" && ! -d "$firstmate/.git" ]]; then
    # A previous activation can leave a config/ stub. Only a stub of links is
    # safe to move aside; any real file means a human owns this directory.
    unexpected=$(find "$firstmate" -type f -print -quit)
    if [[ -n "$unexpected" ]]; then
      echo "==> firstmate: $firstmate is not a git checkout and contains $unexpected; move it aside first." >&2
      exit 1
    fi
    stub_backup="${firstmate}.hm-stub.$(date +%s)"
    mv "$firstmate" "$stub_backup"
    echo "==> firstmate: moved the activation stub to $stub_backup"
  fi
  if [[ ! -d "$firstmate/.git" ]]; then
    echo "==> firstmate: clone $url -> $firstmate"
    git clone "$url" "$firstmate"
    git -C "$firstmate" remote add upstream "$upstream"
    default_ref=$(git -C "$firstmate" symbolic-ref --quiet --short refs/remotes/origin/HEAD || echo origin/main)
    if ! git -C "$firstmate" merge-base --is-ancestor "$expected" "$default_ref"; then
      echo "==> firstmate: $expected is not on $default_ref; update home/firstmate/expected-commit." >&2
      exit 1
    fi
    git -C "$firstmate" reset --hard "$expected"
    if [[ -n "$stub_backup" ]]; then
      rm -rf "$stub_backup"
      echo "==> firstmate: removed the stub backup after a clean clone"
    fi
  fi
}

# A tree that already exists is self-updating, so a HEAD that differs from the
# pin is reported, not enforced: /updatefirstmate owns this checkout.
report_firstmate_head() { # firstmate expected
  local actual
  actual=$(git -C "$1" rev-parse HEAD)
  if [[ "$actual" == "$2" ]]; then
    echo "==> firstmate: HEAD == expected $2"
  else
    echo "==> firstmate: HEAD $actual differs from expected $2 (reported only; self-update owns this tree)."
  fi
}
