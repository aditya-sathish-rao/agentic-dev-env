#!/usr/bin/env bash
# Prove the rules ./rebuild.sh enforces. The rules live in
# scripts/lib/rebuild-lib.sh and are called directly here, so this needs no
# build, no root, no network and no real personal.nix: every git remote is a
# scratch bare repository under a temporary directory and every nix call is a
# stub on that same temporary directory. The stub reads the expression the guard
# composes, never the real loader, so the placeholder answers are the test's.
#
# Each rule is called in a command substitution, because a refusal exits. That
# also keeps HOST and ALLOW_DIRTY, which the flag functions report through, from
# leaking between cases.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
# shellcheck source=/dev/null
source "$root/scripts/lib/rebuild-lib.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

status=0
output=''

fail() {
  printf 'rebuild.test: %s\n' "$*" >&2
  exit 1
}

refusal() { # description needle...
  local description=$1 needle
  shift
  [[ $status -ne 0 ]] || fail "$description: expected a refusal, got success: $output"
  for needle in "$@"; do
    [[ "$output" == *"$needle"* ]] || fail "$description: refusal does not name '$needle': $output"
  done
}

acceptance() { # description
  local description=$1
  [[ $status -eq 0 ]] || fail "$description: expected success, got $status: $output"
}

# Run one rule in a subshell: a refusal exits, and the subshell keeps that exit
# from ending this run.
run() { # command...
  output=$("$@" 2>&1) && status=0 || status=$?
}

# -- flag parsing and the host conflict rule ---------------------------------

# The resolved host and the dirty-tree switch are printed by the subshell, so a
# passing case asserts the values the script would go on to use.
run_flags() { # args, with no host in the environment
  output=$(
    exec 2>&1
    unset AGENTIC_DEV_ENV_HOST
    HOST=""
    ALLOW_DIRTY=0
    parse_flags "$@"
    apply_host_env
    printf 'host=%s allow=%s\n' "$HOST" "$ALLOW_DIRTY"
  ) && status=0 || status=$?
}

run_flags_env() { # env_host args
  local env_host=$1
  shift
  output=$(
    exec 2>&1
    export AGENTIC_DEV_ENV_HOST="$env_host"
    HOST=""
    ALLOW_DIRTY=0
    parse_flags "$@"
    apply_host_env
    printf 'host=%s allow=%s\n' "$HOST" "$ALLOW_DIRTY"
  ) && status=0 || status=$?
}

run_flags
acceptance "no flag defaults to primary"
[[ "$output" == "host=primary allow=0" ]] || fail "no flag resolved '$output'"

run_flags --mini
acceptance "--mini"
[[ "$output" == "host=mini allow=0" ]] || fail "--mini resolved '$output'"

run_flags --primary
acceptance "--primary"
[[ "$output" == "host=primary allow=0" ]] || fail "--primary resolved '$output'"

run_flags --allow-dirty --mini
acceptance "--allow-dirty with --mini parses"
[[ "$output" == "host=mini allow=1" ]] || fail "--allow-dirty resolved '$output'"

# Two host flags is not a conflict: the loop is the precedence, and the last one
# wins. Pinning it here keeps that from changing silently.
run_flags --primary --mini
acceptance "two host flags"
[[ "$output" == "host=mini allow=0" ]] || fail "two host flags resolved '$output'"

run_flags --bogus
refusal "an unknown option" "unknown option" "usage: ./rebuild.sh" "--bogus"
[[ $status -eq 2 ]] || fail "an unknown option exited $status, not 2"

run_flags -h
acceptance "-h"
[[ "$output" == *"usage: ./rebuild.sh"* ]] || fail "-h did not print usage: $output"

run_flags --help
acceptance "--help"
[[ "$output" == *"usage: ./rebuild.sh"* ]] || fail "--help did not print usage: $output"

run_flags_env mini --primary
refusal "a flag that disagrees with AGENTIC_DEV_ENV_HOST" \
  "--primary conflicts with AGENTIC_DEV_ENV_HOST=mini"
[[ $status -eq 1 ]] || fail "the host conflict exited $status, not 1"

run_flags_env desktop --primary
refusal "a flag that disagrees with an invalid AGENTIC_DEV_ENV_HOST" \
  "--primary conflicts with AGENTIC_DEV_ENV_HOST=desktop"

run_flags_env mini
acceptance "AGENTIC_DEV_ENV_HOST alone"
[[ "$output" == "host=mini allow=0" ]] || fail "the environment resolved '$output'"

run_flags_env mini --mini
acceptance "a flag that agrees with AGENTIC_DEV_ENV_HOST"
[[ "$output" == "host=mini allow=0" ]] || fail "matching flag and environment resolved '$output'"

run_flags_env desktop
refusal "an AGENTIC_DEV_ENV_HOST that is not a configuration" \
  "must be primary or mini" "desktop"
[[ $status -eq 1 ]] || fail "an invalid host exited $status, not 1"

run_flags_env ''
acceptance "an empty AGENTIC_DEV_ENV_HOST"
[[ "$output" == "host=primary allow=0" ]] || fail "an empty environment resolved '$output'"

# -- the reviewed-checkout guard --------------------------------------------
# A scratch bare repository is the origin, so the guard's fetch and its
# origin/main comparison are the real commands with no network involved.

origin="$work/origin.git"
repo="$work/repo"
git init -q --bare "$origin"
git -C "$origin" symbolic-ref HEAD refs/heads/main
git clone -q "$origin" "$repo" 2>/dev/null
git -C "$repo" config user.email rebuild-test@example.invalid
git -C "$repo" config user.name rebuild-test
git -C "$repo" config commit.gpgsign false
printf '# tracked\n' >"$repo/tracked.nix"
git -C "$repo" add tracked.nix
git -C "$repo" commit -q -m one
git -C "$repo" push -q origin main

# An untracked file is not part of a build's identity, so the rule must ignore
# it: the guard checks tracked modifications only, by design.
printf '# untracked\n' >"$repo/untracked.nix"

run require_reviewed_checkout "$repo" primary 0
acceptance "a clean primary checkout with an untracked file"

printf 'dirty\n' >>"$repo/tracked.nix"

run require_reviewed_checkout "$repo" primary 0
refusal "modified tracked files on the primary Mac" \
  "modified tracked files" "$repo" "--allow-dirty"

run require_reviewed_checkout "$repo" primary 1
acceptance "--allow-dirty on a dirty primary checkout"

run require_reviewed_checkout "$repo" mini 1
refusal "--allow-dirty on a host target" \
  "--allow-dirty is valid on the primary Mac only"
[[ $status -eq 1 ]] || fail "--allow-dirty on a host target exited $status, not 1"

run require_reviewed_checkout "$repo" mini 0
refusal "modified tracked files on a host target" "modified tracked files"

git -C "$repo" checkout -q -- tracked.nix

run require_reviewed_checkout "$repo" mini 0
acceptance "a clean host-target checkout that is origin/main"

# The primary Mac checks the tree but not HEAD, because local main runs ahead of
# origin/main between pushes. The same commit is refused on a host target.
printf 'ahead\n' >>"$repo/tracked.nix"
git -C "$repo" commit -q -am two

run require_reviewed_checkout "$repo" primary 0
acceptance "a primary checkout ahead of origin/main"

run require_reviewed_checkout "$repo" mini 0
refusal "a host-target checkout ahead of origin/main" \
  "is not origin/main" "push it and have it reviewed first"

git -C "$repo" reset -q --hard origin/main

# A fetch that cannot answer is a refusal, never an assumed match.
git -C "$repo" remote set-url origin "$work/absent.git"
run require_reviewed_checkout "$repo" mini 0
refusal "a fetch that fails" "cannot fetch origin/main"
git -C "$repo" remote set-url origin "$origin"

# -- the firstmate pin ------------------------------------------------------

fork="$work/fork.git"
seed="$work/seed"
git init -q --bare "$fork"
git -C "$fork" symbolic-ref HEAD refs/heads/main
git clone -q "$fork" "$seed" 2>/dev/null
git -C "$seed" config user.email rebuild-test@example.invalid
git -C "$seed" config user.name rebuild-test
git -C "$seed" config commit.gpgsign false
printf 'one\n' >"$seed/file.txt"
git -C "$seed" add file.txt
git -C "$seed" commit -q -m one
first=$(git -C "$seed" rev-parse HEAD)
git -C "$seed" push -q origin main
printf 'two\n' >>"$seed/file.txt"
git -C "$seed" commit -q -am two
second=$(git -C "$seed" rev-parse HEAD)
git -C "$seed" push -q origin main
# A commit that exists in the fork but not on its default branch: exactly the pin
# the guard has to refuse, because it would leave the clone unable to fast-forward.
git -C "$seed" checkout -q -b side
printf 'side\n' >>"$seed/file.txt"
git -C "$seed" commit -q -am side
side_commit=$(git -C "$seed" rev-parse HEAD)
git -C "$seed" push -q origin side
git -C "$seed" checkout -q main

upstream="$work/upstream.git"

target="$work/firstmate"
run ensure_firstmate_checkout "$target" "$fork" "$upstream" "$first"
acceptance "a fresh clone pinned to a commit on the default branch"
[[ -d "$target/.git" ]] || fail "a fresh clone left no git checkout"
[[ "$(git -C "$target" rev-parse HEAD)" == "$first" ]] ||
  fail "a fresh clone sits at $(git -C "$target" rev-parse HEAD), not $first"

# The pin is an ancestor of the default branch's tip, not the tip itself, which
# is the case a strict equality check would wrongly refuse.
[[ "$first" != "$second" ]] || fail "the scratch fork did not grow a second commit"

run ensure_firstmate_checkout "$target" "$fork" "$upstream" "$first"
acceptance "an existing checkout at the pin"

run report_firstmate_head "$target" "$first"
acceptance "reporting a checkout at the pin"
[[ "$output" == *"HEAD == expected $first"* ]] || fail "at the pin it reported: $output"

run report_firstmate_head "$target" "$second"
acceptance "reporting a checkout off the pin"
[[ "$output" == *"differs from expected"* ]] || fail "off the pin it reported: $output"

run ensure_firstmate_checkout "$work/pinned-side" "$fork" "$upstream" "$side_commit"
refusal "a pin that is not on the default branch" \
  "$side_commit" "is not on origin/main" "expected-commit"
# The refusal lands before the reset, so the clone is left at the fork's tip.
[[ "$(git -C "$work/pinned-side" rev-parse HEAD)" == "$second" ]] ||
  fail "a refused pin still moved the clone off the default branch"
[[ "$(git -C "$work/pinned-side" rev-parse HEAD)" != "$side_commit" ]] ||
  fail "a refused pin reset the clone to the off-branch commit"

# A real file in the directory means a human owns it: a stub of links is safe to
# move aside, anything else is refused.
owned="$work/firstmate-owned"
mkdir -p "$owned"
printf 'keep me\n' >"$owned/keep.txt"
run ensure_firstmate_checkout "$owned" "$fork" "$upstream" "$first"
refusal "a non-git directory holding a real file" \
  "is not a git checkout" "$owned/keep.txt" "move it aside first"
[[ -f "$owned/keep.txt" ]] || fail "a refused directory was moved aside anyway"

stub="$work/firstmate-stub"
mkdir -p "$stub"
ln -s "$work/origin.git" "$stub/config"
run ensure_firstmate_checkout "$stub" "$fork" "$upstream" "$first"
acceptance "a stub of links replaced by a fresh clone"
[[ "$(git -C "$stub" rev-parse HEAD)" == "$first" ]] ||
  fail "the stub was not replaced by a checkout at the pin"
[[ -z "$(find "$work" -maxdepth 1 -name '*.hm-stub.*' -print -quit)" ]] ||
  fail "the stub backup survived a clean clone"

# -- the placeholder guard --------------------------------------------------
# A scratch copy of the loader's inputs, and a nix that answers with whatever the
# current case wrote: the guard's expression and its branches are exercised, the
# real personal.nix and the flake are not.

scratch="$work/scratch-repo"
mkdir -p "$scratch/nix"
cp "$root/nix/personal.nix" "$scratch/nix/personal.nix"
cp "$root/personal.nix.example" "$scratch/personal.nix.example"
cp "$root/personal.nix.example" "$scratch/personal.nix"

stub_bin="$work/bin"
stub_nix="$stub_bin/nix"
mkdir -p "$stub_bin"
cat >"$stub_nix" <<'EOF'
#!/usr/bin/env bash
# The rebuild's nix, stubbed: record the expression, then answer with the
# placeholders the test wrote, or fail when the test asked for that.
printf '%s\n' "$*" >>"$STUB_NIX_LOG"
if [[ ${STUB_NIX_FAIL:-0} == 1 ]]; then
  echo 'error: stub nix cannot evaluate personal.nix' >&2
  exit 1
fi
case "$*" in
  *._placeholders*)
    if [[ -f "$STUB_NIX_PLACEHOLDERS" ]]; then
      cat "$STUB_NIX_PLACEHOLDERS"
    fi
    ;;
esac
EOF
chmod +x "$stub_nix"

export STUB_NIX_LOG="$work/nix-calls"
export STUB_NIX_PLACEHOLDERS="$work/placeholders"
personal_file="$scratch/personal.nix"

run_personal() { # dir host, with the escape hatch unset
  local dir=$1 host=$2
  output=$(
    exec 2>&1
    unset AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS
    require_complete_personal "$dir" "$stub_nix" "$host" 2>&1
  ) && status=0 || status=$?
}

# The same rule with the caller's environment untouched, so the escape hatch is
# the one the caller set.
run_personal_allowed() { # dir host
  output=$(require_complete_personal "$1" "$stub_nix" "$2" 2>&1) && status=0 || status=$?
}

# A complete file: the loader reports no placeholders, and the guard must have
# asked it before passing, or this case would prove nothing.
: >"$STUB_NIX_LOG"
rm -f "$STUB_NIX_PLACEHOLDERS"
AGENTIC_DEV_ENV_PERSONAL="$personal_file" run_personal "$scratch" mini
acceptance "a personal.nix with no placeholders"
[[ -s "$STUB_NIX_LOG" ]] || fail "the guard passed without asking the loader"
[[ $(wc -l <"$STUB_NIX_LOG") -eq 1 ]] ||
  fail "the guard asked the loader $(wc -l <"$STUB_NIX_LOG") times, not once"
[[ "$(cat "$STUB_NIX_LOG")" == *"$scratch/nix/personal.nix"* ]] ||
  fail "the guard read '$(cat "$STUB_NIX_LOG")', not the scratch loader"
[[ "$(cat "$STUB_NIX_LOG")" == *'host = "mini"'* ]] ||
  fail "the guard did not pass the host to the loader: $(cat "$STUB_NIX_LOG")"

printf 'personal.firstmateModel.provider\npersonal.crewModel.name\n' >"$STUB_NIX_PLACEHOLDERS"
: >"$STUB_NIX_LOG"
AGENTIC_DEV_ENV_PERSONAL="$personal_file" run_personal "$scratch" primary
refusal "a personal.nix with placeholders" \
  "still holds generic defaults" "personal.firstmateModel.provider" "personal.crewModel.name" \
  "$personal_file" "personal.primary.nix overlay" "$scratch/personal.nix.example"
[[ -f "$scratch/personal.nix.example" ]] ||
  fail "the refusal names a shape file that does not exist"
[[ "$(cat "$STUB_NIX_LOG")" == *'host = "primary"'* ]] ||
  fail "the placeholder check did not pass the host: $(cat "$STUB_NIX_LOG")"

# A loader that cannot be read is a refusal of its own: an empty answer would
# otherwise read as a complete file.
STUB_NIX_FAIL=1 AGENTIC_DEV_ENV_PERSONAL="$personal_file" run_personal "$scratch" primary
refusal "a loader that cannot be read" \
  "cannot read" "$personal_file" "stub nix cannot evaluate"

# The escape hatch is for a caller that evaluates the generic defaults on
# purpose, so it must skip the loader entirely.
: >"$STUB_NIX_LOG"
AGENTIC_DEV_ENV_ALLOW_PLACEHOLDERS=1 AGENTIC_DEV_ENV_PERSONAL="$personal_file" \
  run_personal_allowed "$scratch" primary
acceptance "the placeholder escape hatch"
[[ ! -s "$STUB_NIX_LOG" ]] ||
  fail "the escape hatch still asked the loader: $(cat "$STUB_NIX_LOG")"

printf 'rebuild.test: ok\n'
