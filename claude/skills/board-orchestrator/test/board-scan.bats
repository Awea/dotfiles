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

# Write the board long.md with one card whose context line is longer than 200 characters
# and ends with the links of the card.
long_board() {
  local text
  text=$(printf 'x%.0s' $(seq 1 240))
  printf -- '---\nkanban-plugin: board\n---\n\n## ⏳ Waiting On\n\n- [ ] 🟡 **[alpha] Long card**\n\t%s [[Tasks/Daily check]] [[Projects/alpha]]\n- [ ] 🟢 **[alpha] Short card**\n\tShort. [[Projects/alpha]]\n' "$text" >"$V/Boards/long.md"
}

# Print output line $1 (from 0) of the last run.
line() { printf '%s\n' "${lines[$1]}"; }

@test "board-scan cards prints one line for each card of the open columns and a summary" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 8 ]
  [ "$(line 7 | jq -c '[.done, .board, .today, .other]')" = "$(jq -cn --arg t "$(date +%F)" '[2, "main", $t, 1]')" ]
  [[ "$stderr" == *"Odd column"* ]]
  [ "$(line 0 | jq -r .column)" = '📥 Backlog' ]
  [ "$(line 3 | jq -r .column)" = '📋 This Week' ]
  [ "$(line 4 | jq -r .column)" = '🔨 In Progress' ]
  [ "$(line 5 | jq -r .column)" = '🔨 In Progress' ]
  [ "$(line 6 | jq -r .column)" = '⏳ Waiting On' ]
}

# Write the board timed.md with planned times (@@{HH:MM}).
timed_board() {
  cat >"$V/Boards/timed.md" <<'EOF'
---
kanban-plugin: board
---

## 📥 Backlog

- [ ] **Timed** @{2026-12-03} @@{09:00}
- [ ] **Bad time** @{2026-12-03} @@{9:00}
- [ ] **Time only** @@{09:00}
- [ ] **Late** @{2026-12-02} @@{23:00}
- [ ] **Tomorrow** @{2026-12-04} @@{00:00}
EOF
}

@test "board-scan cards reads the @@{HH:MM} time of a card" {
  timed_board
  BOARD_SCAN_NOW="2026-12-03 08:59" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards timed
  [ "$status" -eq 0 ]
  [ "$(head -n 3 <<<"$output" | jq -s -c 'map([.time, .due])')" = '[["09:00",null],[null,true],["09:00",true]]' ]
  [ "$(line 5 | jq -r .today)" = 2026-12-03 ]
}

@test "a card of today with a time is due from that time" {
  timed_board
  BOARD_SCAN_NOW="2026-12-03 09:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards timed
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c '[.title, .due]')" = '["Timed",true]' ]
}

@test "a card of an earlier date with a time is due, and a card of a later date is not" {
  timed_board
  BOARD_SCAN_NOW="2026-12-03 00:01" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards timed
  [ "$status" -eq 0 ]
  [ "$(line 3 | jq -c '[.title, .time, .due]')" = '["Late","23:00",true]' ]
  [ "$(line 4 | jq -c '[.title, .time, .due]')" = '["Tomorrow","00:00",null]' ]
}

@test "board-scan card gives the exact title and context lines" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "daily check"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -r .line)" -eq 7 ]
  [ "$(line 0 | jq -r .title_line)" = "$(sed -n 7p "$V/Boards/main.md")" ]
  [ "$(line 0 | jq -r .context_line)" = "$(sed -n 8p "$V/Boards/main.md")" ]
  [ "$(line 0 | jq -r .context_line)" = $'\tLast run ok. [[Tasks/Daily check|the check]] [[Projects/alpha]]' ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "no date"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -r .context_line)" = '' ]
  [ "$(line 0 | jq .task)" = null ]
  [ "$(line 0 | jq -r .line)" -eq 11 ]
}

@test "the full scan has no card text, task path or repo fields, and no null or false field" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -r .line)" -eq 7 ]
  [ "$(head -n 7 <<<"$output" | jq -s -c '[.[] | keys[]] | unique - ["checked","column","context_long","date","due","line","links","mode","owner","priority","project","prompt","recurrence","recurring","time","title","waits"]')" = '[]' ]
  [ "$(head -n 7 <<<"$output" | jq -s -c '[.[] | .[] | select(. == null or . == false)]')" = '[]' ]
  [ "$(line 2 | jq -c .)" = '{"column":"📥 Backlog","line":11,"title":"No date and no link","due":true}' ]
}

# A real card line of the full scan has about 180 characters. These have about 275.
@test "a board of 100 cards with a task note, a waits text and long text fits in the 30000 characters of the Bash tool" {
  make_board
  local i title text
  text=$(printf 'z%.0s' $(seq 1 300))
  {
    printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n'
    for i in $(seq 1 100); do
      title="[alpha] Card $i with a title of a usual length for a board task of this user, $i"
      printf -- '- [ ] 🟡 **%s** · waits for the PR %s deploy\n\t%s [[Tasks/Daily check]] [[Projects/alpha]]\n' "$title" "$i" "$text"
    done
  } >"$V/Boards/big.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards big
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 101 ]
  [ "$(printf '%s' "$output" | wc -m)" -lt 30000 ]
}

@test "board-scan cards parses the title line fields" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c '[.checked, .priority, .recurring, .date, .due, .title]')" = '[null,"🟢",true,"2000-01-01",true,"[alpha] Daily check"]' ]
  [ "$(line 1 | jq -c '[.priority, .recurring, .date, .due]')" = '["🟡",null,"2999-01-01",null]' ]
  [ "$(line 2 | jq -c '[.priority, .date, .due, .project, .owner, .waits]')" = '[null,null,true,null,null,null]' ]
  [ "$(line 3 | jq -c '[.priority, .owner, .waits]')" = '["🔴","someone","the user"]' ]
  [ "$(line 6 | jq -c '.checked')" = true ]
  [ "$(line 5 | jq -c '[.priority, .owner]')" = '["🟠","someone"]' ]
}

@test "board-scan cards reads the task note, and gives the repo of each project on the summary line" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c '[.mode, .recurrence, .prompt, .project]')" = '["auto","1d",true,"Projects/alpha.md"]' ]
  [ "$(line 1 | jq -c '[.mode, .recurrence, .prompt, .project]')" = '[null,null,null,"Projects/beta.md"]' ]
  [ "$(line 7 | jq -c .projects)" = "$(jq -cn --arg a "$BATS_TEST_TMPDIR/repo-a" --arg b "$HOME/code/repo-b" '{"Projects/alpha.md": {repo: $a, policy: "allow", readonly: 2}, "Projects/beta.md": {repo: $b, policy: "missing", readonly: 0}}')" ]
}

@test "board-scan card gives the task note and the repo of the card" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "daily check"
  [ "$(line 0 | jq -c '[.task, .task_exists, .mode, .recurrence, .prompt]')" = '["Tasks/Daily check.md",true,"auto","1d",true]' ]
  [ "$(line 0 | jq -c '[.project, .repo, .policy, .readonly]')" = "$(jq -cn --arg r "$BATS_TEST_TMPDIR/repo-a" '["Projects/alpha.md",$r,"allow",2]')" ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "later work"
  [ "$(line 0 | jq -c '[.task, .task_exists, .mode, .recurrence, .prompt]')" = '["Tasks/Other task.md",true,null,null,false]' ]
  [ "$(line 0 | jq -c '[.repo, .policy, .readonly]')" = "$(jq -cn --arg r "$HOME/code/repo-b" '[$r,"missing",0]')" ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "someone else"
  [ "$(line 0 | jq -c '[.task, .task_exists]')" = '["Tasks/Missing note.md",false]' ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "running"
  [ "$(line 0 | jq -c '[.task, .project, .policy]')" = '[null,"Projects/alpha.md","allow"]' ]
}

@test "a project with no repo folder has repo null on the summary line" {
  make_board
  printf -- '---\ntype: project\n---\n# Gamma\n' >"$V/Projects/gamma.md"
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] **[gamma] Work**\n\t[[Projects/gamma]]\n- [ ] **[delta] Work**\n\t[[Projects/delta]]\n' >"$V/Boards/norepo.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards norepo
  [ "$status" -eq 0 ]
  [ "$(line 2 | jq -c .projects)" = '{"Projects/delta.md":{"repo":null},"Projects/gamma.md":{"repo":null}}' ]
}

@test "board-scan cards gives policy invalid for a settings file that is not JSON" {
  make_board
  printf '{bad\n' >"$BATS_TEST_TMPDIR/repo-a/.claude/settings.json"
  printf '{bad\n' >"$BATS_TEST_TMPDIR/repo-a/.claude/settings.readonly.json"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 7 | jq -c '.projects["Projects/alpha.md"] | [.policy, .readonly]')" = '["invalid",0]' ]
}

@test "board-scan cards exits 2 with no board, no vault or no kanban line" {
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards nothing
  [ "$status" -eq 2 ]
  [[ "$stderr" == *nothing* ]]
  printf '# Not a board\n\n## 📥 Backlog\n\n- [ ] **x**\n' >"$V/Boards/plain.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards plain
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  unset OBSIDIAN_VAULT_PATH
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards plain
  [ "$status" -eq 2 ]
}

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

@test "board-scan card keeps a context of more lines and reads its links" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "two lines"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -r .title_line)" = "$(sed -n 22p "$V/Boards/main.md")" ]
  [ "$(line 0 | jq -r .context_line)" = "$(sed -n 23,24p "$V/Boards/main.md")" ]
  [ "$(line 0 | jq -c '[.task, .mode, .prompt, .project]')" = '["Tasks/Tilde task.md","auto",true,"Projects/beta.md"]' ]
  [ "$(line 0 | jq -r .repo)" = "$HOME/code/repo-b" ]
}

@test "board-scan cards gives the board layout on the summary line" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 7 | jq -c '.blank_after')" = '{"📥 Backlog":true,"📋 This Week":true,"🔨 In Progress":true,"⏳ Waiting On":true,"✅ Done":true}' ]
  [ "$(line 7 | jq -r .done_top.title_line)" = "$(grep -F 'Finished' "$V/Boards/main.md")" ]
  [ "$(line 7 | jq -r .done_top.context_line)" = $'\tResult.' ]
  printf -- '---\nkanban-plugin: board\n---\n## 📥 Backlog\n- [ ] **a**\n## ✅ Done\n' >"$V/Boards/tight.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards tight
  [ "$status" -eq 0 ]
  [ "$(line 1 | jq -c '[.blank_after["📥 Backlog"], .blank_after["✅ Done"], .done_top, .other]')" = '[false,false,null,0]' ]
}

@test "board-scan cards gives readonly 0 for a read-only file with more JSON documents" {
  make_board
  printf '{"permissions":{"allow":["a"]}}\n{"permissions":{"allow":["b"]}}\n' >"$BATS_TEST_TMPDIR/repo-a/.claude/settings.readonly.json"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 8 ]
  [ "$(line 7 | jq -c '.projects["Projects/alpha.md"] | [.policy, .readonly]')" = '["allow",0]' ]
}

@test "board-scan cards gives policy allow for a repo set by dispatch policy-set allow" {
  make_board
  rm "$BATS_TEST_TMPDIR/repo-a/.claude/settings.local.json"
  git init -q "$BATS_TEST_TMPDIR/repo-a"
  git -C "$BATS_TEST_TMPDIR/repo-a" remote add origin git@github.com:o/r.git
  run bash "$PLUGIN_DIR/dispatch.sh" policy-set "$BATS_TEST_TMPDIR/repo-a" allow
  [ "$status" -eq 0 ]
  [ "$(jq '.permissions.deny | length' "$BATS_TEST_TMPDIR/repo-a/.claude/settings.local.json")" -eq 4 ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line 7 | jq -r '.projects["Projects/alpha.md"].policy')" = allow ]
}

@test "board-scan card prints only the cards whose title has the text, in any case" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "[ALPHA] run"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(line 0 | jq -r .title)" = '[alpha] Running' ]
  [ "$(line 0 | jq -r .column)" = '🔨 In Progress' ]
  [ "$(line 0 | jq -r .context_line)" = $'\tStarted. [[Projects/alpha]]' ]
}

@test "board-scan card gives the same fields as cards for that card, and more" {
  make_board
  bash "$PLUGIN_DIR/board-scan.sh" cards main | jq -c 'select(.title == "[beta] Two lines")' >"$BATS_TEST_TMPDIR/all"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "two lines"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c --slurpfile all "$BATS_TEST_TMPDIR/all" '. as $card | $all[0] | to_entries | map(select($card[.key] != .value))')" = '[]' ]
  [ "$(line 0 | jq -r .context_line)" != null ]
}

@test "board-scan card prints nothing when no title has the text" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "no such card"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(line 0 | jq -r .board)" = main ]
}

@test "board-scan card with no text gives the usage" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"card BOARD TEXT"* ]]
}

@test "board-scan find gives the cards whose context line has the text, also in Done" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main "RESULT"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(line 0 | jq -r .column)" = '✅ Done' ]
  [ "$(line 0 | jq -r .match)" = context ]
  [ "$(line 0 | jq -r .title_line)" = '- [x] 🟡 **[alpha] Finished** ✅ 2026-01-01' ]
  [ "$(line 0 | jq -r .context_line)" = $'\tResult.' ]
  [ "$(line 0 | jq -r .line)" = "$(grep -n 'Finished' "$V/Boards/main.md" | cut -d: -f1)" ]
  [ "$(line 1 | jq -c '[.board, .found, .done]')" = '["main",1,2]' ]
}

@test "board-scan find gives a Done card by its title, with the same fields as card" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main "[alpha] older"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(line 0 | jq -c '[.column, .title, .match, .checked, .context_line]')" = '["✅ Done","[alpha] Older","title",true,""]' ]
  bash "$PLUGIN_DIR/board-scan.sh" card main "two lines" | head -1 >"$BATS_TEST_TMPDIR/card"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main "two lines"
  [ "$(line 0 | jq -c --slurpfile c "$BATS_TEST_TMPDIR/card" '(keys - ["match"]) == ($c[0] | keys) and (del(.match) == $c[0])')" = true ]
}

@test "board-scan find puts the title matches first, then the context matches" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main "beta"
  [ "$status" -eq 0 ]
  # The title lines of Later work, Someone else and Two lines have the text.
  [ "$(sed '$d' <<<"$output" | jq -r .match | uniq -c | awk '{print $2 $1}' | paste -sd ' ' -)" = 'title3' ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main "owner:"
  [ "$(sed '$d' <<<"$output" | jq -c '[.title, .match]' | paste -sd ' ' -)" = '["[beta] Someone else","title"] ["[beta] Two lines","context"]' ]
  # A context match above a title match on the board comes after it.
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] **[alpha] First**\n\tAbout the cache.\n\n## ✅ Done\n\n- [x] **[alpha] Cache fix**\n' >"$V/Boards/order.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find order "cache"
  [ "$status" -eq 0 ]
  [ "$(sed '$d' <<<"$output" | jq -c '[.title, .match]' | paste -sd ' ' -)" = '["[alpha] Cache fix","title"] ["[alpha] First","context"]' ]
}

@test "board-scan find prints at most 10 cards, and found gives all of them" {
  make_board
  {
    printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n'
    printf -- '- [ ] 🟡 **[alpha] Open card**\n\tFrom the retro.\n'
    printf -- '\n## ✅ Done\n\n'
    for i in $(seq 1 12); do
      printf -- '- [x] 🟡 **[alpha] Retro card %s** ✅ 2026-01-01\n\tDone.\n' "$i"
    done
  } >"$V/Boards/many.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find many "retro"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 11 ]
  [ "$(line 0 | jq -r .title)" = '[alpha] Retro card 1' ]
  [ "$(line 9 | jq -r .title)" = '[alpha] Retro card 10' ]
  [ "$(line 10 | jq -c '[.found, .done]')" = '[13,12]' ]
}

@test "board-scan find with no text or an empty text gives the usage" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"find BOARD TEXT"* ]]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" find main ''
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"find BOARD TEXT"* ]]
}

# A board for like: open cards, Done cards of the last 7 days in both date forms, and an
# old Done card.
make_dup_board() {
  cat >"$V/Boards/dup.md" <<'EOF'
---
kanban-plugin: board
---

## 📥 Backlog

- [ ] 🟢 **[orchard] Answer: why is the reward probe model low now**
	From the inbox.
- [ ] 🟡 **[alpha] Unrelated garden work**

## ⏳ Waiting On

- [ ] 🟢 **[alpha] Paint the fence of the shed**

## ✅ Done

- [x] 🟢 **[orchard] Answer: is the reward probe model reward only $5 now?** ✅ 2026-12-02
	Done.
- [x] ~~🟢 **[orchard] Answer: polls of the venue chart drop**~~ ✅ Dec 2
- [x] 🟢 **[alpha] Build the shadow profile cache layer** ✅ 2026-11-20
EOF
}

@test "board-scan like names a Done card of the last 7 days with the same rare words" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'Answer: why did the reward probe model drop'
  [ "$status" -eq 0 ]
  [ "$output" = '«[orchard] Answer: is the reward probe model reward only $5 now?» (Done 2026-12-02)' ]
}

@test "board-scan like reads a Done date with a month name and no year" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup '[orchard] Answer: the venue chart polls'
  [ "$status" -eq 0 ]
  [ "$output" = '«[orchard] Answer: polls of the venue chart drop» (Done 2026-12-02)' ]
}

@test "board-scan like takes the year before for a month name date after today" {
  make_dup_board
  sed -i.bak 's/✅ Dec 2/✅ Dec 30/' "$V/Boards/dup.md"
  BOARD_SCAN_NOW="2027-01-02 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup '[orchard] Answer: the venue chart polls'
  [ "$status" -eq 0 ]
  [ "$output" = '«[orchard] Answer: polls of the venue chart drop» (Done 2026-12-30)' ]
}

@test "board-scan like names an open card with its column" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'Paint the shed fence again'
  [ "$status" -eq 0 ]
  [ "$output" = '«[alpha] Paint the fence of the shed» (⏳ Waiting On)' ]
}

@test "board-scan like names no Done card older than 7 days" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'Build the shadow profile cache'
  [ "$status" -eq 0 ]
  [ "$output" = '' ]
}

@test "board-scan like names no card for one shared word or stop words only" {
  make_dup_board
  # fence alone scores 0.5 against the fence card: only the 2 word rule stops it.
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'The fence'
  [ "$status" -eq 0 ]
  [ "$output" = '' ]
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'Why is it now'
  [ "$status" -eq 0 ]
  [ "$output" = '' ]
}

@test "board-scan like takes a plural, ed or ing form and a final e as the same word" {
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] **[alpha] Fix the cache message issue**\n- [ ] **[alpha] Update the switchboard status page**\n- [ ] **[alpha] Unrelated garden work**\n- [ ] **[alpha] Fix the boxes**\n' >"$V/Boards/stem.md"
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like stem 'Fixed a box'
  [ "$status" -eq 0 ]
  [ "$output" = '«[alpha] Fix the boxes» (📥 Backlog)' ]
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like stem 'Fix the cached messages issues'
  [ "$status" -eq 0 ]
  [ "$output" = '«[alpha] Fix the cache message issue» (📥 Backlog)' ]
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like stem 'Updates to switchboard statuses page'
  [ "$status" -eq 0 ]
  [ "$output" = '«[alpha] Update the switchboard status page» (📥 Backlog)' ]
}

@test "board-scan like names a card with the exact title of the new card" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup '[alpha] Unrelated garden work'
  [ "$status" -eq 0 ]
  [ "$output" = '«[alpha] Unrelated garden work» (📥 Backlog)' ]
}

@test "board-scan like skips the card of the title SKIP and names the next best card" {
  make_dup_board
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup 'Answer: why did the reward probe model drop' '[orchard] Answer: is the reward probe model reward only $5 now?'
  [ "$status" -eq 0 ]
  [ "$output" = '«[orchard] Answer: why is the reward probe model low now» (📥 Backlog)' ]
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] **Answer: the C:\\temp\\new path of the backup tool**\n' >"$V/Boards/slash.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like slash 'Answer: the backup tool path' 'Answer: the C:\temp\new path of the backup tool'
  [ "$status" -eq 0 ]
  [ "$output" = '' ]
}

@test "board-scan like with no title gives the usage, and exit 2 for no board" {
  make_dup_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like dup
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"like BOARD TITLE"* ]]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" like nope 'A title here'
  [ "$status" -eq 2 ]
}

@test "board-scan card and cards give no Done card and no found field" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "finished"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(line 0 | jq 'has("found")')" = false ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(sed '$d' <<<"$output" | jq -s -c 'map(select(.column == "✅ Done")) | length')" = 0 ]
  [ "$(tail -1 <<<"$output" | jq 'has("found")')" = false ]
}

@test "board-scan card with an empty text gives the full line of each card of the open columns" {
  # The triage worker gets the exact text of each card, to name it in a change.
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main ''
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 8 ]
  [ "$(line 0 | jq -r .title_line)" = '- [ ] 🟢 🔁 **[alpha] Daily check** @{2000-01-01}' ]
  [ "$(line 5 | jq -r .context_line)" = $'\tFirst line, owner: someone\n\tSecond line [[Tasks/Tilde task]] [[Projects/beta]]' ]
  [ "$(line 2 | jq -c '[has("task"), has("repo"), .context_line]')" = '[true,true,""]' ]
  [ "$(line 7 | jq -r .board)" = main ]
}

@test "board-scan card ends with the same summary line as cards, after a user edit" {
  make_board
  # The user removes the blank line after the Done heading in Obsidian.
  awk '!(p && /^$/) { print } { p = ($0 == "## ✅ Done") }' "$V/Boards/main.md" >"$BATS_TEST_TMPDIR/b"
  mv "$BATS_TEST_TMPDIR/b" "$V/Boards/main.md"
  bash "$PLUGIN_DIR/board-scan.sh" cards main | tail -1 >"$BATS_TEST_TMPDIR/all"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "running"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "$(cat "$BATS_TEST_TMPDIR/all")" ]
  [ "$(line 1 | jq -r '.blank_after["✅ Done"]')" = false ]
  [ "$(line 1 | jq -r .done_top.title_line)" = '- [x] 🟡 **[alpha] Finished** ✅ 2026-01-01' ]
}

@test "the full scan marks a long card" {
  make_board
  long_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards long
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq .context_long)" = true ]
  [ "$(line 1 | jq .context_long)" = null ]
}

@test "the scan reads the links at the end of a long card" {
  make_board
  long_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards long
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c '[.mode, .prompt, .project]')" = '["auto",true,"Projects/alpha.md"]' ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card long "long card"
  [ "$(line 0 | jq -c '[.task, .task_exists]')" = '["Tasks/Daily check.md",true]' ]
}

@test "a context line of 200 characters after its tab is not long" {
  make_board
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[alpha] Full card**\n\t%s\n' "$(printf 'y%.0s' $(seq 1 200))" >"$V/Boards/long.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card long "full card"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq .context_long)" = false ]
  [ "$(line 0 | jq -r .context_line)" = "$(sed -n 8p "$V/Boards/long.md")" ]
}

@test "a card with a long task note title is not long when its text without the task and project links fits" {
  make_board
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[alpha] Full card**\n\t%s [[Tasks/%s]] [[Projects/alpha]]\n' "$(printf 'y%.0s' $(seq 1 150))" "$(printf 'z%.0s' $(seq 1 90))" >"$V/Boards/long.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card long "full card"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq .context_long)" = false ]
}

@test "a PR link counts in the length of a card" {
  make_board
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[alpha] Full card**\n\t%s [PR #1](https://example.invalid/%s) [[Projects/alpha]]\n' "$(printf 'y%.0s' $(seq 1 150))" "$(printf 'z%.0s' $(seq 1 60))" >"$V/Boards/long.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card long "full card"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq .context_long)" = true ]
}

@test "the scan of one card gives the full text of a long card, to use as the old text of an edit" {
  make_board
  long_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card long "long card"
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -r .context_line)" = "$(sed -n 8p "$V/Boards/long.md")" ]
  [ "$(line 0 | jq .context_long)" = true ]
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

@test "a card that waits for a PR deploy gives its PR and file links, not its task links" {
  printf -- '---\nkanban-plugin: board\n---\n\n## ⏳ Waiting On\n\n- [ ] 🟡 **[alpha] Check the logs after the deploy** · waits for the [PR #796](https://forge.example/o/r/pull/796) deploy\n\tCount the errors. [plan](file:///home/u/plan.md) [[Tasks/Daily check]] [[Projects/alpha]]\n- [ ] 🟢 **[alpha] No link**\n\tShort. [[Projects/alpha]]\n' >"$V/Boards/links.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards links
  [ "$status" -eq 0 ]
  [ "$(line 0 | jq -c .links)" = '["[PR #796](https://forge.example/o/r/pull/796)","[plan](file:///home/u/plan.md)"]' ]
  [ "$(line 1 | jq -c 'has("links")')" = false ]
}

# The start sections. A fake dispatch.sh prints $D/<cmd>.out and $D/<cmd>.err, and exits
# with $D/<cmd>.code (0 when there is no such file).
fake_dispatch() {
  D="$BATS_TEST_TMPDIR/d"
  mkdir -p "$D"
  cat >"$BATS_TEST_TMPDIR/fake-dispatch" <<'FAKE'
#!/usr/bin/env bash
d="$(dirname "$0")/d"
[ ! -f "$d/$1.out" ] || cat "$d/$1.out"
[ ! -f "$d/$1.err" ] || cat "$d/$1.err" >&2
exit "$(cat "$d/$1.code" 2>/dev/null || echo 0)"
FAKE
  export BOARD_SCAN_DISPATCH="$BATS_TEST_TMPDIR/fake-dispatch"
}

# Print the lines of section $1 of the last start output, with no blank line.
section() {
  awk -v h="== $1 ==" '$0 == h { f = 1; next } /^== .* ==$/ { f = 0 } f && NF' <<<"$output"
}

@test "board-scan start names the likely duplicate of a due card and of a queue card" {
  make_dup_board
  fake_dispatch
  printf '%s\n' '{"id":"20261125-101010-abcdef","from":"acme","instruction":"start","title_line":"- [ ] 🟢 **[alpha] Paint the shed fence**","context_line":"","sent":"x","live":false}' >"$D/queue.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start dup
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks')" = "1. 🟢 [orchard] Answer: why is the reward probe model low now — [$V](file://$V) — read — likely duplicate of «[orchard] Answer: is the reward probe model reward only \$5 now?» (Done 2026-12-02)
2. 🟡 [alpha] Unrelated garden work — no folder
3. 🟢 [alpha] Paint the shed fence — no folder — from acme, to start — likely duplicate of «[alpha] Paint the fence of the shed» (⏳ Waiting On)" ]
}

@test "board-scan due names the likely duplicate of a due card" {
  make_dup_board
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  BOARD_SCAN_NOW="2026-12-03 10:00" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due dup "[orchard] Answer: why is the reward probe model low now"
  [ "$status" -eq 0 ]
  [ "$output" = "== Due board tasks ==
1. 🟢 [orchard] Answer: why is the reward probe model low now — [$V](file://$V) — read — likely duplicate of «[orchard] Answer: is the reward probe model reward only \$5 now?» (Done 2026-12-02)" ]
}

@test "board-scan start prints the due board tasks as the numbered list of rule 4" {
  make_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  local repo="$BATS_TEST_TMPDIR/repo-a"
  [ "$(section 'Due board tasks')" = "1. No date and no link — no folder
2. 🟡 [alpha] Running — [$repo](file://$repo)" ]
}

@test "board-scan start marks a due auto card with no read-only list as a board task" {
  make_board
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[beta] Auto beta**\n\t[[Tasks/Tilde task]] [[Projects/beta]]\n- [ ] 🟢 **[gamma] Auto gamma**\n\t[[Tasks/Tilde task]] [[Projects/gamma]]\n' >"$V/Boards/auto.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start auto
  [ "$status" -eq 0 ]
  local repo="$HOME/code/repo-b"
  [ "$(section 'Due board tasks')" = "1. 🟢 [beta] Auto beta — [$repo](file://$repo) — auto, no read-only list
2. 🟢 [gamma] Auto gamma — no folder — auto, no repo" ]
  [ -z "$(section 'Due automatic tasks')" ]
}

@test "board-scan start lists the due automatic task with its task, repo and prompt" {
  make_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Due automatic tasks')" = "- [alpha] Daily check — task Tasks/Daily check.md — repo $BATS_TEST_TMPDIR/repo-a — prompt yes" ]
}

@test "board-scan start marks a read card in the due list" {
  fake_dispatch
  printf -- '---\nmode: read\n---\n# Q\n' >"$V/Tasks/Question.md"
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[x] Answer a question**\n\t[[Tasks/Question]]\n' >"$V/Boards/read.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start read
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks')" = "1. 🟡 [x] Answer a question — [$V]($(printf 'file://%s' "$V")) — read" ]
}

@test "board-scan due prints the start lines of the given titles only" {
  make_board
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "[alpha] Daily check" "No date and no link"
  [ "$status" -eq 0 ]
  [ "$output" = "== Due automatic tasks ==
- [alpha] Daily check — task Tasks/Daily check.md — repo $BATS_TEST_TMPDIR/repo-a — prompt yes

== Due board tasks ==
1. No date and no link — no folder" ]
}

@test "board-scan due gives no line for a card of a worker of the board, live or not" {
  make_board
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  printf 'block:0000-aaaabbbb\tauto\tmain\t/r\ts1\t/c\tdaily-check\nblock:0000-ccccdddd\ttask\tother\t/r\ts2\t/c\tno-date-and-no-link\n' \
    >"$XDG_STATE_HOME/board-orchestrator-hc/workers"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "[alpha] Daily check" "No date and no link"
  [ "$status" -eq 0 ]
  [ "$output" = "== Due board tasks ==
1. No date and no link — no folder" ]
}

@test "board-scan due gives nothing for a card that waits or is not due" {
  make_board
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "[beta] Someone else" "[beta] Later work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "board-scan due runs no dispatch.sh" {
  make_board
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  printf '#!/usr/bin/env bash\ntouch "%s/ran"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/marker-dispatch"
  BOARD_SCAN_DISPATCH="$BATS_TEST_TMPDIR/marker-dispatch" run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "No date and no link"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "board-scan due with no title gives the usage" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: board-scan.sh due BOARD TITLE..." ]
}

@test "board-scan start lists the cards that wait, with the reason, and the done count" {
  make_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Cards that wait')" = "- [beta] Someone else — waits for the user
- [beta] Two lines — owner someone
Done: 2 cards." ]
}

@test "board-scan start takes an owner claude as no owner" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📋 This Week\n\n- [ ] 🟡 **[x] Mine** owner: Claude\n' >"$V/Boards/own.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start own
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks')" = "1. 🟡 [x] Mine — no folder" ]
}

@test "board-scan start gives each inbox message on one line with its date, and the projects of each board" {
  make_board
  make_inbox
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section Inbox)" = "- _inbox/2026-11-04-173424.md — 2026-11-04 17:34 — check the PR 1219 against the backend
- _inbox/2026-11-05-081500.md — 2026-11-05 08:15 — buy milk and eggs
Projects of each board: main: alpha, beta; other: delta, gamma" ]
}

@test "board-scan start shows a message of this board with its board, and leaves out a message of another board" {
  make_board
  make_inbox
  fake_dispatch
  printf -- '---\nboard: main\n---\nfor main\n' >"$V/_inbox/2026-11-06-090000.md"
  printf -- '---\nboard: other\n---\nfor other\n' >"$V/_inbox/2026-11-06-100000.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [[ "$(section Inbox)" == *"- _inbox/2026-11-06-090000.md — 2026-11-06 09:00 — board main — --- board: main --- for main"* ]]
  [[ "$(section Inbox)" != *2026-11-06-100000* ]]
}

@test "board-scan start shows no Inbox section when each message is of another board" {
  make_board
  fake_dispatch
  mkdir -p "$V/_inbox"
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/other.md"
  printf -- '---\nboard: other\n---\nfor other\n' >"$V/_inbox/2026-11-06-100000.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [[ "$output" != *"== Inbox =="* ]]
}

@test "board-scan start cuts a long inbox message at 100 characters" {
  make_board
  mkdir -p "$V/_inbox"
  printf '%s\n' "$(printf 'a%.0s' $(seq 1 150))" >"$V/_inbox/note.md"
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section Inbox | head -1)" = "- _inbox/note.md — note — $(printf 'a%.0s' $(seq 1 100))…" ]
}

@test "board-scan start prints no empty section, and No due board task. for a board with no due card" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[x] Later** @{2999-01-01}\n' >"$V/Boards/later.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start later
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks')" = "No due board task." ]
  [ "$(section 'Cards that wait')" = "Done: 0 cards." ]
  [[ "$output" != *"== Due automatic tasks =="* ]]
  [[ "$output" != *"== Inbox =="* ]]
  [[ "$output" != *"== Rules =="* ]]
  [[ "$output" != *"== Other headings =="* ]]
}

@test "board-scan start prints the rules of the vault first" {
  make_board
  fake_dispatch
  printf '# Rules\n\n## Section 0 — Read first\nKeep it.\n\n## Other\nNo.\n' >"$V/_CLAUDE.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "== Rules ==" ]
  [ "$(section Rules)" = "## Section 0 — Read first
Keep it." ]
}

@test "board-scan start exits 2 for a missing board" {
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start nope
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no board nope"* ]]
}

@test "board-scan start gives the other headings of the board" {
  make_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Other headings')" = "board-scan: 1 cards under other headings: Odd column" ]
}

@test "board-scan start shows each running worker with its card, status and link, and keeps its card out of the due list" {
  make_board
  fake_dispatch
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"running","status":"working","mode":"task","report_exists":false,"first_line":null,"waits":false}' \
    '{"address":"block:0000-ccccdddd","name":"zzz","status":"idle","mode":"task","report_exists":true,"first_line":"RESULT: WAITS FOR USER","waits":true}' \
    '{"address":"block:0000-eeeeffff","name":"triage-main","status":"working","mode":"triage","report_exists":false,"first_line":null,"waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers')" = "- [alpha] Running — works — [aaaabbbb](renux://block/aaaabbbb)
  report: none · column 🔨 In Progress
- no card: zzz — waits for you — [ccccdddd](renux://block/ccccdddd)
  report: RESULT: WAITS FOR USER
- triage — works — [eeeeffff](renux://block/eeeeffff)
  report: none" ]
  [ "$(section 'Due board tasks')" = "1. No date and no link — no folder" ]
}

@test "board-scan start says No running worker. when no worker runs" {
  make_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers')" = "No running worker." ]
}

@test "board-scan start finds the card of a worker by the slug file, and by a prefix of the name" {
  make_board
  fake_dispatch
  mkdir -p "$HOME/.local/state/board-orchestrator-hc"
  printf 'dc-x\tdaily-check\n' >"$HOME/.local/state/board-orchestrator-hc/cards"
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"two-lines-2","status":"done","mode":"task","report_exists":false,"first_line":null,"waits":false}' \
    '{"address":"block:0000-ccccdddd","name":"dc-x","status":"working","mode":"auto","report_exists":false,"first_line":null,"waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers' | grep '^-')" = "- [beta] Two lines — done — [aaaabbbb](renux://block/aaaabbbb)
- [alpha] Daily check — works — [ccccdddd](renux://block/ccccdddd)" ]
  [ -z "$(section 'Due automatic tasks')" ]
}

@test "board-scan start gives no card for a worker name that matches two cards or only a part of a word" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[x] Fix the login page**\n- [ ] 🟡 **[x] Fix the login form**\n- [ ] 🟡 **[x] Runner**\n' >"$V/Boards/two.md"
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"fix-the-login","status":"working","mode":"task","waits":false}' \
    '{"address":"block:0000-ccccdddd","name":"run","status":"working","mode":"task","waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start two
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers' | grep '^-')" = "- no card: fix-the-login — works — [aaaabbbb](renux://block/aaaabbbb)
- no card: run — works — [ccccdddd](renux://block/ccccdddd)" ]
  [ "$(section 'Due board tasks' | wc -l)" -eq 3 ]
}

@test "board-scan start numbers the closed workers that are not done, and lists the done ones after" {
  make_board
  fake_dispatch
  printf '%s\n' '{"session":"s2","mode":"task","name":"later-work","report_exists":true,"first_line":"RESULT: DONE","done":true}' \
    '{"session":"s1","mode":"task","name":"running","report_exists":true,"first_line":"RESULT: WAITS FOR USER","done":false}' \
    '{"session":"s3","mode":"task","name":"gone","report_exists":false,"first_line":"","done":false}' >"$D/resumable.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Closed workers')" = "1. [alpha] Running — session s1 — report: RESULT: WAITS FOR USER
2. no card: gone — session s3 — report: none
- [beta] Later work — session s2 — done" ]
  [ "$(section 'Due board tasks')" = "3. No date and no link — no folder" ]
}

@test "board-scan start shows a failed dispatch read in its section, and prints the other sections" {
  make_board
  fake_dispatch
  printf 'dispatch: REX_BLOCK is empty. Run this in the board orchestrator.\n' >"$D/workers.err"
  echo 2 >"$D/workers.code"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers')" = "failed: dispatch: REX_BLOCK is empty. Run this in the board orchestrator." ]
  [ "$(section 'Due board tasks' | wc -l)" -eq 2 ]
}

@test "board-scan start adds the queue cards at the end of the due list, with to start only for start" {
  make_board
  fake_dispatch
  printf '%s\n' '{"id":"20261125-101010-abcdef","from":"acme","instruction":"start","title_line":"- [ ] 🟡 **[alpha] Sent card**","context_line":"\tFrom acme. [[Projects/alpha]]","sent":"x","live":false}' \
    '{"id":"20261125-101011-abcdef","from":"orchard","instruction":"save","title_line":"- [ ] 🟢 **[gamma] Saved card**","context_line":"","sent":"x","live":false}' >"$D/queue.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  local repo="$BATS_TEST_TMPDIR/repo-a"
  [ "$(section 'Due board tasks')" = "1. No date and no link — no folder
2. 🟡 [alpha] Running — [$repo](file://$repo)
3. 🟡 [alpha] Sent card — [$repo](file://$repo) — from acme, to start
4. 🟢 [gamma] Saved card — no folder — from orchard" ]
  [ "$(section 'Queue cards')" = "$(jq -c . "$D/queue.out")" ]
}

@test "board-scan start prints the triage line" {
  make_board
  fake_dispatch
  printf 'triage: not due, 6 open cards, limit 100\n' >"$D/triage-check.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section Triage)" = "triage: not due, 6 open cards, limit 100" ]
}

@test "board-scan start keeps the sections in the order of the rules" {
  make_board
  make_inbox
  fake_dispatch
  printf '# R\n\n## Section 0 — x\ny\n' >"$V/_CLAUDE.md"
  local long
  long=$(printf 'y%.0s' $(seq 1 250))
  awk -v l="$long" '{ print } /^## 📥 Backlog/ { print ""; print "- [ ] 🟡 **[alpha] Long one**"; print "\t" l " [[Projects/alpha]]" }' "$V/Boards/main.md" >"$V/Boards/main.tmp"
  mv "$V/Boards/main.tmp" "$V/Boards/main.md"
  printf '%s\n' '{"session":"s1","mode":"task","name":"gone","first_line":"","done":false}' >"$D/resumable.out"
  printf '%s\n' '{"id":"20261125-101010-abcdef","from":"acme","instruction":"start","title_line":"- [ ] 🟡 **[alpha] Sent card**","context_line":"","sent":"x","live":false}' >"$D/queue.out"
  printf 'triage: not due\n' >"$D/triage-check.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(grep '^== ' <<<"$output" | tr '\n' '|')" = "== Rules ==|== Running workers ==|== Closed workers ==|== Due automatic tasks ==|== Due board tasks ==|== Cards that wait ==|== Long cards ==|== Queue cards ==|== Inbox ==|== Triage ==|== Other headings ==|" ]
}

@test "board-scan start of a board of 100 cards and 10 workers fits in the 30000 characters of the Bash tool" {
  make_board
  fake_dispatch
  local i
  {
    printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n'
    for i in $(seq 1 100); do
      printf -- '- [ ] 🟡 **[alpha] Card %s with a title of a usual length for a board task of this user, %s**\n\t%s [[Projects/alpha]]\n' "$i" "$i" "$(printf 'z%.0s' $(seq 1 150))"
    done
  } >"$V/Boards/big.md"
  for i in $(seq 1 10); do
    printf '{"address":"block:0000-%08d","name":"card-%s-with-a-title-of-a","status":"working","mode":"task","report_exists":true,"first_line":"RESULT: WAITS FOR USER","waits":true}\n' "$i" "$i"
  done >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start big
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | wc -m)" -lt 30000 ]
}

@test "board-scan start finds the Done card of a worker" {
  make_board
  fake_dispatch
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"finished","status":"done","mode":"task","report_exists":true,"first_line":"RESULT: DONE","waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers')" = "- [alpha] Finished — done — [aaaabbbb](renux://block/aaaabbbb)
  report: RESULT: DONE · column ✅ Done" ]
}

@test "board-scan start lists the long cards for rule 8" {
  long_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start long
  [ "$status" -eq 0 ]
  [ "$(section 'Long cards')" = "- [alpha] Long card" ]
}

@test "board-scan start numbers the due board tasks after the closed workers, so that one answer covers both" {
  make_board
  fake_dispatch
  printf '%s\n' '{"session":"s1","mode":"task","name":"gone","first_line":"","done":false}' \
    '{"session":"s2","mode":"task","name":"gone-too","first_line":"","done":false}' >"$D/resumable.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks' | cut -c1-3)" = "3. 
4. " ]
}

@test "board-scan start lists a queue card that is on the board already only once" {
  make_board
  fake_dispatch
  printf '%s\n' '{"id":"20261125-101010-abcdef","from":"acme","instruction":"start","title_line":"- [ ] 🟡 **[alpha] Running**","context_line":"","sent":"x","live":false}' >"$D/queue.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks' | grep -c 'Running')" -eq 1 ]
  [ "$(section 'Queue cards' | wc -l)" -eq 1 ]
}

@test "board-scan start finds a Done card whose title has a star" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## ✅ Done\n\n- [x] 🟡 **[x] Make 2*3 work** ✅ 2026-01-01\n' >"$V/Boards/star.md"
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"make-2-3-work","status":"done","mode":"task","first_line":"RESULT: DONE","waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start star
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers' | head -1)" = "- [x] Make 2*3 work — done — [aaaabbbb](renux://block/aaaabbbb)" ]
}

@test "board-scan start takes the open card of a worker when a Done card has the same title" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟡 **[x] Again**\n- [ ] 🟡 **[x] Other**\n\n## ✅ Done\n\n- [x] 🟡 **[x] Again** ✅ 2026-01-01\n' >"$V/Boards/again.md"
  printf '%s\n' '{"address":"block:0000-aaaabbbb","name":"again","status":"working","mode":"task","waits":false}' >"$D/workers.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start again
  [ "$status" -eq 0 ]
  [ "$(section 'Running workers' | head -1)" = "- [x] Again — works — [aaaabbbb](renux://block/aaaabbbb)" ]
  [ "$(section 'Due board tasks')" = "1. 🟡 [x] Other — no folder" ]
}

@test "board-scan start marks an Answer card of a research question as a read card" {
  fake_dispatch
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[alpha] Answer: why is the test slow**\n\tQuestion. [[Projects/alpha]]\n- [ ] 🟢 **Answer: what runs**\n' >"$V/Boards/answer.md"
  mkdir -p "$BATS_TEST_TMPDIR/repo-a"
  printf -- '---\nrepo: %s\n---\n' "$BATS_TEST_TMPDIR/repo-a" >"$V/Projects/alpha.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start answer
  [ "$status" -eq 0 ]
  local repo="$BATS_TEST_TMPDIR/repo-a"
  [ "$(section 'Due board tasks')" = "1. 🟢 [alpha] Answer: why is the test slow — [$repo](file://$repo) — read
2. 🟢 Answer: what runs — [$V](file://$V) — read" ]
}

# --- Home board of a project ---

# home_board: the project gamma has the home board other, and the board main gets a card of
# gamma in This Week and a card of alpha, whose home board is main.
home_board() {
  make_board
  printf -- '---\ntype: project\nboard: "[[Boards/other]]"\n---\n# Gamma\n' >"$V/Projects/gamma.md"
  printf -- '---\ntype: project\nrepo: %s\nboard: main\n---\n# A\n' "$BATS_TEST_TMPDIR/repo-a" >"$V/Projects/alpha.md"
  awk '{ print } /^## 📋 This Week$/ { print ""; print "- [ ] 🟢 **[gamma] Not ours**"; print "\tSent here by error. [[Projects/gamma]]" }' \
    "$V/Boards/main.md" >"$V/Boards/main.tmp"
  mv "$V/Boards/main.tmp" "$V/Boards/main.md"
}

@test "board-scan cards gives home for a card of a project of another board only" {
  home_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(jq -sc '[.[] | select(.title) | select(.home) | [.title, .home]]' <<<"$output")" = '[["[gamma] Not ours","other"]]' ]
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" card main "not ours"
  [ "$(line 0 | jq -r .home)" = other ]
}

@test "board-scan start puts a card of a project of another board in the cards that wait, not in the due list" {
  home_board
  fake_dispatch
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [[ "$(section 'Due board tasks')" != *"Not ours"* ]]
  [[ "$(section 'Cards that wait')" == *"- [gamma] Not ours — project of the board other: send it there (boards.md)"* ]]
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

@test "card facts tell vm_workers: false by default, true on a board with vm-workers: true" {
  make_board
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$status" -eq 0 ]
  [ "$(line "$((${#lines[@]}-1))" | jq -r .vm_workers)" = false ]
  sed -i '0,/^kanban-plugin: board/s//kanban-plugin: board\nvm-workers: true/' "$V/Boards/main.md"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" cards main
  [ "$(line "$((${#lines[@]}-1))" | jq -r .vm_workers)" = true ]
}

# chain_file LINE...: the chain file of the board main, in the state folder.
chain_file() {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/chain"
  printf '%s\n' "$@" >"$XDG_STATE_HOME/board-orchestrator-hc/chain/main.tsv"
}

@test "board-scan start leaves the wait and next cards of the chain out of Due board tasks, and shows the Chain section" {
  make_board
  fake_dispatch
  chain_file $'wait\t[alpha] Running\t'
  printf 'Chain: next «[alpha] Running» · 0 started, 0 skipped, 1 left.\n' >"$D/chain.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks')" = "1. No date and no link — no folder" ]
  [ "$(section 'Chain')" = "Chain: next «[alpha] Running» · 0 started, 0 skipped, 1 left." ]
}

@test "board-scan due leaves the chain cards out, and keeps them with BOARD_SCAN_CHAIN=off" {
  make_board
  chain_file $'next\t[alpha] Running\t'
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "[alpha] Running" "No date and no link"
  [ "$status" -eq 0 ]
  [ "$output" = "== Due board tasks ==
1. No date and no link — no folder" ]
  BOARD_SCAN_CHAIN=off run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" due main "[alpha] Running"
  [ "$status" -eq 0 ]
  [[ "$output" == *"1. 🟡 [alpha] Running — "* ]]
}

@test "board-scan start with no chain has no Chain section" {
  make_board
  fake_dispatch
  printf 'No chain.\n' >"$D/chain.out"
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [[ "$output" != *"== Chain =="* ]]
}

@test "board-scan start keeps a started or skipped card of the chain in the due list" {
  make_board
  fake_dispatch
  chain_file $'started\t[alpha] Running\ts-1' $'skipped\tNo date and no link\t'
  run --separate-stderr bash "$PLUGIN_DIR/board-scan.sh" start main
  [ "$status" -eq 0 ]
  [ "$(section 'Due board tasks' | wc -l)" -eq 2 ]
}
