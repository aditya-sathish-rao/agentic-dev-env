#!/usr/bin/env bash
# Record a machine as known-good: one annotated tag on the commit this checkout
# has, created only after the mini's health check and the full repo gate both
# passed.
#
# A known-good tag is what a later failure is compared against: "the services,
# the guest and the gate were all good on this commit, on this machine, on this
# date", instead of a memory of that. The tag is `known-good-<host>-<date>`,
# where the host is the configuration name from flake.nix (primary or mini, the
# same name ./rebuild.sh takes) and the date is the machine's local date. Its
# message carries the commit, the host, and both commands with the exit status
# each returned and whether it ran now or was supplied as evidence.
#
# What counts as verified is exactly two commands, run from the repository root:
#
#   nix run .#verify-mini       the machine's own health: tailscale, SSH, the
#                               auto-login user, the listeners, the guest, logs
#   nix run .#check -- --all    the full gate: formatters, linters, the tests,
#                               the identity checks and the flake evaluation
#
# The health check runs first because it is cheap and the gate is minutes: a
# failed health check already decides the outcome, so the gate is not started.
# A caller that has just run both may pass their exit codes instead, with
# --verify-mini-status <code> and --check-status <code>, and then both must be
# given. The tag message says those outcomes were supplied, not re-run, so a
# reader can tell this script's own run from someone else's word.
#
# The tag stays local to this checkout, never pushed. It is evidence about one
# machine at one moment - running launchd agents, a logged-in tailnet node, a
# live guest - and none of that is reproducible from the commit, so a pushed tag
# would claim, for every clone and every other machine, something only this
# machine ever saw. Publishing is a deliberate follow-through when a shared
# rollback target is wanted, documented in the bring-up guide:
#
#   git push origin known-good-<host>-<date>
#
# A checkout with modified tracked files is refused, because both commands run
# on the working tree while the tag names a commit: a dirty tree would record
# evidence about a tree no commit matches. Untracked files do not change the
# commit, so they are ignored here, as ./rebuild.sh ignores them.
#
# Running it again for the same host, date and commit is a no-op: the tag is
# already on HEAD, so there is nothing new to record and no check is re-run. A
# same-day tag on a different commit is refused rather than replaced, so the
# evidence a tag carries is never quietly overwritten.
#
# Run it through `nix run .#tag-known-good`. Nothing on the machine changes
# except the tag: the two checks read, and this script writes no other file.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# The host is a configuration name, and the rule for resolving and validating it
# lives with the rebuild that owns it, so a new machine is added in one place.
# shellcheck source=/dev/null
source "$DIR/lib/rebuild-lib.sh"

usage() {
  cat <<'EOF'
usage: tag-known-good.sh [--primary | --mini] [--verify-mini-status <code> --check-status <code>]

  --primary, --mini           which machine's configuration this tag names (the
                              default is primary, as in ./rebuild.sh)
  --verify-mini-status <code> the exit code of an earlier `nix run .#verify-mini`
  --check-status <code>       the exit code of an earlier `nix run .#check -- --all`

With no --*-status, both commands are run and their own exit codes recorded.
With either --*-status, both must be given and neither command is run: the tag
then records outcomes supplied by the caller.

On success it creates `known-good-<host>-<local date>` on HEAD, annotated with
the commit, the host and both commands with their exit codes. The tag is local
to this checkout; `git push origin <tag>` publishes it deliberately, which is in
docs/guides/mini-bringup.md. Nothing is tagged unless both checks exited 0.

Run it through `nix run .#tag-known-good`, which resolves the checkout the way
the other apps do.
EOF
}

refuse() {
  printf 'tag-known-good: %s\n' "$*" >&2
  exit 1
}

# Flags are read here rather than by rebuild-lib's parse_flags, which does not
# know the two evidence flags; the resolved HOST is then handed to the shared
# host rule.
parse_flags() {
  HOST=""
  verify_mini_evidence=""
  check_evidence=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --primary) HOST=primary ;;
      --mini) HOST=mini ;;
      --verify-mini-status | --check-status)
        local flag=$1 code
        shift
        [[ $# -gt 0 ]] || {
          printf 'tag-known-good: %s needs an exit code.\n' "$flag" >&2
          usage >&2
          exit 2
        }
        code=$1
        [[ $code =~ ^[0-9]+$ ]] || {
          printf 'tag-known-good: %s needs an exit code, got %s.\n' "$flag" "$code" >&2
          exit 2
        }
        if [[ $flag == --verify-mini-status ]]; then
          verify_mini_evidence=$code
        else
          check_evidence=$code
        fi
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        printf 'tag-known-good: unknown argument: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  if [[ -n $verify_mini_evidence && -z $check_evidence ]] ||
    [[ -z $verify_mini_evidence && -n $check_evidence ]]; then
    printf 'tag-known-good: --verify-mini-status and --check-status are supplied together or not at all.\n' >&2
    usage >&2
    exit 2
  fi
}

parse_flags "$@"
apply_host_env

repo=$(git rev-parse --show-toplevel 2>/dev/null) || {
  printf "tag-known-good: not inside a git checkout; run it through 'nix run .#tag-known-good' in one.\n" >&2
  exit 2
}

head=$(git -C "$repo" rev-parse --verify HEAD 2>/dev/null) || refuse "$repo has no commit to tag; make one first."

tag="known-good-$HOST-$(date +%Y%m%d)"

# The same name on the same commit is the outcome this run would produce, so it
# is reported instead of re-verified. The same name on another commit would mean
# replacing evidence, which this refuses to do.
existing=$(git -C "$repo" rev-parse --verify --quiet "refs/tags/$tag^{commit}" || true)
if [[ -n $existing ]]; then
  if [[ $existing == "$head" ]]; then
    printf 'tag-known-good: %s already names HEAD %s; nothing to record, so nothing was run.\n' \
      "$tag" "${head:0:12}"
    exit 0
  fi
  refuse "$tag already names ${existing:0:12}, not HEAD ${head:0:12}; delete it with 'git tag -d $tag' if this commit supersedes it."
fi

if [[ -n $(git -C "$repo" status --porcelain --untracked-files=no) ]]; then
  refuse "$repo has modified tracked files; commit or stash them, so the tag names the commit both checks run on."
fi

# The two checks stream their output so a long gate is not a silent wait, and
# keep it in one file the refusal can point at. The status kept is the check's
# own, not tee's, which is why the pipeline is read through PIPESTATUS.
log=$(mktemp "${TMPDIR:-/tmp}/tag-known-good.XXXXXX") || refuse 'cannot create a log file for the checks.'
keep_log=0
trap '[[ $keep_log == 1 ]] || rm -f "$log"' EXIT

run_check() { # label command...
  local label=$1 code
  shift
  printf '==> %s: running %s\n' "$label" "$*"
  (cd "$repo" && "$@") 2>&1 | tee "$log"
  code=${PIPESTATUS[0]}
  printf '==> %s: exit %s\n' "$label" "$code"
  return "$code"
}

if [[ -n $verify_mini_evidence ]]; then
  verify_mini_status=$verify_mini_evidence
  verify_mini_line="nix run .#verify-mini: exit $verify_mini_status (supplied with --verify-mini-status, not re-run)"
elif run_check verify-mini nix run .#verify-mini; then
  verify_mini_status=0
  verify_mini_line="nix run .#verify-mini: exit 0 (ran now)"
else
  verify_mini_status=$?
  verify_mini_line="nix run .#verify-mini: exit $verify_mini_status (ran now)"
fi

if [[ -n $check_evidence ]]; then
  check_status=$check_evidence
  check_line="nix run .#check -- --all: exit $check_status (supplied with --check-status, not re-run)"
elif [[ $verify_mini_status -ne 0 ]]; then
  check_status=''
  check_line="nix run .#check -- --all: not run, because verify-mini failed first"
elif run_check check nix run .#check -- --all; then
  check_status=0
  check_line="nix run .#check -- --all: exit 0 (ran now)"
else
  check_status=$?
  check_line="nix run .#check -- --all: exit $check_status (ran now)"
fi

if [[ $verify_mini_status -ne 0 || $check_status != 0 ]]; then
  keep_log=1
  {
    printf 'tag-known-good: refusing to tag %s:\n' "$tag"
    printf '  %s\n' "$verify_mini_line"
    printf '  %s\n' "$check_line"
    printf "Nothing was tagged. Fix what failed and run 'nix run .#tag-known-good' again.\n"
    printf 'The output of the checks that ran is above and in %s\n' "$log"
  } >&2
  exit 1
fi

message=$(
  cat <<EOF
known-good: $HOST verified on $(date +%Y-%m-%d)

commit: $head
host: $HOST
verified:
  $verify_mini_line
  $check_line

Created by scripts/tag-known-good.sh (nix run .#tag-known-good).
Local to this checkout and not pushed: the checks above describe this machine at
one moment, not what the commit alone proves. To publish it deliberately:
  git push origin $tag
EOF
)

if ! git -C "$repo" tag -a "$tag" -m "$message" "$head"; then
  refuse "could not create $tag on ${head:0:12}."
fi

printf 'tag-known-good: %s -> %s (%s)\n' "$tag" "${head:0:12}" "$HOST"
printf "tag-known-good: local only; push it deliberately with 'git push origin %s'.\n" "$tag"
