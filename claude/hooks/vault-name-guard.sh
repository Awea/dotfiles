#!/usr/bin/env bash
# PreToolUse hook (Write): keep link and path characters out of the note names of the vault.
# The obsidian-second-brain plugin names a dev log `YYYY-MM-DD - <project> (<topic>).md` and
# its model copies the topic text into the name. A `/` in the topic made a folder
# (Dev Logs/2026-10-16 - shop (... m/clan ...).md). Obsidian reads # ^ [ ] | in a note
# name as link syntax, and Obsidian and Windows refuse : and \ in a file name.
#
# The hook refuses a Write of a vault file whose name has one of # : ^ [ ] | \, or a file
# in a subfolder of Dev Logs. The background agent of the plugin (claude -p in the vault)
# loads these hooks too. Exit 2 refuses the call and tells the model to write the name again.
# Runs on Linux and macOS (bash 3.2).
set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
tool=$(jq -r '.tool_name // ""' <<<"$input" 2>/dev/null) || exit 0
[ "$tool" = Write ] || exit 0
path=$(jq -r '.tool_input.file_path // ""' <<<"$input")
[ -n "$path" ] || exit 0
case "$path" in
  /*) ;;
  *) path="$(jq -r '.cwd // ""' <<<"$input")/$path" ;;
esac

# ~/.claude/hooks/vault-name-guard.sh is a link to the dotfiles: find the dotfiles folder.
src=$0
[ ! -L "$src" ] || src=$(readlink "$src")
dir=$(cd -P "$(dirname "$src")" && pwd) || exit 0
# shellcheck source=../vault-path.sh source-path=SCRIPTDIR
. "$dir/../vault-path.sh"
real=$(cd -P "$OBSIDIAN_VAULT_PATH" 2>/dev/null && pwd) || exit 0

# Resolve the links and the ./ parts of the deepest folder of the path that exists: a new
# subfolder of Dev Logs does not exist yet.
folder=${path%/*}
rest=${path##*/}
while [ -n "$folder" ] && [ ! -d "$folder" ]; do
  rest="${folder##*/}/$rest"
  folder=${folder%/*}
done
folder=$(cd -P "${folder:-/}" 2>/dev/null && pwd) || exit 0
case "$folder/$rest" in "$real"/*) rel=${folder#"$real"}/$rest && rel=${rel#/} ;; *) exit 0 ;; esac

name=${rel##*/}
case "$rel" in
  "Dev Logs/"*/*) problem="a dev log name has a \"/\", which makes a folder in Dev Logs" ;;
  *) printf '%s' "$name" | grep -q '[]#:^[|\]' || exit 0
     problem="the name \"$name\" has one of # : ^ [ ] | \\" ;;
esac

echo "vault-name-guard: $problem ($rel). Obsidian reads # ^ [ ] | in a note name as link" \
  "syntax, Obsidian and Windows refuse : and \\ in a file name, and Dev Logs has no subfolders." \
  "Write the name again with a dash or a word in place of each of these characters, for" \
  "example \"issue 912\" for \"issue #912\" and \"m-clan\" for \"m/clan\"." >&2
exit 2
