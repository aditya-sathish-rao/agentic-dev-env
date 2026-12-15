#!/usr/bin/env bash
# Prove the health command's contract: one line per check, PASS or FAIL with a
# reason, SKIP only when the machine cannot answer without privileges, and a
# non-zero exit exactly when something failed.
#
# The script is driven through its real entry point with every machine tool it
# calls replaced by a stub on PATH, and with a temporary HOME and sshd
# configuration. The assertions are about what a reader of the output and the
# caller that reads the exit code observe, never about how the script decides.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
script="$root/scripts/verify-mini.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

stub_bin="$work/bin"
state="$work/state"
home="$work/home"
sshd="$work/ssh"
mkdir -p "$stub_bin" "$state" "$home/Library/Logs/crew-sandbox" "$sshd/sshd_config.d"

status=0
output=''

fail() {
  printf 'verify-mini.test: %s\n' "$*" >&2
  exit 1
}

# --- stubs -------------------------------------------------------------------

cat >"$stub_bin/tailscale" <<EOF
#!/usr/bin/env bash
code=0
[[ -f "$state/tailscale.exit" ]] && code=\$(cat "$state/tailscale.exit")
if [[ \$code -ne 0 ]]; then
  [[ -f "$state/tailscale.stderr" ]] && cat "$state/tailscale.stderr" >&2
  exit "\$code"
fi
[[ -f "$state/tailscale.json" ]] && cat "$state/tailscale.json"
EOF
chmod +x "$stub_bin/tailscale"

cat >"$stub_bin/lsof" <<EOF
#!/usr/bin/env bash
port=''
for arg in "\$@"; do
  case "\$arg" in
    -iTCP:*) port=\${arg#-iTCP:} ;;
  esac
done
[[ -n "\$port" && -f "$state/port.\$port" ]]
EOF
chmod +x "$stub_bin/lsof"

cat >"$stub_bin/launchctl" <<EOF
#!/usr/bin/env bash
label=\${2:-}
if [[ -f "$state/launchctl.\$label" ]]; then
  cat "$state/launchctl.\$label"
  exit 0
fi
printf 'Could not find service %s\n' "\$label" >&2
exit 1
EOF
chmod +x "$stub_bin/launchctl"

cat >"$stub_bin/defaults" <<EOF
#!/usr/bin/env bash
if [[ -f "$state/autoLoginUser" ]]; then
  cat "$state/autoLoginUser"
  exit 0
fi
echo 'The domain/default pair of (com.apple.loginwindow, autoLoginUser) does not exist' >&2
exit 1
EOF
chmod +x "$stub_bin/defaults"

cat >"$stub_bin/dscl" <<EOF
#!/usr/bin/env bash
user=\${3##*/}
[[ -f "$state/account.\$user" ]]
EOF
chmod +x "$stub_bin/dscl"

cat >"$stub_bin/limactl" <<EOF
#!/usr/bin/env bash
if [[ -f "$state/limactl.exit" ]]; then
  exit "\$(cat "$state/limactl.exit")"
fi
[[ -f "$state/limactl.json" ]] && cat "$state/limactl.json"
exit 0
EOF
chmod +x "$stub_bin/limactl"

# --- running and asserting ---------------------------------------------------

run() {
  output=$(PATH="$stub_bin:$PATH" HOME="$home" VERIFY_MINI_SSHD_CONFIG_DIR="$sshd" \
    "$script" 2>&1) && status=0 || status=$?
}

run_args() {
  output=$(PATH="$stub_bin:$PATH" HOME="$home" VERIFY_MINI_SSHD_CONFIG_DIR="$sshd" \
    "$script" "$@" 2>&1) && status=0 || status=$?
}

assert_status() { # expected description
  [[ "$status" -eq "$1" ]] || fail "$2: expected exit $1, got $status: $output"
}

assert_line() { # exact-line description
  printf '%s\n' "$output" | grep -Fxq -- "$1" ||
    fail "$2: no line '$1': $output"
}

assert_reason() { # substring description
  printf '%s\n' "$output" | grep -Fq -- "$1" ||
    fail "$2: no line containing '$1': $output"
}

assert_no_line() { # substring description
  if printf '%s\n' "$output" | grep -Fq -- "$1"; then
    fail "$2: unexpected '$1': $output"
  fi
}

assert_pass_count() { # expected description
  local got
  got=$(printf '%s\n' "$output" | grep -c '^PASS ' || true)
  [[ "$got" -eq "$1" ]] || fail "$2: expected $1 PASS lines, got $got: $output"
}

# A failure a reader cannot act on is a broken line, so every FAIL line names a
# reason beyond its check name.
assert_fail_reasons() { # description
  if printf '%s\n' "$output" | grep -Eq '^(FAIL|SKIP) [^:]+:[[:space:]]*$'; then
    fail "$1: a FAIL or SKIP line has no reason: $output"
  fi
}

# --- the healthy machine -----------------------------------------------------
#
# Every case starts here and removes or changes one thing, so a PASS in the
# healthy case means the check would have caught that one thing going wrong.

healthy() {
  rm -rf "$state"
  mkdir -p "$state" "$home/Library/Logs/crew-sandbox"
  chmod 755 "$home/Library/Logs/crew-sandbox"

  printf '%s\n' '{"BackendState":"Running","HaveNodeKey":true,"AuthURL":""}' \
    >"$state/tailscale.json"

  touch "$state/port.3128" "$state/port.3129" "$state/port.3130"
  printf '820\t0\torg.nixos.crew-sandbox-proxy\n' \
    >"$state/launchctl.org.nixos.crew-sandbox-proxy"
  printf '23764\t0\torg.nixos.crew-sandbox-broker\n' \
    >"$state/launchctl.org.nixos.crew-sandbox-broker"

  printf 'm2-pro\n' >"$state/autoLoginUser"
  touch "$state/account.m2-pro"

  # One object on one line: lima 2.1.3's `limactl list --json` writes a stream of
  # objects, never an array, and a missing instance is an empty stream. Captured
  # from the real command and reduced to the fields this check reads.
  printf '%s\n' '{"name":"crew-sandbox","hostname":"lima-crew-sandbox","status":"Running","dir":"/Users/m2-pro/.lima/crew-sandbox","vmType":"vz","arch":"aarch64","cpus":4,"memory":6442450944,"disk":32212254720,"sshLocalPort":59399,"sshAddress":"127.0.0.1"}' \
    >"$state/limactl.json"

  # The failure below is history: the broker start after it was approved, so the
  # log check must not report it. Only a failure after the last start is a fault.
  cat >"$home/Library/Logs/crew-sandbox/broker.log" <<'EOF'
av inject: failed to load secret GITHUB_APP_PRIVATE_KEY: -25300
automic vault: human approval unavailable
automic vault: human approval required
automic vault: approved
crew-broker: listening on 127.0.0.1:3129 for crew-broker key=SHA256:io5edotWXdxcXYlrKEjazcU5IH1fVL75u2E64eP7pAg=
EOF
  printf 'crew-proxy: egress listening on 127.0.0.1:3128 with 11 allowed hosts\n' \
    >"$home/Library/Logs/crew-sandbox/proxy.log"

  # The real /etc/ssh layout: the stock macOS config Includes the directory the
  # headless module writes, and the module's file is the one that declares
  # key-only SSH.
  cat >"$sshd/sshd_config" <<EOF
# macOS sshd_config, cut down to the Include the check follows.
Include $sshd/sshd_config.d/*
EOF
  cat >"$sshd/sshd_config.d/000-headless.conf" <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
  chmod 644 "$sshd/sshd_config" "$sshd/sshd_config.d/000-headless.conf"
}

# --- the contract ------------------------------------------------------------

healthy
run
assert_status 0 'the healthy machine'
assert_pass_count 9 'the healthy machine'
assert_no_line 'FAIL' 'the healthy machine'
assert_no_line 'SKIP' 'the healthy machine'
assert_line 'PASS tailscale daemon' 'the healthy machine'
assert_line 'PASS tailscale node' 'the healthy machine'
assert_line 'PASS ssh key-only' 'the healthy machine'
assert_line 'PASS auto-login user' 'the healthy machine'
assert_line 'PASS proxy listening on 3128' 'the healthy machine'
assert_line 'PASS model gateway listening on 3130' 'the healthy machine'
assert_line 'PASS broker listening on 3129' 'the healthy machine'
assert_line 'PASS sandbox VM' 'the healthy machine'
assert_line 'PASS crew service logs' 'the healthy machine'

# A daemon that is not running is its own line, and it does not hide the node's
# line: on 2026-12-15 the daemon was up and the node was logged out.
healthy
printf '1\n' >"$state/tailscale.exit"
printf 'failed to connect to local tailscaled; it does not appear to be running\n' \
  >"$state/tailscale.stderr"
run
assert_status 1 'tailscaled down'
assert_line 'FAIL tailscale daemon: tailscaled is not reachable: failed to connect to local tailscaled; it does not appear to be running' \
  'tailscaled down'
assert_reason 'FAIL tailscale node:' 'tailscaled down'
assert_reason 'PASS ssh key-only' 'a failed check must not stop the others'
assert_fail_reasons 'tailscaled down'

healthy
printf '%s\n' '{"BackendState":"NeedsLogin","HaveNodeKey":false,"AuthURL":"https://login.tailscale.com/a/abc"}' \
  >"$state/tailscale.json"
run
assert_status 1 'a logged-out node'
assert_line 'PASS tailscale daemon' 'a logged-out node'
assert_reason 'the node is logged out (BackendState=NeedsLogin)' 'a logged-out node'

# Key-only SSH is read from the declaration. A password still allowed is a FAIL,
# and the reason names the file that decided it.
healthy
cat >"$sshd/sshd_config.d/000-headless.conf" <<'EOF'
PasswordAuthentication yes
KbdInteractiveAuthentication no
EOF
run
assert_status 1 'password authentication allowed'
assert_reason 'FAIL ssh key-only: PasswordAuthentication is yes in' 'password authentication allowed'

# The declaration exists but this account cannot read it: the machine genuinely
# cannot answer, so the check is SKIP and the run still exits 0.
healthy
chmod 000 "$sshd/sshd_config.d/000-headless.conf"
if [[ -r "$sshd/sshd_config.d/000-headless.conf" ]]; then
  printf 'verify-mini.test: running as root; skipping the unreadable-configuration case.\n' >&2
else
  run
  assert_status 0 'an unreadable sshd configuration'
  assert_line 'SKIP ssh key-only: the sshd configuration under '"$sshd"' cannot be read without privileges' \
    'an unreadable sshd configuration'
  assert_fail_reasons 'an unreadable sshd configuration'
fi
chmod 644 "$sshd/sshd_config.d/000-headless.conf"

healthy
rm -f "$state/autoLoginUser"
run
assert_status 1 'no automatic sign-in'
assert_reason 'FAIL auto-login user: autoLoginUser is not set' 'no automatic sign-in'

healthy
printf 'ghost\n' >"$state/autoLoginUser"
run
assert_status 1 'an auto-login user that is not an account'
assert_reason 'autoLoginUser names ghost, which is not a local account' \
  'an auto-login user that is not an account'

# A port with no listener names the launchd agent behind it and what state that
# agent is in, because "the proxy is down" and "launchd keeps restarting it" are
# different faults.
healthy
rm -f "$state/port.3128"
printf -- '-\t1\torg.nixos.crew-sandbox-proxy\n' >"$state/launchctl.org.nixos.crew-sandbox-proxy"
run
assert_status 1 'the proxy not listening'
assert_reason 'FAIL proxy listening on 3128: nothing is listening on 3128; org.nixos.crew-sandbox-proxy is loaded but not running (last exit 1)' \
  'the proxy not listening'

healthy
rm -f "$state/port.3129"
rm -f "$state/launchctl.org.nixos.crew-sandbox-broker"
run
assert_status 1 'the broker not listening'
assert_reason 'org.nixos.crew-sandbox-broker is not loaded' 'the broker not listening'

# The gateway is legitimately down when nobody can approve the vault read. The
# reason has to be the proxy's own, and the log check reports the same vault
# failure as the service's own line.
healthy
rm -f "$state/port.3130"
cat >"$home/Library/Logs/crew-sandbox/proxy.log" <<'EOF'
crew-sandbox: model gateway disabled: OPENROUTER_API_KEY: av inject OPENROUTER_API_KEY: av inject: failed to load secret OPENROUTER_API_KEY: -25300 (export it or set it in Atomic Vault)
crew-proxy: egress listening on 127.0.0.1:3128 with 11 allowed hosts
av inject: failed to load secret OPENROUTER_API_KEY: -25300
EOF
run
assert_status 1 'the model gateway without its key'
assert_reason 'FAIL model gateway listening on 3130: nothing is listening on 3130; crew-sandbox: model gateway disabled' \
  'the model gateway without its key'
assert_reason 'FAIL crew service logs: proxy.log:' 'the model gateway without its key'
assert_fail_reasons 'the model gateway without its key'

# A vault failure after the last start is the live fault, unlike the history in
# the healthy broker log.
healthy
cat >"$home/Library/Logs/crew-sandbox/broker.log" <<'EOF'
crew-broker: listening on 127.0.0.1:3129 for crew-broker key=SHA256:abc=
automic vault: human approval unavailable
EOF
run
assert_status 1 'an approval failure after the last start'
assert_reason 'FAIL crew service logs: broker.log: automic vault: human approval unavailable' \
  'an approval failure after the last start'

# The VM check pins lima's one-object-per-line output: two instances must select
# the named one rather than treating the stream as an array.
healthy
printf '%s\n' \
  '{"name":"other","status":"Running"}' \
  '{"name":"crew-sandbox","status":"Stopped"}' >"$state/limactl.json"
run
assert_status 1 'a stopped sandbox VM'
assert_reason "FAIL sandbox VM: instance 'crew-sandbox' is Stopped" 'a stopped sandbox VM'

healthy
rm -f "$state/limactl.json"
run
assert_status 1 'a sandbox VM that was never created'
assert_reason "FAIL sandbox VM: instance 'crew-sandbox' does not exist" \
  'a sandbox VM that was never created'

healthy
rm -f "$state/limactl.json"
printf '1\n' >"$state/limactl.exit"
run
assert_status 1 'limactl failing'
assert_reason 'FAIL sandbox VM: limactl list --json failed' 'limactl failing'

healthy
printf 'not json\n' >"$state/limactl.json"
run
assert_status 1 'limactl output that is not JSON'
assert_reason 'FAIL sandbox VM: limactl list --json did not emit JSON objects the check can read' \
  'limactl output that is not JSON'

# --- the command itself ------------------------------------------------------

run_args --help
assert_status 0 '--help'
assert_reason 'usage: verify-mini.sh' '--help'

run_args --bogus
assert_status 2 'an unknown argument'
assert_reason 'unknown argument: --bogus' 'an unknown argument'
