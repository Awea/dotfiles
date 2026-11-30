# shellcheck shell=sh
# The Obsidian vault of this machine, for the obsidian-second-brain plugin and the board
# scripts. Source this file: it exports OBSIDIAN_VAULT_PATH when it is not set.
# claude/config.zsh, the vault_path function of the board-orchestrator lib.sh and the
# SessionStart hook claude/hooks/session-env.sh read it.
if [ -z "${OBSIDIAN_VAULT_PATH:-}" ]; then
  if [ "$(uname)" = Darwin ]; then
    OBSIDIAN_VAULT_PATH="$HOME/.syncthing/second-brain"
  else
    OBSIDIAN_VAULT_PATH="$HOME/Dropbox/documents/second-brain"
  fi
  export OBSIDIAN_VAULT_PATH
fi
