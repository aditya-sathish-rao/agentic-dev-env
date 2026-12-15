#!/usr/bin/env bash
# Prove tag-known-good's contract: it runs the mini's health check and the full
# gate, or records the outcomes a caller supplies, and it creates one annotated
# tag on HEAD only when both exited 0. A tag it creates names the machine and the
# date, and its message carries the commit, the host and both exit statuses.
#
# The two checks are stubbed: `nix` on PATH answers the exit code a case wrote,
# so no build, no network, no machine state and no passing mini is needed. The
# tag is read back with git from a scratch repository, so the assertions are what
# an operator sees and what `git tag -n` carries, never how the script decides.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
script="$root/scripts/tag-known-good.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The scratch repository has its own identity and no global git configuration, so
# a machine with commit or tag signing configured runs this the same way.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

repo="$work/repo"
stub_bin="$work/bin"
state="$work/state"
mkdir -p "$stub_bin" "$state"

status=0
output=''

fail() {
  printf 'tag-known-good.test: %s\n' "$*" >&2
  exit 1
}

# --- the scratch repository --------------------------------------------------

git init -q "$repo"
git -C "$repo" config user.name 'tag-known-good.test'
git -C "$repo" config user.email 'tag-known-good.test@example.invalid'
git -C "$repo" config commit.gpgsign false
git -C "$repo" config tag.gpgsign false
printf 'one\n' >"$repo/file"
git -C "$repo" add file
git -C "$repo" commit -qm 'first'
first=$(git -C "$repo" rev-parse HEAD)
printf 'two\n' >>"$repo/file"
git -C "$repo" commit -qam 'second'
second=$(git -C "$repo" rev-parse HEAD)

# --- the stub for the two checks ---------------------------------------------

# The one contract this stub keeps is the invocation the script must use:
# `nix run .#<app> [-- ...]` names the app in its second word, so a script that
# stopped running the documented commands fails here. The exit code comes from a
# state file, which is how a case says "the gate failed".
cat >"$stub_bin/nix" <<EOF
#!/usr/bin/env bash
app=\${2#.#}
printf '%s\n' "\$*" >>"$state/invocations"
if [[ -f "$state/\$app.exit" ]]; then
  exit "\$(cat "$state/\$app.exit")"
fi
exit 0
EOF
chmod +x "$stub_bin/nix"

# --- running and asserting ---------------------------------------------------

# Every case starts from the same two-commit repository with no tags and no stub
# state, and changes one thing, so a passing case means the contract held for
# that one change.
reset() {
  git -C "$repo" reset -q --hard "$second"
  local tag
  for tag in $(git -C "$repo" tag -l); do
    git -C "$repo" tag -d "$tag" >/dev/null
  done
  rm -rf "$state"
  mkdir -p "$state"
}

run_env() { # env assignments... -- script arguments...
  # The host environment may name a machine, so every case starts without one and
  # only the case that proves the environment rule sets it back.
  local -a envs=(-u AGENTIC_DEV_ENV_HOST) args=()
  while [[ $# -gt 0 && $1 != -- ]]; do
    envs+=("$1")
    shift
  done
  [[ $# -gt 0 ]] && shift
  args=("$@")
  output=$(
    cd "$repo" || exit 1
    env "${envs[@]}" PATH="$stub_bin:$PATH" "$script" ${args[@]+"${args[@]}"} 2>&1
  ) && status=0 || status=$?
}

run() { # script arguments...
  run_env -- "$@"
}

# The script reports a repository it cannot run in with a usage exit, and that
# path is driven from a directory that is not a checkout at all.
run_outside_repo() {
  output=$(cd "$work" && PATH="$stub_bin:$PATH" "$script" 2>&1) && status=0 || status=$?
}

assert_status() { # expected description
  [[ "$status" -eq "$1" ]] || fail "$2: expected exit $1, got $status: $output"
}

assert_reason() { # substring description
  printf '%s\n' "$output" | grep -Fq -- "$1" ||
    fail "$2: no line containing '$1': $output"
}

tag_for() { # host
  printf 'known-good-%s-%s\n' "$1" "$(date +%Y%m%d)"
}

tag_exists() { # tag
  git -C "$repo" rev-parse --verify --quiet "refs/tags/$1" >/dev/null
}

tag_type() { # tag
  git -C "$repo" cat-file -t "refs/tags/$1"
}

tag_commit() { # tag
  git -C "$repo" rev-parse "$1^{commit}"
}

tag_message() { # tag
  git -C "$repo" tag -l --format='%(contents)' "$1"
}

tag_count() {
  git -C "$repo" tag -l | wc -l | tr -d ' '
}

assert_message() { # tag needle description
  [[ "$(tag_message "$1")" == *"$2"* ]] ||
    fail "$3: the tag message does not name '$2': $(tag_message "$1")"
}

assert_no_tag() { # description
  [[ "$(tag_count)" -eq 0 ]] || fail "$1: created $(git -C "$repo" tag -l | tr '\n' ' '): $output"
}

assert_no_check() { # description
  [[ ! -f "$state/invocations" ]] || fail "$1: ran a check: $(cat "$state/invocations")"
}

assert_checks_ran() { # description
  local got
  got=$(cat "$state/invocations" 2>/dev/null || true)
  [[ "$got" == "$(printf 'run .#verify-mini\nrun .#check -- --all')" ]] ||
    fail "$1: expected both commands in order, got: $got"
}

# --- the tag it creates ------------------------------------------------------

# Both outcomes supplied: the tag is created, is annotated, names the host and
# the date, and carries the commit and both statuses as supplied rather than as
# this script's own run.
reset
run --mini --verify-mini-status 0 --check-status 0
tag=$(tag_for mini)
assert_status 0 'both outcomes supplied'
tag_exists "$tag" || fail 'both outcomes supplied: no tag named '"$tag"': '"$output"
[[ "$(tag_type "$tag")" == tag ]] ||
  fail 'both outcomes supplied: the tag is not annotated, it is a '"$(tag_type "$tag")"
[[ "$(tag_commit "$tag")" == "$second" ]] ||
  fail 'both outcomes supplied: the tag does not name HEAD: '"$(tag_commit "$tag")"
assert_message "$tag" "commit: $second" 'both outcomes supplied'
assert_message "$tag" 'host: mini' 'both outcomes supplied'
assert_message "$tag" "known-good: mini verified on $(date +%Y-%m-%d)" 'both outcomes supplied'
assert_message "$tag" 'nix run .#verify-mini: exit 0 (supplied with --verify-mini-status, not re-run)' \
  'both outcomes supplied'
assert_message "$tag" 'nix run .#check -- --all: exit 0 (supplied with --check-status, not re-run)' \
  'both outcomes supplied'
assert_no_check 'both outcomes supplied'
assert_reason "$tag -> " 'both outcomes supplied'

# The two commands are the ones the script runs itself, health check first, and
# a passing run records them as its own.
reset
run --mini
assert_status 0 'both checks run'
assert_checks_ran 'both checks run'
tag=$(tag_for mini)
tag_exists "$tag" || fail 'both checks run: no tag: '"$output"
assert_message "$tag" 'nix run .#verify-mini: exit 0 (ran now)' 'both checks run'
assert_message "$tag" 'nix run .#check -- --all: exit 0 (ran now)' 'both checks run'

# The host is the configuration name, and the default is primary like the
# rebuild's, so the tag on this Mac says primary.
reset
run --verify-mini-status 0 --check-status 0
assert_status 0 'the default host'
tag_exists "$(tag_for primary)" || fail 'the default host: no primary tag: '"$output"

# --- the refusals ------------------------------------------------------------

# The health check failing refuses the tag, reports its status, and does not
# start the minutes-long gate whose outcome cannot change the verdict.
reset
printf '1\n' >"$state/verify-mini.exit"
run --mini
assert_status 1 'a failed health check'
assert_no_tag 'a failed health check'
assert_reason 'refusing to tag' 'a failed health check'
assert_reason 'nix run .#verify-mini: exit 1 (ran now)' 'a failed health check'
assert_reason 'nix run .#check -- --all: not run, because verify-mini failed first' \
  'a failed health check'
[[ "$(cat "$state/invocations")" == 'run .#verify-mini' ]] ||
  fail 'a failed health check: the gate started anyway: '"$(cat "$state/invocations")"

# The gate failing after the health check passed is also a refusal, and this time
# the run reports both statuses.
reset
printf '1\n' >"$state/check.exit"
run --mini
assert_status 1 'a failed gate'
assert_no_tag 'a failed gate'
assert_checks_ran 'a failed gate'
assert_reason 'nix run .#verify-mini: exit 0 (ran now)' 'a failed gate'
assert_reason 'nix run .#check -- --all: exit 1 (ran now)' 'a failed gate'

# Supplied outcomes are evidence, not a way past the refusal: either status being
# non-zero refuses the tag and neither command is run.
reset
run --mini --verify-mini-status 0 --check-status 1
assert_status 1 'a supplied failed gate'
assert_no_tag 'a supplied failed gate'
assert_no_check 'a supplied failed gate'
assert_reason 'nix run .#check -- --all: exit 1 (supplied with --check-status, not re-run)' \
  'a supplied failed gate'

reset
run --mini --verify-mini-status 1 --check-status 0
assert_status 1 'a supplied failed health check'
assert_no_tag 'a supplied failed health check'
assert_no_check 'a supplied failed health check'

# The checks run on the working tree while the tag names a commit, so a modified
# tracked file is refused before either check starts.
reset
printf 'three\n' >>"$repo/file"
run --mini
assert_status 1 'a modified tracked file'
assert_no_tag 'a modified tracked file'
assert_no_check 'a modified tracked file'
assert_reason 'has modified tracked files' 'a modified tracked file'

# An untracked file changes no commit, so it does not refuse a run; the rebuild
# ignores untracked files for the same reason.
reset
printf 'scratch\n' >"$repo/untracked"
run --verify-mini-status 0 --check-status 0
assert_status 0 'an untracked file'
rm -f "$repo/untracked"

# A same-day tag on HEAD is already the outcome, so a second run records nothing
# new and does not re-run the checks.
reset
run --mini --verify-mini-status 0 --check-status 0
assert_status 0 'the first run'
rm -f "$state/invocations"
run --mini --verify-mini-status 0 --check-status 0
assert_status 0 'the same tag again'
[[ "$(tag_count)" -eq 1 ]] || fail 'the same tag again: expected one tag, got '"$(tag_count)"
assert_no_check 'the same tag again'
assert_reason 'already names HEAD' 'the same tag again'

# A tag for the same date on another commit is evidence about a different commit,
# so it is refused rather than replaced.
reset
git -C "$repo" checkout -q --detach "$first"
run --mini --verify-mini-status 0 --check-status 0
assert_status 0 'a tag on the first commit'
tag=$(tag_for mini)
[[ "$(tag_commit "$tag")" == "$first" ]] || fail 'a tag on the first commit: wrong commit'
git -C "$repo" checkout -q --detach "$second"
run --mini --verify-mini-status 0 --check-status 0
assert_status 1 'the same date on another commit'
assert_reason 'already names' 'the same date on another commit'
[[ "$(tag_commit "$tag")" == "$first" ]] ||
  fail 'the same date on another commit: the tag was replaced, now '"$(tag_commit "$tag")"

# --- the host rule and the command itself ------------------------------------

# The host is a configuration name from flake.nix, and the rule is the shared one:
# a flag that disagrees with AGENTIC_DEV_ENV_HOST is refused, not resolved by
# precedence. The environment alone still names the machine.
reset
run_env AGENTIC_DEV_ENV_HOST=mini -- --primary
assert_status 1 'a conflicting host'
assert_reason 'conflicts with AGENTIC_DEV_ENV_HOST=mini' 'a conflicting host'
assert_no_tag 'a conflicting host'

reset
run_env AGENTIC_DEV_ENV_HOST=mini -- --verify-mini-status 0 --check-status 0
assert_status 0 'a host from the environment'
tag_exists "$(tag_for mini)" || fail 'a host from the environment: no mini tag: '"$output"

run --help
assert_status 0 '--help'
assert_reason 'usage: tag-known-good.sh' '--help'

run --bogus
assert_status 2 'an unknown argument'
assert_reason 'unknown argument: --bogus' 'an unknown argument'

run --mini --verify-mini-status 0
assert_status 2 'one evidence flag without the other'
assert_reason 'supplied together or not at all' 'one evidence flag without the other'

run --mini --check-status maybe
assert_status 2 'an evidence value that is not an exit code'
assert_reason 'needs an exit code' 'an evidence value that is not an exit code'

run_outside_repo
assert_status 2 'a directory that is not a checkout'
assert_reason 'not inside a git checkout' 'a directory that is not a checkout'
