#!/usr/bin/env bash
# Prove the posture crew.liveLinks selects for each machine's home files.
#
# modules/home/home.nix keeps one link table and lets crew.liveLinks say how an
# entry reaches $HOME. The laptop keeps live links: the store holds a symlink whose
# target is the file in the checkout, so an edit applies without a rebuild. The
# mini copies: the store holds the file itself, which no process running as the
# operator can rewrite. The guides promise each of those, so this test builds what
# the link table would put on each machine and reads the store back. It fails when
# a machine's posture is not the one it is documented to have, which is what a
# flipped default or a link table that ignores the option would produce.
#
# The flake needs the untracked personal.nix by absolute path, and identity.nix
# needs the account running it. The check hook exports both before calling this;
# a direct run gets the same defaults.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
export AGENTIC_DEV_ENV_USER="${AGENTIC_DEV_ENV_USER:-$(id -un)}"
export AGENTIC_DEV_ENV_HOME="${AGENTIC_DEV_ENV_HOME:-$HOME}"
export AGENTIC_DEV_ENV_PERSONAL="${AGENTIC_DEV_ENV_PERSONAL:-$root/personal.nix}"

# rebuild.sh links the clone here, so that path plus the repo-relative source is
# the file the operator edits when an edit needs no rebuild.
checkout="$AGENTIC_DEV_ENV_HOME/.agentic-dev-env"

flake=(nix --extra-experimental-features 'nix-command flakes')

fail() {
  printf 'home-links.test: %s\n' "$*" >&2
  exit 1
}

# $HOME-relative target and repo-relative source, one pair per delivery shape the
# guides name: the global instructions file, a directory of terminal config, the
# pi wrapper, and a skill directory.
targets=(
  ".claude/CLAUDE.md home/AGENTS.md"
  ".config/wezterm home/.config/wezterm"
  ".local/bin/pi home/.local/bin/pi"
  ".agents/skills/writing-for-agents home/.agents/skills/writing-for-agents"
)

# The posture each machine is documented to have. A host with no line here fails
# rather than passing untested.
posture_of() { # host, prints "live" or "copy"
  case "$1" in
    primary) echo live ;;
    mini) echo copy ;;
    *) echo '' ;;
  esac
}

eval_in_repo() { # nix args, resolved against the flake in this checkout
  (cd "$root" && "${flake[@]}" "$@")
}

# The value the option settled to, read from the merged configuration rather than
# from the host file, so an option that stops reaching home.nix fails here too.
live_links_of() { # host
  eval_in_repo eval --impure --raw \
    --apply 'value: if value then "true" else "false"' \
    ".#darwinConfigurations.$1.config.crew.liveLinks"
}

# One built store path per entry of $targets, in the same order: what the link
# table would put on that machine. Building it is what lets the checks below read
# the store instead of trusting the option. --no-link keeps result symlinks out of
# the checkout.
sources_of() { # host
  local host=$1 entry attrs=()
  for entry in "${targets[@]}"; do
    attrs+=(
      ".#darwinConfigurations.$host.config.home-manager.users.\"$AGENTIC_DEV_ENV_USER\".home.file.\"${entry%% *}\".source"
    )
  done
  eval_in_repo build --no-link --print-out-paths --impure "${attrs[@]}"
}

for host in primary mini; do
  posture=$(posture_of "$host")
  [[ -n "$posture" ]] || fail "no documented posture for $host; add it to posture_of."

  expected_links=false
  [[ $posture == live ]] && expected_links=true
  links=$(live_links_of "$host") ||
    fail "$host's crew.liveLinks could not be evaluated."
  [[ $links == "$expected_links" ]] ||
    fail "$host has crew.liveLinks=$links, but it is documented as the $posture posture, which is crew.liveLinks=$expected_links."

  built=$(sources_of "$host") ||
    fail "the link sources for $host could not be built."

  index=0
  for entry in "${targets[@]}"; do
    target=${entry%% *}
    repo=${entry#* }
    index=$((index + 1))
    source=$(printf '%s\n' "$built" | sed -n "${index}p")
    [[ -n "$source" ]] ||
      fail "$host's $target produced no source path."

    if [[ $posture == live ]]; then
      [[ -L "$source" ]] ||
        fail "$host's $target resolves to $source, which is not a symlink; the live posture expects a store symlink back into the checkout."
      linked=$(readlink "$source")
      [[ $linked == "$checkout/$repo" ]] ||
        fail "$host's $target links to $linked, not $checkout/$repo; an edit in the checkout would not reach it without a rebuild."
    else
      [[ ! -L "$source" ]] ||
        fail "$host's $target resolves to a symlink to $(readlink "$source"); the copy posture expects the file itself in the store, where no process running as the operator can rewrite it."
      [[ $source == /nix/store/* ]] ||
        fail "$host's $target resolves to $source, which is outside the store, so it is not read-only."
      if [[ -d "$root/$repo" ]]; then
        diff -r "$root/$repo" "$source" >/dev/null 2>&1 ||
          fail "$host's $target is a store copy whose content differs from $repo."
      else
        cmp -s "$root/$repo" "$source" ||
          fail "$host's $target is a store copy whose content differs from $repo."
      fi
    fi
  done
done

printf 'home-links.test: ok\n'
