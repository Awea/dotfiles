#!/usr/bin/env bash
# SessionStart hook: warn the user when ~/.claude/settings.json is not the link to
# claude/settings.json of the dotfiles. A plain file does not get the changes of the
# dotfiles, for example a new hook. The docs of Claude Code do not tell if a write of
# Claude Code (/model, /config) keeps the link.
set -u
live="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
if [ -L "$live" ] && [ -f "$live" ]; then
  case $(readlink "$live") in */claude/settings.json) exit 0 ;; esac
fi
jq -nc --arg m "$live is not the link to claude/settings.json of the dotfiles, so the dotfiles changes do not apply. Run make links in the dotfiles: it keeps the old file as settings.json.before-dotfiles-<date>." '{systemMessage: $m}'
