#!/usr/bin/env bash
# Prove the pi wrapper refuses a secret name that is not a variable name before
# it expands it, and that it injects the right role's key: a dispatched
# crewmate launch (--model) gets the crew key, any other launch gets the first
# mate key.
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
firstmate_key_file="$home/.config/agentic-dev-env/firstmate-model-key-secret"
crew_key_file="$home/.config/agentic-dev-env/crew-model-key-secret"
mkdir -p "$stub_bin" "$home/.config/agentic-dev-env"

fail() {
  printf 'pi-key-name.test: %s\n' "$*" >&2
  exit 1
}

# The real harness records that it ran and the keys it saw.
cat >"$stub_bin/pi" <<EOF2
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$work/ran"
printf '%s' "\${FIRSTMATE_API_KEY:-}" >"$work/injected-firstmate"
printf '%s' "\${CREW_API_KEY:-}" >"$work/injected-crew"
EOF2
chmod +x "$stub_bin/pi"

# A stand-in for `av inject`: it records the request, then behaves like a
# successful injection by exporting the named variable and running the command.
cat >"$stub_bin/av" <<EOF2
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
EOF2
chmod +x "$stub_bin/av"

reset() {
  rm -f "$work/ran" "$work/av-called" "$work/injected-firstmate" "$work/injected-crew"
  printf 'FIRSTMATE_API_KEY\n' >"$firstmate_key_file"
  printf 'CREW_API_KEY\n' >"$crew_key_file"
}

# A launch through the wrapper as the operator's shell would run it.
launch() {
  HOME="$home" PATH="$stub_bin:$PATH" "$wrapper" "$@"
}

refuses() {
  local description=$1 file=$2
  shift 2
  [[ $status -eq 2 ]] || fail "$description: expected exit 2, got $status: $output"
  [[ "$output" == *"not a valid environment variable name"* ]] ||
    fail "$description: the refusal does not name the problem: $output"
  [[ "$output" == *"$file"* ]] ||
    fail "$description: the refusal does not name the key file: $output"
  [[ ! -e $work/ran ]] || fail "$description: the harness ran anyway"
  [[ ! -e $work/av-called ]] || fail "$description: av was asked to inject"
}

# (a) A name carrying a command substitution. Bash would evaluate it through the
# indirect expansion, so the marker existing at all is the bug. The literal is
# the point. Both files are validated before either is expanded.
reset
# shellcheck disable=SC2016
printf 'a[$(touch %s)]\n' "$work/expanded" >"$firstmate_key_file"
if output=$(launch "prompt text" 2>&1); then status=0; else status=$?; fi
refuses "a malformed first mate name carrying a command substitution" "$firstmate_key_file"
[[ ! -e "$work/expanded" ]] || fail "the malformed name was expanded"

# A name that is not a variable name but carries no substitution is refused the
# same way, so the class boundary is pinned rather than the one payload.
reset
printf '9KEY\n' >"$crew_key_file"
if output=$(launch --model crew/model hello 2>&1); then status=0; else status=$?; fi
refuses "a malformed crew name that starts with a digit" "$crew_key_file"

# (b) A bare launch runs the settings.json default - the first mate's model -
# so it goes through av inject with the first mate key.
reset
if output=$(launch hello world 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a bare launch failed: $output"
[[ -e "$work/av-called" ]] || fail "a bare launch did not go through av inject"
expected="inject +FIRSTMATE_API_KEY -- $wrapper hello world"
[[ "$(cat "$work/av-called")" == "$expected" ]] ||
  fail "a bare launch called av as '$(cat "$work/av-called")', not '$expected'"
[[ -e "$work/ran" ]] || fail "a bare launch: the harness did not run"
[[ "$(cat "$work/ran")" == "hello world" ]] || fail "the harness saw '$(cat "$work/ran")'"
[[ "$(cat "$work/injected-firstmate")" == "injected-value" ]] ||
  fail "a bare launch saw first mate key '$(cat "$work/injected-firstmate")'"
[[ -z "$(cat "$work/injected-crew")" ]] ||
  fail "a bare launch also received the crew key"

# (c) A dispatched crewmate launch names its model, so it gets the crew key -
# and only the crew key, even in --model=<value> form.
reset
if output=$(launch --model=crew/model hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a crewmate launch failed: $output"
expected="inject +CREW_API_KEY -- $wrapper --model=crew/model hello"
[[ "$(cat "$work/av-called")" == "$expected" ]] ||
  fail "a crewmate launch called av as '$(cat "$work/av-called")', not '$expected'"
[[ "$(cat "$work/injected-crew")" == "injected-value" ]] ||
  fail "a crewmate launch saw crew key '$(cat "$work/injected-crew")'"
[[ -z "$(cat "$work/injected-firstmate")" ]] ||
  fail "a crewmate launch also received the first mate key"

# A prompt that merely mentions --model is one argument, not the flag: the
# launch shape, not prompt text, picks the role.
reset
if output=$(launch "please pass --model to the other tool" 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a prompt mentioning --model failed: $output"
[[ "$(cat "$work/av-called")" == "inject +FIRSTMATE_API_KEY -- $wrapper please pass --model to the other tool" ]] ||
  fail "a prompt mentioning --model called av as '$(cat "$work/av-called")'"

# (d) A key already in the environment passes straight through, as before: the
# `mate` launch arrives with the first mate key already injected.
reset
if output=$(FIRSTMATE_API_KEY=already-set launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "an injected first mate key failed: $output"
[[ ! -e "$work/av-called" ]] || fail "an already-set key was injected again"
[[ "$(cat "$work/injected-firstmate")" == "already-set" ]] ||
  fail "the harness saw key '$(cat "$work/injected-firstmate")'"

reset
if output=$(CREW_API_KEY=already-set launch --model crew/model hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "an injected crew key failed: $output"
[[ ! -e "$work/av-called" ]] || fail "an already-set crew key was injected again"

# A lowercase name works today and still works: the accepted class is every
# POSIX variable name, not only the uppercase names the vault uses.
reset
printf 'firstmate_key\n' >"$firstmate_key_file"
if output=$(launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "a lowercase name failed: $output"
[[ -e "$work/ran" ]] || fail "a lowercase name did not reach the harness"

# An empty name means "no secret configured" and passes through, never becoming
# a variable reference.
reset
printf '\n' >"$firstmate_key_file"
if output=$(launch hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "an empty name failed: $output"
[[ -e "$work/ran" ]] || fail "an empty name did not reach the harness"
[[ ! -e "$work/av-called" ]] || fail "an empty name was injected"

# Missing key files pass through too.
reset
rm -f "$firstmate_key_file" "$crew_key_file"
if output=$(launch --model crew/model hello 2>&1); then status=0; else status=$?; fi
[[ $status -eq 0 ]] || fail "missing key files failed: $output"
[[ -e "$work/ran" ]] || fail "missing key files did not reach the harness"
[[ ! -e "$work/av-called" ]] || fail "missing key files were injected"

printf 'pi-key-name.test: ok\n'
