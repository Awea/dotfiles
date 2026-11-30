#!/usr/bin/env bash
# SessionStart hook: give the vault path of this machine to the Bash tool of Claude Code.
#
# A Claude that Rex or the board orchestrator starts has no OBSIDIAN_VAULT_PATH, and the
# Bash tool takes only PATH from the shell profile. claude/settings.json is the same file
# on Linux and macOS, so its env cannot hold the vault path of each OS. Claude Code runs
# the lines of $CLAUDE_ENV_FILE before each Bash command: this hook writes the export
# there. claude/vault-path.sh gives the path.
set -u
[ -n "${CLAUDE_ENV_FILE:-}" ] || exit 0

# ~/.claude/hooks/session-env.sh is a link to the dotfiles: find the dotfiles folder.
src=$0
[ ! -L "$src" ] || src=$(readlink "$src")
dir=$(cd -P "$(dirname "$src")" && pwd) || exit 0
# shellcheck source=../vault-path.sh source-path=SCRIPTDIR
. "$dir/../vault-path.sh"
printf 'export OBSIDIAN_VAULT_PATH=%q\n' "$OBSIDIAN_VAULT_PATH" >>"$CLAUDE_ENV_FILE"
