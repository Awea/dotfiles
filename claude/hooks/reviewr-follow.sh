#!/usr/bin/env bash
# PostToolUse hook (Edit, Write, MultiEdit, NotebookEdit) and SessionStart hook: ctrl+b d
# in Renux opens reviewr on the worktree where the agent of the pane edits files, also
# when that worktree is not the pane folder.
#
# ctrl+b d reads the record ~/.local/state/rex/reviewr/<REX_BLOCK>.json through
# config/rex/bin/reviewr-pick. reviewr-target writes it by hand. This hook writes it after
# each file edit, with the git root of the edited file: reviewr-pick then finds the base.
# The hook keeps the record when it already names that git root, so the subfolder of a
# reviewr-target call stays. An edit out of a repo, in a .git folder or in a Claude Code
# isolation worktree (.claude/worktrees/) keeps the record.
#
# A new or cleared session (SessionStart startup or clear) removes the record: the old
# record names the worktree of the last session in the pane.
#
# Known limits: an edit through the Bash tool (sed, a heredoc) does not move the record.
# A `claude -p` that the agent runs in its Bash tool has the REX_BLOCK of the pane: its
# start removes the record, and its edits move it.
set -u
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"
[ -n "${REX_BLOCK:-}" ] || exit 0
record="${XDG_STATE_HOME:-$HOME/.local/state}/rex/reviewr/$REX_BLOCK.json"

input=$(cat)
event=$(jq -r '.hook_event_name // empty' <<<"$input" 2>/dev/null) || exit 0

if [ "$event" = SessionStart ]; then
  case $(jq -r '.source // empty' <<<"$input") in
    startup | clear) rm -f "$record" ;;
  esac
  exit 0
fi

path=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")
[ -n "$path" ] || exit 0
case $path in
  /*) ;;
  *) path="$(jq -r '.cwd // empty' <<<"$input")/$path" ;;
esac
dir=$(dirname "$path")
[ -d "$dir" ] || exit 0
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0
[ -n "$root" ] || exit 0
root=$(cd "$root" 2>/dev/null && pwd -P) || exit 0
case $root/ in
  */.claude/worktrees/*) exit 0 ;;
esac

# reviewr-target can name a subfolder of the repo: compare the git root of the record.
if [ -f "$record" ]; then
  old=$(jq -r '.dir // empty' "$record" 2>/dev/null) || old=
  if [ -n "$old" ] && [ -d "$old" ]; then
    old=$(git -C "$old" rev-parse --show-toplevel 2>/dev/null) || old=
    [ -z "$old" ] || old=$(cd "$old" 2>/dev/null && pwd -P) || old=
    [ "$old" != "$root" ] || exit 0
  fi
fi
mkdir -p "$(dirname "$record")" || exit 0
tmp=$(mktemp "$(dirname "$record")/.tmp.XXXXXX") || exit 0
if jq -n --arg d "$root" '{dir: $d}' >"$tmp"; then
  mv "$tmp" "$record"
else
  rm -f "$tmp"
fi
exit 0
