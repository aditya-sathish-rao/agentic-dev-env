#!/usr/bin/env bash
# Prove the pi wrapper refuses a secret name that is not a variable name before
# it expands it, and that every name the wrapper accepts today still works.
#
# The wrapper is driven through its real entry point with a stub harness and a
# stub `av` on PATH, so the assertions are about what a launch observes: the
# exit status, whether the harness ran, and what av was asked to inject.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
wrapper="$root/home/.local/bin/pi"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

stub_bin="$work/bin"
home="$work/home"
key_file="$home/.config/agentic-dev-env/model-key-secret"
mkdir -p "$stub_bin" "$home/.config/agentic-dev-env"

fail() {
  printf 'pi-key-name.test: %s\n' "$*" >&2
  exit 1
}

# The real harness records that it ran and the key it saw.
cat >"$stub_bin/pi" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$work/ran"
printf '%s' "\${MODEL_API_KEY:-}" >"$work/injected"
EOF
chmod +x "$stub_bin/pi"

# A stand-in for `av inject`: it records the request, then behaves like a
# successful injection by exporting the named variable and running the command.
cat >"$stub_bin/av" <<EOF
#!/usr/bin/env bash
# A second call means the wrapper did not see the injected variable, which is
# the loop an unvalidated malformed name produces; fail instead of looping.
[[ ! -e "$work/av-called" ]] || {
  echo 'av: called twice' >&2
  exit 65
}
printf '%s\n' "\$*" >"$work/av-called"
[[ \${1:-} == inject ]] || exit 64
shift
name=\${1#+}
shift
[[ \${1:-} == -- ]] && shift
export "\${name}=injected-value"
exec "\$@"
EOF
chmod +x "$stub_bin/av"

reset() {
  rm -f "$work/ran" "$work/av-called" "$work/injected"
}

# A launch through the wrapper as the operator's shell would run it.
launch() {
  HOME="$home" PATH="$stub_bin:$PATH" "$wrapper" "$@"
}

refuses() {
  local description=$1
  shift
  [[ $status -eq 2 ]] || fail "$description: expected exit 2, got $status: $output"
  [[ "$output" == *"not a valid environment variable name"* ]] ||
    fail "$description: the refusal does not name the problem: $output"
  [[ "$output" == *"$key_file"* ]] ||
    fail "$description: the refusal does not name the key file: $output"
  [[ ! -e $work/ran ]] || fail "$description: the harness ran anyway"
  [[ ! -e $work/av-called ]] || fail "$description: av was asked to inject"
}

# (a) A name carrying a command substitution. Bash would evaluate it through
# `${!key}`, so the marker existing at all is the bug. The literal is the point.
# shellcheck disable=SC2016
printf 'a[$(touch %s)]\n' "$work/expanded" >"$key_file"
reset
if output=$(launch "prompt text" 2>&1); then status=0; else status=$?; fi
refuses "a name carrying a command substitution"
[[ ! -e "$work/expanded" ]] || fail "the malformed name was expanded"

# A name that is not a variable name but carries no substitution is refused the
# same way, so the class boundary is pinned rather than the one payload.
printf '9KEY\n' >"$key_file"
reset
if output=$(launch "prompt text" 2>&1); then status=0; else status=$?; fi
refuses "a name that starts with a digit"

# (b) A well-formed name: the unchanged launch path, through av inject, with the
# harness running under the injected variable.
printf 'MODEL_API_KEY\n' >"$key_file"
reset
if output=$(launch hello world 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a well-formed name failed: $output"
[[ -e "$work/av-called" ]] || fail "a well-formed name did not go through av inject"
expected="inject +MODEL_API_KEY -- $wrapper hello world"
[[ "$(cat "$work/av-called")" == "$expected" ]] ||
  fail "av was called as '$(cat "$work/av-called")', not '$expected'"
[[ -e "$work/ran" ]] || fail "the harness did not run"
[[ "$(cat "$work/ran")" == "hello world" ]] || fail "the harness saw '$(cat "$work/ran")'"
[[ "$(cat "$work/injected")" == "injected-value" ]] ||
  fail "the harness saw key '$(cat "$work/injected")'"

# A lowercase name works today and still works: the accepted class is every
# POSIX variable name, not only the uppercase names the vault uses.
printf 'model_api_key\n' >"$key_file"
reset
if output=$(launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a lowercase name failed: $output"
[[ -e "$work/ran" ]] || fail "a lowercase name did not reach the harness"

# A key already in the environment passes straight through, as before.
printf 'MODEL_API_KEY\n' >"$key_file"
reset
if output=$(MODEL_API_KEY=already-set launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "an injected key failed: $output"
[[ ! -e "$work/av-called" ]] || fail "an already-set key was injected again"
[[ "$(cat "$work/injected")" == "already-set" ]] ||
  fail "the harness saw key '$(cat "$work/injected")'"

# An empty name means "no secret configured" and passes through, never becoming
# a variable reference.
printf '\n' >"$key_file"
reset
if output=$(launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "an empty name failed: $output"
[[ -e "$work/ran" ]] || fail "an empty name did not reach the harness"
[[ ! -e "$work/av-called" ]] || fail "an empty name was injected"

# A missing key file passes through too.
rm -f "$key_file"
reset
if output=$(launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a missing key file failed: $output"
[[ -e "$work/ran" ]] || fail "a missing key file did not reach the harness"
[[ ! -e "$work/av-called" ]] || fail "a missing key file was injected"

printf 'pi-key-name.test: ok\n'
