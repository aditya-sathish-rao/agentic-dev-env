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
remote_access="$work/remote-access.conf"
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

# A user agent answers `launchctl list <label>`; a remote-access door, which is a
# job in the system domain, answers `launchctl print system/<label>`. The two
# readings the script takes, from the two commands it takes them with.
cat >"$stub_bin/launchctl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == print ]]; then
  label=\${2#system/}
  if [[ -f "$state/print.\$label" ]]; then
    cat "$state/print.\$label"
    exit 0
  fi
  if [[ -f "$state/print.\$label.refused" ]]; then
    cat "$state/print.\$label.refused"
    exit 3
  fi
  # Captured from a Mac with the door shut: one "Bad request." line, one naming
  # the job that is not loaded, and exit 113.
  printf 'Bad request.\nCould not find service "%s" in domain for system\n' "\$label"
  exit 113
fi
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
    VERIFY_MINI_REMOTE_ACCESS_FILE="$remote_access" \
    "$script" 2>&1) && status=0 || status=$?
}

run_args() {
  output=$(PATH="$stub_bin:$PATH" HOME="$home" VERIFY_MINI_SSHD_CONFIG_DIR="$sshd" \
    VERIFY_MINI_REMOTE_ACCESS_FILE="$remote_access" \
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

  # The remote-access declaration the remote-access module writes, and the two
  # doors it declares open, which is the mini's state on 2026-12-15. A door macOS
  # has switched on is a job loaded in the system domain, so these are the real
  # `launchctl print system/<label>` blocks captured on the mini that day (macOS
  # 27.3), reduced to the lines that matter here. Both are open, and their state
  # lines differ: sshd is socket-activated and reports `state = not running`
  # while its door is open, screensharingd stays running. The header line, not the
  # state line, is what this check reads.
  cat >"$remote_access" <<'EOF'
# The machine's declared remote-access doors. Written by
# modules/darwin/remote-access.nix and read by scripts/verify-mini.sh.
# `on` means the door is expected to be open, `off` that it is expected closed.
remote-login on
screen-sharing on
EOF

  cat >"$state/print.com.openssh.sshd" <<'EOF'
system/com.openssh.sshd = {
	active count = 0
	copy count = 2
	path = /System/Library/LaunchDaemons/ssh.plist
	type = LaunchDaemon
	state = not running

	program = /usr/libexec/sshd-keygen-wrapper
	arguments = {
		sshd-keygen-wrapper
	}

	domain = system
	minimum runtime = 10
	runs = 0
	last exit code = (never exited)
}
EOF

  cat >"$state/print.com.apple.screensharing" <<'EOF'
system/com.apple.screensharing = {
	active count = 2
	path = /System/Library/LaunchDaemons/com.apple.screensharing.plist
	type = LaunchDaemon
	state = running

	program = /System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
	arguments = {
		/System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd
	}

	domain = system
	pid = 31721
	runs = 10
	last exit code = 0
}
EOF
}

# --- the contract ------------------------------------------------------------

healthy
run
assert_status 0 'the healthy machine'
assert_pass_count 11 'the healthy machine'
assert_no_line 'FAIL' 'the healthy machine'
assert_no_line 'SKIP' 'the healthy machine'
assert_line 'PASS tailscale daemon' 'the healthy machine'
assert_line 'PASS tailscale node' 'the healthy machine'
assert_line 'PASS ssh key-only' 'the healthy machine'
assert_line 'PASS remote login' 'the healthy machine'
assert_line 'PASS screen sharing' 'the healthy machine'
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

# A door that is open but declared shut is as much a change as one that is shut,
# so the comparison runs in both directions. Screen Sharing is the door that was
# never declared before: switched off, the machine has lost its break-glass way in
# and the line has to say so.
healthy
rm -f "$state/print.com.apple.screensharing"
run
assert_status 1 'a Screen Sharing door that was switched off'
assert_line 'FAIL screen sharing: system/com.apple.screensharing is off, but '"$remote_access"' declares it on' \
  'a Screen Sharing door that was switched off'
assert_reason 'PASS remote login' 'one door shut must not stop the other check'
assert_fail_reasons 'a Screen Sharing door that was switched off'

healthy
cat >"$remote_access" <<'EOF'
remote-login off
screen-sharing on
EOF
run
assert_status 1 'a Remote Login door declared shut and open on the machine'
assert_line 'FAIL remote login: system/com.openssh.sshd is on, but '"$remote_access"' declares it off' \
  'a Remote Login door declared shut and open on the machine'
assert_reason 'PASS screen sharing' 'one door declared off must not stop the other check'
assert_fail_reasons 'a Remote Login door declared shut and open on the machine'

# A machine whose rebuild has not written the declaration cannot say how it is
# reached, which is a failure rather than a skip: the doors are still there.
healthy
rm -f "$remote_access"
run
assert_status 1 'no remote-access declaration'
assert_line 'FAIL remote access: no declaration at '"$remote_access"'; rebuild the machine to write it' \
  'no remote-access declaration'
assert_fail_reasons 'no remote-access declaration'

# A door named in the declaration that this check has no launchd job for fails:
# a door the health command reads past is how Screen Sharing stayed invisible.
healthy
printf 'remote-login on\nscreen-sharing on\nvnc on\n' >"$remote_access"
run
assert_status 1 'a declared door with no job behind it'
assert_line 'FAIL vnc: the declaration at '"$remote_access"' names a door with no launchd job here: vnc' \
  'a declared door with no job behind it'
assert_fail_reasons 'a declared door with no job behind it'

healthy
printf 'remote-login maybe\n' >"$remote_access"
run
assert_status 1 'a declared door state that is neither on nor off'
assert_line "FAIL remote login: the declaration at $remote_access reads 'remote-login maybe'; expected on or off" \
  'a declared door state that is neither on nor off'

healthy
printf '# no doors declared\n' >"$remote_access"
run
assert_status 1 'a declaration that names no door'
assert_line 'FAIL remote access: the declaration at '"$remote_access"' names no door' \
  'a declaration that names no door'

# launchd refusing the read is the one answer that means the machine will not say:
# a SKIP with the answer, never a PASS either way, and the run still exits 0.
healthy
rm -f "$state/print.com.openssh.sshd"
printf 'Operation not permitted\n' >"$state/print.com.openssh.sshd.refused"
run
assert_status 0 'a system job this account cannot read'
assert_line 'SKIP remote login: system/com.openssh.sshd cannot be read without privileges: Operation not permitted' \
  'a system job this account cannot read'
assert_reason 'PASS screen sharing' 'one unreadable door must not stop the other check'
assert_fail_reasons 'a system job this account cannot read'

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
