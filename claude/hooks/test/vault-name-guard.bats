#!/usr/bin/env bats
# Tests for claude/hooks/vault-name-guard.sh.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../vault-name-guard.sh"
SETTINGS="$BATS_TEST_DIRNAME/../../settings.json"

setup() {
  # macOS puts TMPDIR under /var, a link to /private/var.
  tmp=$(cd -P "$BATS_TEST_TMPDIR" && pwd)
  export OBSIDIAN_VAULT_PATH="$tmp/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Dev Logs" "$OBSIDIAN_VAULT_PATH/Ideas"
}

# write PATH [TOOL] [CWD]: run the hook on a Write call (or TOOL) of PATH.
write() {
  local json
  json=$(jq -cn --arg p "$1" --arg t "${2:-Write}" --arg c "${3:-$BATS_TEST_TMPDIR}" \
    '{tool_name: $t, cwd: $c, tool_input: {file_path: $p, content: "x"}}')
  run bash "$SCRIPT" <<<"$json"
}

refused() {
  [ "$status" -eq 2 ] || { echo "status $status, output: $output"; return 1; }
  [[ "$output" == *"$1"* ]] || { echo "output: $output"; return 1; }
}

passed() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ -z "$output" ] || { echo "output: $output"; return 1; }
}

@test "refuses a dev log name with a slash, which makes a folder" {
  write "$OBSIDIAN_VAULT_PATH/Dev Logs/2026-10-16 - shop (PR 906, m/clan bot-token option).md"
  refused 'Dev Logs'
}

@test "refuses a note name with #, :, ^, [, ], | or a backslash" {
  for c in '#' ':' '^' '[' ']' '|' '\'; do
    write "$OBSIDIAN_VAULT_PATH/Dev Logs/2026-10-16 - shop (issue ${c}912).md"
    refused "2026-10-16 - shop (issue ${c}912).md" || { echo "char $c"; return 1; }
    write "$OBSIDIAN_VAULT_PATH/Ideas/Idea ${c} x.md"
    refused "Idea ${c} x.md" || { echo "char $c"; return 1; }
  done
}

@test "refuses a relative path from the vault" {
  write 'Dev Logs/2026-12-14 - dotfiles (issue #12).md' Write "$OBSIDIAN_VAULT_PATH"
  refused '#'
}

@test "refuses a path through the real folder of a vault link" {
  ln -s "$OBSIDIAN_VAULT_PATH" "$tmp/link"
  OBSIDIAN_VAULT_PATH="$tmp/link" \
    write "$tmp/vault/Dev Logs/2026-12-14 - dotfiles: x.md"
  refused ':'
}

@test "refuses a path through a link to a parent folder of the vault" {
  ln -s "$tmp" "$tmp/parent"
  write "$tmp/parent/vault/Dev Logs/2026-12-14 - dotfiles (m/clan).md"
  refused 'Dev Logs'
}

@test "refuses a dev log subfolder in a path with a ./ part" {
  write './Dev Logs/2026-12-14 - a (m/clan).md' Write "$OBSIDIAN_VAULT_PATH"
  refused 'Dev Logs'
  write "$OBSIDIAN_VAULT_PATH/./Dev Logs/2026-12-14 - a (m/clan).md"
  refused 'Dev Logs'
}

@test "passes a clean dev log name and a note in a vault subfolder" {
  write "$OBSIDIAN_VAULT_PATH/Dev Logs/2026-10-16 - shop (PR 906, m-clan bot-token option).md"
  passed
  write "$OBSIDIAN_VAULT_PATH/Projects/shop/Tasks/Task 12.md"
  passed
}

@test "passes a file out of the vault and a tool that is not Write" {
  write "$tmp/other/Dev Logs/a/b #1.md"
  passed
  write "$OBSIDIAN_VAULT_PATH/Dev Logs/2026-10-16 - a #1.md" Edit
  passed
}

@test "passes a bad input" {
  run bash "$SCRIPT" <<<'not json'
  passed
}

@test "settings.json runs the hook before a Write" {
  jq -e '.hooks.PreToolUse[] | select(.matcher == "^Write$") | .hooks[].command
    | select(contains("vault-name-guard.sh"))' "$SETTINGS" >/dev/null
}
