#!/usr/bin/env bash
# The mini's one health command: one PASS, FAIL or SKIP line per check, and a
# non-zero exit when any check fails.
#
# The machine it reports on is the one it runs on, and it only reads: no service
# is restarted and nothing is written. Run it through `nix run .#verify-mini`,
# which supplies limactl and jq; that app is a wrapper around this script, not a
# second implementation.
#
# The checks are the failures that actually happened here, in the order an
# operator reads them:
#
#   - Tailscale as two lines. On 2026-12-15 the tailscaled daemon was up while the
#     node had been logged out for 14 days, so one line would have reported the
#     daemon and hidden the logout.
#   - Key-only SSH, read from the declaration the headless module owns rather
#     than from `sshd -T`: that needs root, and a health run cannot sit at a
#     password prompt on a machine with nobody at it. When the declaration
#     cannot be read the check says SKIP and prints why.
#   - Remote Login and Screen Sharing, one line per door, read from the machine
#     through launchd and compared with the declaration the remote-access module
#     writes. Key-only SSH says how sshd authenticates; these say whether sshd
#     runs at all and whether the second door, which takes the same account's
#     password, is still open.
#   - Automatic sign-in, because the proxy and broker are launchd *user* agents
#     and start with a GUI login.
#   - The proxy on 3128, the model gateway on 3130 and the broker on 3129.
#   - The Lima guest's state. A guest that is not running is a failure: the vm
#     target cannot run work without it.
#   - Vault approval failures a crew service logged after its last start. A
#     failure followed by a later successful start is history, not a fault.
#
# The model gateway is expected to be down when nobody is attending the machine:
# the proxy disables it when the vault cannot hand over the model key. This
# command reports that as FAIL with the proxy's own reason; it never tries to
# approve anything itself.
set -uo pipefail

usage() {
  cat <<'EOF'
usage: verify-mini.sh

The mini's health check. Prints one line per check and exits 1 if any fails.

  PASS <check>
  FAIL <check>: <reason>
  SKIP <check>: <reason>

Run it with `nix run .#verify-mini`, which supplies the tools this script uses
beyond macOS's own.
EOF
}

case "${1:-}" in
  '') ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    printf 'verify-mini: unknown argument: %s\n' "$1" >&2
    usage >&2
    exit 2
    ;;
esac

# Where the headless module's sshd declaration is read from. Overridable so the
# test can present a declared configuration without touching the real one.
sshd_dir=${VERIFY_MINI_SSHD_CONFIG_DIR:-/etc/ssh}
# Where the remote-access declaration is read from. Written by
# modules/darwin/remote-access.nix at activation, and overridable for the same
# reason as the sshd directory: the test presents a declaration without touching
# the real one.
remote_access_file=${VERIFY_MINI_REMOTE_ACCESS_FILE:-/etc/remote-access.conf}
log_dir="${HOME:-}/Library/Logs/crew-sandbox"
vm_instance=crew-sandbox

failed=0

pass() {
  printf 'PASS %s\n' "$1"
}

fail() {
  printf 'FAIL %s: %s\n' "$1" "$2"
  failed=1
}

skip() {
  printf 'SKIP %s: %s\n' "$1" "$2"
}

have() {
  command -v "$1" >/dev/null 2>&1
}

# --- Tailscale --------------------------------------------------------------

# The daemon and the node's login are separate checks. A reachable tailscaled
# answers `status --json`; a logged-out node answers it too, with BackendState
# NeedsLogin. Only the first has to be running for the second to be readable.
check_tailscale() {
  local json state
  if ! have tailscale; then
    fail 'tailscale daemon' 'tailscale binary not found on PATH'
    fail 'tailscale node' 'cannot read the node state without the tailscale binary'
    return
  fi
  # stdout carries the JSON and stderr carries warnings, so they are kept
  # apart: a version warning merged into the JSON would make jq read nothing.
  if ! json=$(tailscale status --json 2>/dev/null); then
    local reason
    reason=$(tailscale status --json 2>&1 >/dev/null | head -1)
    fail 'tailscale daemon' "tailscaled is not reachable: ${reason:-status exited non-zero}"
    fail 'tailscale node' 'unknown, because tailscaled is not reachable'
    return
  fi
  pass 'tailscale daemon'

  if ! have jq; then
    fail 'tailscale node' 'jq not found on PATH'
    return
  fi
  state=$(printf '%s\n' "$json" | jq -r '.BackendState // empty' 2>/dev/null) || state=''
  case "$state" in
    Running) pass 'tailscale node' ;;
    NeedsLogin) fail 'tailscale node' 'the node is logged out (BackendState=NeedsLogin)' ;;
    '') fail 'tailscale node' 'tailscaled answered without a BackendState' ;;
    *) fail 'tailscale node' "not connected (BackendState=$state)" ;;
  esac
}

# --- Key-only SSH -----------------------------------------------------------

# sshd takes the first value it obtains for an option, and its Include directive
# expands in lexical order where it appears, so the same walk here reads the
# configuration sshd would actually use. Only the two options that decide
# whether a password can sign in are read; KbdInteractiveAuthentication is one
# of them because PAM can carry a password through it.
sshd_first_value() { # option file
  local key=${1,,} file=$2 line value
  local -a words
  [[ -r $file ]] || return 2
  while IFS= read -r line; do
    [[ $line == '#'* || $line == ';'* || -z ${line//[[:space:]]/} ]] && continue
    read -r -a words <<<"$line"
    case "${words[0],,}" in
      include)
        local pattern included
        local -a includes=()
        for pattern in "${words[@]:1}"; do
          # The same glob sshd itself applies, in the same lexical order. The
          # unquoted expansion is the point: it is what expands the pattern.
          shopt -s nullglob
          # shellcheck disable=SC2206
          includes=($pattern)
          shopt -u nullglob
          for included in "${includes[@]}"; do
            value=$(sshd_first_value "$key" "$included") || {
              [[ $? -eq 2 ]] && return 2
              continue
            }
            printf '%s\t%s\n' "$value" "$included"
            return 0
          done
        done
        ;;
      "$key")
        printf '%s\t%s\n' "${words[1],,}" "$file"
        return 0
        ;;
    esac
  done <"$file"
  return 1
}

check_ssh_key_only() {
  local config="$sshd_dir/sshd_config"
  local password kbd unreadable=0
  if [[ ! -e $config ]]; then
    fail 'ssh key-only' "no sshd configuration at $config"
    return
  fi
  # A file this account cannot read may hold the value that decides the check,
  # so an unreadable one is a SKIP rather than a guess.
  if [[ ! -r $config ]]; then unreadable=1; fi
  local -a extra=()
  shopt -s nullglob
  extra=("$sshd_dir"/sshd_config.d/*)
  shopt -u nullglob
  local file
  for file in "${extra[@]}"; do
    [[ -r $file ]] || unreadable=1
  done
  if [[ $unreadable -eq 1 ]]; then
    skip 'ssh key-only' "the sshd configuration under $sshd_dir cannot be read without privileges"
    return
  fi

  password=$(sshd_first_value PasswordAuthentication "$config" 2>/dev/null) || password=''
  kbd=$(sshd_first_value KbdInteractiveAuthentication "$config" 2>/dev/null) || kbd=''
  local password_value=${password%%$'\t'*} password_file=${password#*$'\t'}
  local kbd_value=${kbd%%$'\t'*} kbd_file=${kbd#*$'\t'}

  if [[ $password_value != no ]]; then
    if [[ -z $password_value ]]; then
      fail 'ssh key-only' 'PasswordAuthentication is not declared off; OpenSSH defaults to yes'
    else
      fail 'ssh key-only' "PasswordAuthentication is $password_value in $password_file"
    fi
    return
  fi
  if [[ $kbd_value != no ]]; then
    if [[ -z $kbd_value ]]; then
      fail 'ssh key-only' 'KbdInteractiveAuthentication is not declared off, so PAM can still ask for a password'
    else
      fail 'ssh key-only' "KbdInteractiveAuthentication is $kbd_value in $kbd_file"
    fi
    return
  fi
  pass 'ssh key-only'
}

# --- Remote access ----------------------------------------------------------

# Key-only SSH above says how sshd authenticates. It does not say that sshd runs
# at all, and it says nothing about Screen Sharing, which is a second door into
# the same account. Both were switched on by hand on 2026-12-15 and nothing in
# this repo could tell that either had changed, so both are checked here against
# the declaration modules/darwin/remote-access.nix writes.
#
# macOS keeps each door as a launchd job in the system domain, and System
# Settings switches it on by loading that job and off by unloading it. So
# `launchctl print system/<label>` is the door's state, and it answers a normal
# account: exit 0 with the job's block when the door is open, and "Could not find
# service" when it is shut. The state line inside the block is not the signal:
# screensharingd stays running, while sshd is socket-activated and reports
# `state = not running` with the door open.

# The launchd job behind a declared door. A key this does not know is a failure
# rather than a comment, because a door the declaration names and this script
# ignores is exactly how Screen Sharing stayed invisible.
remote_access_job() { # declaration key
  case "$1" in
    remote-login) printf 'com.openssh.sshd' ;;
    screen-sharing) printf 'com.apple.screensharing' ;;
    *) return 1 ;;
  esac
}

# on, off, or why this account cannot read it. A refusal is the one answer that
# means "the machine knows and will not tell us", which is a SKIP, never a guess.
job_door_state() { # launchd label
  local out
  if out=$(launchctl print "system/$1" 2>&1); then
    if [[ $out == "system/$1 = {"* ]]; then
      printf 'on'
    else
      printf 'unreadable:launchctl answered without the system/%s block' "$1"
    fi
    return
  fi
  case "$out" in
    *'Could not find service'*) printf 'off' ;;
    *) printf 'unreadable:%s' "${out%%$'\n'*}" ;;
  esac
}

# One line per declared door, in the declaration's own order, so a door added to
# the file without a launchd job here fails instead of disappearing.
check_remote_access() {
  local line key declared label name doors=0
  if [[ ! -e $remote_access_file ]]; then
    fail 'remote access' "no declaration at $remote_access_file; rebuild the machine to write it"
    return
  fi
  if [[ ! -r $remote_access_file ]]; then
    skip 'remote access' "$remote_access_file cannot be read without privileges"
    return
  fi
  if ! have launchctl; then
    fail 'remote access' "launchctl is not available, so the state of the doors in $remote_access_file cannot be read"
    return
  fi
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z ${line//[[:space:]]/} || $line == '#'* ]] && continue
    read -r key declared _ <<<"$line"
    name=${key//-/ }
    doors=$((doors + 1))
    if ! label=$(remote_access_job "$key"); then
      fail "$name" "the declaration at $remote_access_file names a door with no launchd job here: $key"
      continue
    fi
    case "$declared" in
      on | off) ;;
      *)
        fail "$name" "the declaration at $remote_access_file reads '$key $declared'; expected on or off"
        continue
        ;;
    esac
    local actual
    actual=$(job_door_state "$label")
    case "$actual" in
      on | off) ;;
      *)
        skip "$name" "system/$label cannot be read without privileges: ${actual#unreadable:}"
        continue
        ;;
    esac
    if [[ $actual == "$declared" ]]; then
      pass "$name"
    else
      fail "$name" "system/$label is $actual, but $remote_access_file declares it $declared"
    fi
  done <"$remote_access_file"
  if [[ $doors -eq 0 ]]; then
    fail 'remote access' "the declaration at $remote_access_file names no door"
  fi
}

# --- Automatic sign-in ------------------------------------------------------

check_auto_login() {
  local user
  if ! have defaults; then
    fail 'auto-login user' 'the defaults command is not available'
    return
  fi
  if ! user=$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null); then
    fail 'auto-login user' 'autoLoginUser is not set, so the launchd user agents will not start unattended'
    return
  fi
  user=${user//[[:space:]]/}
  if [[ -z $user ]]; then
    fail 'auto-login user' 'autoLoginUser is empty'
    return
  fi
  if ! have dscl; then
    fail 'auto-login user' "dscl is not available; cannot confirm $user is a local account"
    return
  fi
  if ! dscl . -read "/Users/$user" >/dev/null 2>&1; then
    fail 'auto-login user' "autoLoginUser names $user, which is not a local account"
    return
  fi
  pass 'auto-login user'
}

# --- Listeners --------------------------------------------------------------

listening_on() { # port
  lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
}

# The launchd agent behind a port answers "why is nothing there" better than the
# bare absence does. An unloaded agent and an agent that keeps exiting are
# different faults, so the reason names which one it is.
agent_state() { # label
  local line pid status
  if ! have launchctl; then
    return
  fi
  if ! line=$(launchctl list "$1" 2>/dev/null); then
    printf '%s is not loaded' "$1"
    return
  fi
  read -r pid status _ <<<"$line"
  if [[ $pid == - ]]; then
    printf '%s is loaded but not running (last exit %s)' "$1" "$status"
  else
    printf '%s is running as pid %s but has no listener' "$1" "$pid"
  fi
}

check_port() { # check-name port label
  local detail
  if ! have lsof; then
    fail "$1" 'lsof is not available, so the listener cannot be checked'
    return
  fi
  if listening_on "$2"; then
    pass "$1"
    return
  fi
  detail=$(agent_state "$3")
  if [[ -n $detail ]]; then
    fail "$1" "nothing is listening on $2; $detail"
  else
    fail "$1" "nothing is listening on $2"
  fi
}

# The gateway's absence has a known cause on an unattended machine: the proxy
# disables the route when the vault will not hand over the model key. Reporting
# the proxy's own last word on it is more use than "no listener", and it never
# asks for an approval itself.
gateway_reason() {
  local log="$log_dir/proxy.log" line
  [[ -r $log ]] || return 0
  line=$(grep -i 'model gateway' "$log" 2>/dev/null | tail -1)
  case "${line,,}" in
    *disabled*) printf '%s' "${line:0:200}" ;;
  esac
}

check_gateway() {
  local reason
  if ! have lsof; then
    fail 'model gateway listening on 3130' 'lsof is not available, so the listener cannot be checked'
    return
  fi
  if listening_on 3130; then
    pass 'model gateway listening on 3130'
    return
  fi
  reason=$(gateway_reason)
  if [[ -n $reason ]]; then
    fail 'model gateway listening on 3130' "nothing is listening on 3130; $reason"
  else
    fail 'model gateway listening on 3130' 'nothing is listening on 3130'
  fi
}

# --- The sandbox VM ---------------------------------------------------------

# `limactl list --json` emits one JSON object per line, not an array, and a
# missing instance is an empty stream. An instance that is absent or stopped
# cannot run vm-target work, so both are failures here.
check_vm() {
  local out status
  if ! have limactl; then
    fail 'sandbox VM' "limactl is not on PATH; run this through 'nix run .#verify-mini', which supplies it"
    return
  fi
  if ! out=$(limactl list --json 2>/dev/null); then
    fail 'sandbox VM' 'limactl list --json failed'
    return
  fi
  if ! have jq; then
    fail 'sandbox VM' 'jq is not on PATH, so the VM state cannot be read'
    return
  fi
  if ! status=$(printf '%s\n' "$out" | jq -r --arg name "$vm_instance" 'select(.name == $name) | .status' 2>/dev/null); then
    fail 'sandbox VM' 'limactl list --json did not emit JSON objects the check can read'
    return
  fi
  status=$(printf '%s\n' "$status" | head -1)
  case "$status" in
    Running) pass 'sandbox VM' ;;
    '') fail 'sandbox VM' "instance '$vm_instance' does not exist" ;;
    *) fail 'sandbox VM' "instance '$vm_instance' is $status" ;;
  esac
}

# --- Vault approval failures in the service logs ----------------------------

# A log is history: the broker here logged a run of "human approval unavailable"
# lines and then a later start was approved and listening. Only a failure after
# the service's last successful start is a fault now, so that marker is the
# boundary. A log with no start marker has never come up, and its failures all
# count.
approval_failure_re='human approval (unavailable|denied|timed out|failed)|approval (unavailable|denied|timed out|failed|presentation interrupted)|failed to load secret|secrets are unavailable from keychain|model gateway disabled'

check_service_logs() {
  local -a logs=()
  local log last_listen start newest
  local -a reasons=()
  if [[ ! -d $log_dir ]]; then
    fail 'crew service logs' "no crew-sandbox logs at $log_dir, so the services have never started"
    return
  fi
  shopt -s nullglob
  logs=("$log_dir"/*.log)
  shopt -u nullglob
  if [[ ${#logs[@]} -eq 0 ]]; then
    fail 'crew service logs' "no .log files under $log_dir, so the services have never started"
    return
  fi
  for log in "${logs[@]}"; do
    if [[ ! -r $log ]]; then
      reasons+=("$(basename "$log"): cannot be read")
      continue
    fi
    last_listen=$(grep -n ': listening on ' "$log" 2>/dev/null | tail -1 | cut -d: -f1)
    start=$((${last_listen:-0} + 1))
    newest=$(tail -n +"$start" "$log" 2>/dev/null | grep -Ei "$approval_failure_re" | tail -1)
    if [[ -n $newest ]]; then
      reasons+=("$(basename "$log"): ${newest:0:200}")
    fi
  done
  if [[ ${#reasons[@]} -gt 0 ]]; then
    local IFS='; '
    fail 'crew service logs' "${reasons[*]}"
    return
  fi
  pass 'crew service logs'
}

# --- Run every check --------------------------------------------------------

check_tailscale
check_ssh_key_only
check_remote_access
check_auto_login
check_port 'proxy listening on 3128' 3128 org.nixos.crew-sandbox-proxy
check_gateway
check_port 'broker listening on 3129' 3129 org.nixos.crew-sandbox-broker
check_vm
check_service_logs

exit "$failed"
