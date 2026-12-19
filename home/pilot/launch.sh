#!/usr/bin/env bash
# Included by writeShellScriptBin. The existing pi wrapper supplies the host key.
set -euo pipefail
if [[ ! -t 0 || ! -t 1 ]]; then
  echo "pilot requires an interactive terminal" >&2
  exit 2
fi
if [[ -d $HOME/firstmate ]]; then
  case "$(pwd -P)/" in
    "$(cd "$HOME/firstmate" && pwd -P)/"*)
      echo "Run pilot from your working project outside ~/firstmate. Use mate for the fleet." >&2
      exit 2
      ;;
  esac
fi
handoff=$(mktemp -d "${TMPDIR:-/tmp}/pilot.XXXXXXXX")
trap 'rm -rf -- "$handoff"' EXIT
args=()
if [[ $# -gt 0 ]]; then
  args+=("Request: $*")
fi
ADE_PILOT_DIR="$handoff" pi --extension "$ADE_PILOT_EXTENSION" --thinking low -- "${args[@]}"
brief="$handoff/brief.txt"
[[ -s $brief && ! -L $brief ]] || exit 0
# Review the actual transfer outside the model's tool loop.
cat -v "$brief"
printf '\nStart Firstmate with this brief? [y/N] '
read -r answer
[[ $answer == y || $answer == Y ]] || exit 0
cd "$HOME/firstmate"
FM_BACKEND=herdr pi -- "@$brief" "Use the attached brief as the task. Follow Firstmate project, isolation and approval rules."
