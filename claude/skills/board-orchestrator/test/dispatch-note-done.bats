#!/usr/bin/env bats
# dispatch.sh note-done and done-backfill: the status of the task note of a Done card.

bats_require_minimum_version 1.5.0
load helper

setup() {
  base_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V=$OBSIDIAN_VAULT_PATH
  mkdir -p "$V/Tasks" "$V/Boards"
  TODAY=$(date +%F)
  YEAR=${TODAY%%-*}
}

# open_note NAME [STATUS]: a task note with a frontmatter and a body.
open_note() {
  printf -- '---\ntype: task\nstatus: %s\npriority: 🟡\nupdated: 2026-01-02\n---\n\n# %s\n\nstatus: open in the body\n' \
    "${2:-open}" "$1" >"$V/Tasks/$1.md"
}

@test "note-done sets the status to done, the completed date and the updated date" {
  open_note Check
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  [ "$status" -eq 0 ]
  [ "$output" = "note-done: Tasks/Check.md $TODAY" ]
  expected=$(printf -- '---\ntype: task\nstatus: done\npriority: 🟡\nupdated: %s\ncompleted: %s\n---\n\n# Check\n\nstatus: open in the body' "$TODAY" "$TODAY")
  [ "$(cat "$V/Tasks/Check.md")" = "$expected" ]
}

@test "note-done replaces an old completed date and keeps the mode of the note" {
  printf -- '---\nstatus: open\ncompleted: 2020-01-01\n---\n' >"$V/Tasks/Check.md"
  chmod 644 "$V/Tasks/Check.md"
  bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  [ "$(cat "$V/Tasks/Check.md")" = "$(printf -- '---\nstatus: done\ncompleted: %s\n---' "$TODAY")" ]
  [ -n "$(find "$V/Tasks/Check.md" -perm 644)" ]
}

@test "note-done adds a status line to a frontmatter with none" {
  printf -- '---\ntype: task\n---\n\n# Check\n' >"$V/Tasks/Check.md"
  bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  expected=$(printf -- '---\ntype: task\nstatus: done\ncompleted: %s\n---\n\n# Check' "$TODAY")
  [ "$(cat "$V/Tasks/Check.md")" = "$expected" ]
}

@test "note-done keeps the completed date of a note that is done already" {
  printf -- '---\nstatus: done\ncompleted: 2026-03-04\n---\n' >"$V/Tasks/Check.md"
  cp "$V/Tasks/Check.md" "$BATS_TEST_TMPDIR/before"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  [ "$status" -eq 0 ]
  [ "$output" = "note-done: Tasks/Check.md done already" ]
  cmp "$V/Tasks/Check.md" "$BATS_TEST_TMPDIR/before"
}

@test "note-done fails on a missing note and on a note with no frontmatter" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Gone.md
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"no task note Tasks/Gone.md"* ]]
  printf '# Check\n' >"$V/Tasks/Check.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"no frontmatter"* ]]
  [ "$(cat "$V/Tasks/Check.md")" = '# Check' ]
  printf -- '---\nstatus: open\n' >"$V/Tasks/Check.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" note-done Tasks/Check.md
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"no frontmatter"* ]]
}

# backfill_vault: two boards. Done cards with an open note (ISO date, Mon D date, a second
# task link, a quoted status), a done note, a missing note, a note that an open card of the
# same or of the other board also has, and no date. A sync conflict copy and a file that is
# not a board are not read.
backfill_vault() {
  for n in Iso Short Late Again Kept Undated Conflict Plain; do open_note "$n"; done
  open_note Quoted '"open"'
  open_note Closed done
  open_note Related
  cat >"$V/Boards/main.md" <<'EOF'
---
kanban-plugin: board
---

## 📥 Backlog

- [ ] 🟡 **[alpha] Again**
	Back in work. [[Tasks/Again]]
- [ ] 🟢 **[beta] Kept**
	[[Tasks/Kept|kept]]

## ✅ Done

- [x] 🟡 **[alpha] Iso** ✅ 2026-10-19
	Done. [[Tasks/Iso]] [[Tasks/Related]] [[Projects/alpha]]
- [x] ~~🟢 **[alpha] Short**~~ ✅ Jan 1
	Done. [[Tasks/Short]]
- [x] 🟢 **[alpha] Closed** ✅ 2026-10-01
	[[Tasks/Closed]]
- [x] 🟢 **[alpha] Gone** ✅ 2026-10-01
	[[Tasks/Gone]]
- [x] 🟢 **[alpha] Again** ✅ 2026-09-01
	[[Tasks/Again]]
- [x] 🟢 **[alpha] Undated**
	[[Tasks/Undated]]
- [x] 🟢 **[alpha] Quoted** ✅ 2026-10-02
	[[Tasks/Quoted]]
EOF
  printf -- '---\nkanban-plugin: board\n---\n\n## ✅ Done\n\n- [x] 🟢 **[alpha] Conflict** ✅ 2026-10-03\n\t[[Tasks/Conflict]]\n' \
    >"$V/Boards/main.sync-conflict-20261201-120000-ABCDEFG.md"
  printf -- '## ✅ Done\n\n- [x] 🟢 **[alpha] Plain** ✅ 2026-10-04\n\t[[Tasks/Plain]]\n' >"$V/Boards/plain.md"
  cat >"$V/Boards/side.md" <<'EOF'
---
kanban-plugin: board
---

## ✅ Done

- [x] 🟢 **[beta] Late** ✅ Dec 31
	[[Tasks/Late]]
- [x] 🟢 **[beta] Kept** ✅ 2026-08-01
	[[Tasks/Kept]]
EOF
  if [ "${TODAY#*-}" = 12-31 ]; then LATE="$YEAR-12-31"; else LATE="$((YEAR - 1))-12-31"; fi
}

@test "done-backfill lists the open task note of each Done card, with the card date, and changes nothing" {
  backfill_vault
  before=$(cd "$V" && cksum Tasks/*.md Boards/*.md)
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" done-backfill
  [ "$status" -eq 0 ]
  expected=$(printf 'Tasks/Iso.md 2026-10-19\nTasks/Short.md %s-01-01\nTasks/Undated.md -\nTasks/Quoted.md 2026-10-02\nTasks/Late.md %s\ndone-backfill: 5 task notes to set to done (dry run)' "$YEAR" "$LATE")
  [ "$output" = "$expected" ]
  [ "$(cd "$V" && cksum Tasks/*.md Boards/*.md)" = "$before" ]
}

@test "done-backfill --apply sets each listed note to done with the card date" {
  backfill_vault
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" done-backfill --apply
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "done-backfill: set 5 task notes to done" ]
  grep -qx 'completed: 2026-10-19' "$V/Tasks/Iso.md"
  grep -qx 'status: done' "$V/Tasks/Iso.md"
  grep -qx "completed: $LATE" "$V/Tasks/Late.md"
  grep -qx 'status: done' "$V/Tasks/Undated.md"
  ! grep -q '^completed:' "$V/Tasks/Undated.md"
  grep -qx 'status: done' "$V/Tasks/Quoted.md"
  for n in Again Kept Related Conflict Plain; do grep -qx 'status: open' "$V/Tasks/$n.md"; done
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" done-backfill
  [ "$output" = "done-backfill: 0 task notes to set to done (dry run)" ]
}

@test "done-backfill takes no other argument" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" done-backfill --now
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"usage: dispatch.sh done-backfill [--apply]"* ]]
}
