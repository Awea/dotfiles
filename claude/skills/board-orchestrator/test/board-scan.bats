#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
# Tests for board-scan.sh. A fake vault and fake repos in the test folder.

setup() {
  PLUGIN_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  # inbox_host reads the no-inbox file in XDG_CONFIG_HOME: keep the tests off the real one.
  export XDG_CONFIG_HOME="$HOME/.config"
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V="$OBSIDIAN_VAULT_PATH"
  mkdir -p "$HOME" "$V/Boards" "$V/Tasks" "$V/Projects"
}

# Write a board with cards in each column, the task notes, the project notes and repos.
make_board() {
  local repo_a="$BATS_TEST_TMPDIR/repo-a" repo_b="$BATS_TEST_TMPDIR/repo-b"
  mkdir -p "$repo_a/.claude" "$repo_b"
  printf '{"permissions":{"allow":["Bash(git push*)"]}}\n' >"$repo_a/.claude/settings.local.json"
  printf '{"permissions":{"allow":["Read","Bash(git status)"]}}\n' >"$repo_a/.claude/settings.readonly.json"
  printf -- '---\ntype: project\nrepo: %s\n---\n# A\n' "$repo_a" >"$V/Projects/alpha.md"
  mkdir -p "$HOME/code"
  ln -s "$repo_b" "$HOME/code/repo-b"
  printf -- '---\nrepo: "~/code/repo-b"\n---\n# B\n' >"$V/Projects/beta.md"
  printf -- '---\nmode: auto\n---\n## Prompt\n\n~~~\nRun.\n~~~\n' >"$V/Tasks/Tilde task.md"
  printf -- '---\ntype: task\nmode: auto\nrecurrence: 1d\n---\n# Check\n\n## Prompt\n\n```\nRun the check.\n```\n\n## Runs\n' >"$V/Tasks/Daily check.md"
  printf -- '---\ntype: task\n---\n# Other\n\n## Notes\n\n```\nnot a prompt\n```\n' >"$V/Tasks/Other task.md"
  cat >"$V/Boards/main.md" <<'EOF'
---
kanban-plugin: board
---

## 📥 Backlog

- [ ] 🟢 🔁 **[alpha] Daily check** @{2000-01-01}
	Last run ok. [[Tasks/Daily check|the check]] [[Projects/alpha]]
- [ ] 🟡 **[beta] Later work** @{2999-01-01}
	[[Tasks/Other task#Notes]] [[Projects/beta]]
- [ ] **No date and no link**

## 📋 This Week

- [ ] 🔴 **[beta] Someone else** owner: someone, more · waits for the user
	[[Tasks/Missing note]] [[Projects/beta]]

## 🔨 In Progress

- [ ] 🟡 **[alpha] Running**
	Started. [[Projects/alpha]]
- [ ] 🟠 **[beta] Two lines**
	First line, owner: someone
	Second line [[Tasks/Tilde task]] [[Projects/beta]]

## ⏳ Waiting On

- [x] 🟢 **[alpha] Checked waiting**
	Done but here.

## ✅ Done

- [x] 🟡 **[alpha] Finished** ✅ 2026-01-01
	Result.
- [x] 🟡 **[alpha] Older** ✅ 2025-01-01

## Odd column
- [ ] **Lost card**
EOF
}

# Print output line $1 (from 0) of the last run.
line() { printf '%s\n' "${lines[$1]}"; }

@test "board-scan rules prints only the wanted sections of _CLAUDE.md" {
  cat >"$V/_CLAUDE.md" <<'EOF'
# Manual

## Section 0 - First rule
keep A
## Section 0.5 - Other
drop B
## Frontmatter Requirements
keep C
## Folder Map
drop D
## Do Not Touch
keep E
EOF
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" rules
  [ "$status" -eq 0 ]
  [ "$(grep -c keep <<<"$output")" -eq 3 ]
  [ "$(grep -c drop <<<"$output")" -eq 0 ]
  [ "$(grep -c 'Section 0.5' <<<"$output")" -eq 0 ]
  [ "$(grep -c '^# Manual' <<<"$output")" -eq 0 ]
  [ "${lines[0]}" = '## Section 0 - First rule' ]
}

@test "board-scan rules prints nothing when _CLAUDE.md is missing" {
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" rules
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the skill folder links board-scan.sh" {
  [ "$(readlink -f "$PLUGIN_DIR/../../../claude/skills/board-orchestrator/board-scan.sh")" = "$PLUGIN_DIR/board-scan.sh" ]
}

@test "board-scan prompt prints only the prompt block of a task note, not its runs" {
  make_board
  printf '### 2026-01-01\n\nOld run report.\n' >>"$V/Tasks/Daily check.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" prompt "Tasks/Daily check.md"
  [ "$status" -eq 0 ]
  [ "$output" = 'Run the check.' ]
}

@test "board-scan prompt reads a tilde fence" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" prompt "Tasks/Tilde task.md"
  [ "$status" -eq 0 ]
  [ "$output" = 'Run.' ]
}

@test "board-scan prompt exits 1 for a task note with no prompt block" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" prompt "Tasks/Other task.md"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"no prompt block"* ]]
}

@test "board-scan prompt exits 2 for a missing task note" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" prompt "Tasks/Missing note.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no task note"* ]]
}

# Write 2 phone messages to the inbox of the vault, and a second board with its own project.
make_inbox() {
  mkdir -p "$V/_inbox"
  printf 'check the PR 1219 against the backend\n' >"$V/_inbox/2026-11-04-173424.md"
  printf 'buy milk\nand eggs\n' >"$V/_inbox/2026-11-05-081500.md"
  cat >"$V/Boards/other.md" <<'BOARD'
---
kanban-plugin: board
---

## 📥 Backlog

- [ ] 🟢 **[gamma] Work** [[Projects/gamma]]
- [ ] 🟢 **[gamma] More work**
	[[Projects/gamma|g]] [[Projects/delta#Notes]]
BOARD
  printf '# Not a board\n[[Projects/omega]]\n' >"$V/Boards/notes.md"
}

@test "each phone message in the inbox shows with its file and its text, oldest first" {
  make_board
  make_inbox
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "$(line 0 | jq -c '[.file, .text, .truncated]')" = '["_inbox/2026-11-04-173424.md","check the PR 1219 against the backend\n",false]' ]
  [ "$(line 1 | jq -r .file)" = '_inbox/2026-11-05-081500.md' ]
  [ "$(line 1 | jq -r .text)" = $'buy milk\nand eggs' ]
}

@test "a computer with no-inbox lists no phone message, and keeps the projects of each board" {
  make_board
  make_inbox
  mkdir -p "$HOME/.config/board-orchestrator"
  : >"$HOME/.config/board-orchestrator/no-inbox"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(line 0 | jq .inbox)" = 0 ]
  [ "$(line 0 | jq '.boards | length')" -gt 0 ]
}

@test "the inbox summary gives the count and the projects of each board" {
  make_board
  make_inbox
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(line 2 | jq -c .)" = '{"inbox":2,"boards":{"main":["Projects/alpha","Projects/beta"],"other":["Projects/delta","Projects/gamma"]}}' ]
}

@test "the inbox summary skips a Syncthing conflict copy of a board" {
  make_board
  make_inbox
  cp "$V/Boards/other.md" "$V/Boards/other.sync-conflict-20261204-101010-ABCDEFG.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(line 2 | jq -c '.boards | keys')" = '["main","other"]' ]
}

@test "a Syncthing temp file in the inbox is not a message" {
  make_board
  make_inbox
  printf 'half written\n' >"$V/_inbox/.syncthing.2026-11-05-090000.md.tmp"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(line 2 | jq .inbox)" -eq 2 ]
  [[ "$output" != *'half written'* ]]
}

@test "a long phone message is cut at 2000 characters" {
  make_board
  mkdir -p "$V/_inbox"
  head -c 2500 /dev/zero | tr '\0' 'a' >"$V/_inbox/2026-11-05-100000.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq '.text | length')" -eq 2000 ]
  [ "$(line 0 | jq .truncated)" = true ]
}

@test "a vault with no inbox folder gives only the summary" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(line 0 | jq .inbox)" -eq 0 ]
}

@test "the inbox summary lists a project with a home board under that board only" {
  make_board
  make_inbox
  printf -- '---\nboard: [[Boards/other]]\n---\n' >"$V/Projects/beta.md"
  printf -- '---\nboard: other\n---\n' >"$V/Projects/zeta.md"
  printf -- '---\nboard: main\n---\n' >"$V/Projects/delta.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(line 2 | jq -c .boards)" = '{"main":["Projects/alpha","Projects/delta"],"other":["Projects/beta","Projects/gamma","Projects/zeta"]}' ]
}

@test "board-scan home prints the home board of a project, in each name form" {
  printf -- '---\nboard: [[Boards/perso]]\n---\n' >"$V/Projects/dotfiles.md"
  for p in dotfiles Projects/dotfiles Projects/dotfiles.md '[[Projects/dotfiles]]'; do
    run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" home "$p"
    [ "$status" -eq 0 ]
    [ "$output" = perso ]
  done
}

@test "board-scan home prints nothing for a project with no home board or no note" {
  printf -- '---\ntype: project\n---\n' >"$V/Projects/free.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" home free
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" home missing
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" home
  [ "$status" -eq 2 ]
}
