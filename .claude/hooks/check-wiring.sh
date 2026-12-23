#!/bin/bash
# After a write: is the wiring of what was written still whole?
#
# A state field and its getter on the selector facade are one fact in two files,
# and an edit by hand makes one of them. So the result is checked, by
# `frx check`, and not the way it was made: a comment, an order, a line moved, a
# field added with everything it needs all pass, whichever tool wrote them.
# Nothing is said until a pair is broken, and then what completes it.
#
# This replaced a guard that refused every edit to a state file. It cost more
# than it saved: field comments ended up somewhere else because of it, and half
# of what it caught in the shell was text that only mentioned a path.
#
# PostToolUse: exit 2 hands stderr to the agent, exit 1 shows it to the person,
# and neither undoes the write.
set -u

root=$(cd "$(dirname "$0")/../.." && pwd) || exit 0
redux="$root/business/lib/redux"
[ -d "$redux" ] || exit 0

payload=$(cat)

# No jq: a Flutter checkout is not guaranteed to have it. Both fields are flat
# strings, and a quote inside a value arrives escaped.
field() {
  printf '%s' "$payload" |
    grep -o "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" |
    head -1 |
    sed 's/.*"\([^"]*\)"$/\1/'
}

set --
case "$(field tool_name)" in
  Write | Edit | MultiEdit)
    path=$(field file_path)
    case "$path" in
      */redux/*/models/*_state.dart | */redux/selectors.dart) set -- "$path" ;;
    esac
    ;;
  Bash)
    # A command does not say what it wrote, and reading that out of its text is
    # guessing. The files say it: whichever changed since the last look, which
    # is marked before looking, so one written meanwhile is seen next time.
    stamp="$root/.dart_tool/frx-check"
    { mkdir -p "$root/.dart_tool" && : >"$stamp.new"; } 2>/dev/null
    if [ -e "$stamp" ]; then
      since=(-newer "$stamp")
    else
      since=(-mmin -1)
    fi
    while IFS= read -r file; do
      set -- "$@" "$file"
    done < <(find "$redux" \( -path '*/models/*_state.dart' -o -path "$redux/selectors.dart" \) "${since[@]}" 2>/dev/null)
    mv -f "$stamp.new" "$stamp" 2>/dev/null
    ;;
esac

[ $# -gt 0 ] || exit 0

# An agent's shell may not have the profile the installer wrote PATH into.
frx=$(command -v frx) || frx="$HOME/.frx/bin/frx"
if [ ! -x "$frx" ]; then
  echo "frx is not on PATH, so the wiring of $* was not checked." >&2
  exit 1
fi

said=$("$frx" check "$@" 2>&1)
case $? in
  0) exit 0 ;;
  1)
    printf '%s\n' "$said" >&2
    exit 2
    ;;
  64)
    echo "$("$frx" --version) has no \`check\`, so the wiring of $* was not checked. Run \`frx upgrade\`." >&2
    exit 1
    ;;
  *)
    printf '%s\n' "$said" >&2
    exit 1
    ;;
esac
