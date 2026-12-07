#!/usr/bin/env bash
# Fail when a tracked doc points at something this repository does not contain.
# A doc that names a path that moved or never existed sends the reader, human or
# agent, to a dead end; this is the gate that catches it before it merges.
#
# Two classes of claim are checked, each reported as file:line plus the target:
#
#   1. A relative Markdown link or image whose target does not exist when
#      resolved from the file that contains it. Only the file is checked, never
#      the #fragment.
#   2. A backticked path that reads as a path into this repository (at least one
#      "/", the first segment exists at the top of the tree) and does not exist.
#
# Skipped, deliberately:
#
#   - URLs (any scheme), protocol-relative links, bare #anchors, and absolute
#     paths (leading "/" or "~"): they name something outside this tree.
#   - Anything inside a fenced code block or an HTML comment: not rendered, so
#     not a claim a reader can follow. Examples and pseudo code live there.
#   - Placeholders: a target with <>, {}, $, *, or the repo's NN / NNNN
#     numbering convention, which names a file to create rather than one.
#   - Bare file names with no "/": they usually name a file in another tree (a
#     firstmate script), a generated file (settings.json), or an untracked local
#     file (personal.nix), and checking them against this tree is noise.
#   - Paths git ignores: local artifacts such as graphify-out/ are not content.
#   - home/.agents/skills/**: vendored upstream skills, kept byte-for-byte, with
#     links that point into the project they came from. .prettierignore already
#     exempts them for the same reason.
#   - .lavish/**: design and review notes about the separate crew-sandbox
#     repository, whose nix/crew-sandbox/... paths deliberately do not exist
#     here.
#   - Plan documents that name files as future work. docs/agentic-dev-env-task-
#     list.md and docs/graphify-plan.md are skipped for class 2 only; their links
#     are still checked.
#
# Run it from anywhere inside a clone: ./.githooks/check --all runs it, and so
# does CI.
set -euo pipefail

root=$(git rev-parse --show-toplevel)
cd "$root"

usage() {
  echo "usage: scripts/check-docs.sh"
}

case "${1:-}" in
  '') ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

findings=0
# The file being read, set once per file by the loop below. report reads it
# instead of taking it as an argument: shellcheck treats any path handed to a
# function from inside a read loop as possibly written there, so passing it
# would flag the loop's own redirect as a read/write conflict (SC2094).
doc=''

report() { # line message
  printf '%s:%s: %s\n' "$doc" "$1" "$2" >&2
  findings=$((findings + 1))
}

skip_file() {
  case "$1" in
    home/.agents/skills/*) return 0 ;; # vendored from upstream, byte-for-byte
    .lavish/*) return 0 ;;             # notes about the separate crew-sandbox repo
  esac
  return 1
}

# Plans name files that do not exist yet by design; checking their paths would
# only report the plan back to itself.
skip_paths_in() {
  case "$1" in
    docs/agentic-dev-env-task-list.md) return 0 ;;
    docs/graphify-plan.md) return 0 ;;
  esac
  return 1
}

# A placeholder names something to be created, not something that is there.
is_placeholder() {
  case "$1" in
    *'<'* | *'>'* | *'{'* | *'}'* | *'$'* | *'*'* | *NN*) return 0 ;;
  esac
  return 1
}

check_link() { # line target
  local line=$1 target=$2 resolved
  [[ -n "$target" ]] || return 0
  case "$target" in
    '#'* | '//'* | '/'* | '~'*) return 0 ;; # anchor, protocol-relative, or outside the tree
  esac
  if [[ "$target" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]]; then return 0; fi # a URL with a scheme
  is_placeholder "$target" && return 0
  target=${target%%#*}  # drop the fragment; the file is the claim
  target=${target%%\?*} # drop a query string
  [[ -n "$target" ]] || return 0
  resolved="$(dirname "$doc")/$target"
  [[ -e "$resolved" ]] && return 0
  report "$line" "dead link: $target (resolves to $resolved, which does not exist)"
}

check_path() { # line token
  local line=$1 token=$2 first
  # Path shape only: word characters, dots and dashes in slash-separated
  # segments. That alone rejects commands, git refs, URLs and owner/repo slugs.
  [[ "$token" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+/?$ ]] || return 0
  first=${token%%/*}
  # Not a path into this repository: its top-level segment is not here. This is
  # what separates nix/crew-tools from bin/fm-bootstrap.sh or graphify-out/x.
  [[ -e "$first" ]] || return 0
  git check-ignore -q -- "$token" && return 0 # a local artifact, not repo content
  [[ -e "$token" ]] && return 0
  [[ -e "${token%/}" ]] && return 0
  report "$line" "missing repo path: $token (no such file or directory)"
}

while IFS= read -r -d '' doc; do
  skip_file "$doc" && continue
  paths=1
  skip_paths_in "$doc" && paths=0
  fence=''
  in_comment=0
  # A read loop rather than mapfile: CI runs this outside the dev shell, where
  # the runner's /bin/bash is still 3.2 and mapfile does not exist.
  lineno=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    # A fence closes only on its own marker, so the examples between the fences
    # never reach the checks below.
    if [[ -n "$fence" ]]; then
      trimmed=${line#"${line%%[![:space:]]*}"}
      [[ "$trimmed" == "$fence"* ]] && fence=''
      continue
    fi
    if ((in_comment)); then
      [[ "$line" == *'-->'* ]] && in_comment=0
      continue
    fi
    trimmed=${line#"${line%%[![:space:]]*}"}
    if [[ "$trimmed" == '```'* || "$trimmed" == '~~~'* ]]; then
      fence=${trimmed:0:3}
      continue
    fi
    if [[ "$line" == *'<!--'* ]]; then
      if [[ "${line#*<!--}" == *'-->'* ]]; then
        line="${line%%'<!--'*}${line#*'-->'}"
      else
        line=${line%%'<!--'*}
        in_comment=1
      fi
    fi

    # Inline code is not rendered as a link, so drop it before reading targets.
    # Both scans walk the line with a regex instead of spawning grep and sed per
    # line, which keeps a whole-tree run near a second.
    prose=''
    rest=$line
    while [[ "$rest" =~ \`[^\`]*\` ]]; do
      prose+=${rest%%"${BASH_REMATCH[0]}"*}
      rest=${rest#*"${BASH_REMATCH[0]}"}
    done
    prose+=$rest
    [[ "$prose" == *']('* ]] || prose=''

    rest=$prose
    while [[ "$rest" =~ \]\(([^\)]*)\) ]]; do
      inside=${BASH_REMATCH[1]}
      rest=${rest#*"${BASH_REMATCH[0]}"}
      [[ -n "$inside" ]] || continue
      if [[ "$inside" == '<'* ]]; then
        target=${inside#<}
        target=${target%%>*}
      else
        target=${inside%%[[:space:]]*}
      fi
      check_link "$lineno" "$target"
    done

    ((paths)) || continue
    rest=$line
    while [[ "$rest" =~ \`([^\`]+)\` ]]; do
      span=${BASH_REMATCH[1]}
      rest=${rest#*"${BASH_REMATCH[0]}"}
      check_path "$lineno" "$span"
    done
  done <"$doc"
done < <(git ls-files -z -- '*.md')

if ((findings > 0)); then
  printf 'check-docs: %d finding(s); point each target above at something that exists.\n' "$findings" >&2
  exit 1
fi
