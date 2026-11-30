#!/usr/bin/env bats
# Tests for the grilling, domain-modeling, prototype and wayfinder skills of mattpocock/skills
# (claude/skills/<name>/) and their links.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SKILLS="grilling domain-modeling prototype wayfinder"

# The upstream folder of each skill in mattpocock/skills.
upstream_dir() {
  case "$1" in
    grilling) echo productivity/grilling ;;
    *) echo "engineering/$1" ;;
  esac
}

@test "make links each skill" {
  for name in $SKILLS; do
    run make -n -C "$REPO" PWD="$REPO" HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/skills/$name"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ln -s $REPO/claude/skills/$name $BATS_TEST_TMPDIR/.claude/skills/$name"* ]]
  done
}

@test "the links target holds each skill" {
  for name in $SKILLS; do
    grep -q "^links:.*\$(HOME)/\.claude/skills/$name\b" "$REPO/Makefile"
  done
}

@test "each skill is user-invoked and gives its source" {
  for name in $SKILLS; do
    skill="$REPO/claude/skills/$name/SKILL.md"
    grep -qx "name: $name" "$skill"
    grep -qx 'disable-model-invocation: true' "$skill"
    grep -q "^<!-- Source: https://github.com/mattpocock/skills/blob/[0-9a-f]\{40\}/skills/$(upstream_dir "$name")/SKILL.md (MIT, Matt Pocock) -->" "$skill"
  done
}

# The local files each SKILL.md links to, in the order of their first link.
expected_links() {
  case "$1" in
    domain-modeling) echo "GLOSSARY-FORMAT.md ADR-FORMAT.md" ;;
    prototype) echo "LOGIC.md UI.md" ;;
    wayfinder) echo "VAULT.md" ;;
  esac
}

@test "each file a skill links to exists" {
  for name in $SKILLS; do
    dir="$REPO/claude/skills/$name"
    [ -f "$dir/SKILL.md" ]
    targets=$(grep -oE '\]\((\./)?[A-Z-]+\.md\)' "$dir/SKILL.md" | sed -E 's/^\]\((\.\/)?//; s/\)$//' | awk '!seen[$0]++' | tr '\n' ' ' | sed 's/ $//' || true)
    [ "$targets" = "$(expected_links "$name")" ]
    for target in $targets; do
      [ -f "$dir/$target" ]
    done
  done
}

@test "domain-modeling and prototype have their support files" {
  [ -f "$REPO/claude/skills/domain-modeling/GLOSSARY-FORMAT.md" ]
  [ -f "$REPO/claude/skills/domain-modeling/ADR-FORMAT.md" ]
  [ -f "$REPO/claude/skills/prototype/LOGIC.md" ]
  [ -f "$REPO/claude/skills/prototype/UI.md" ]
}

WAYFINDER="$REPO/claude/skills/wayfinder"

@test "wayfinder reads the local skills as files, with no Skill tool call" {
  ! grep -q 'Skill tool' "$WAYFINDER/SKILL.md" || false
  for name in grilling domain-modeling prototype; do
    grep -qF "~/.claude/skills/$name/SKILL.md" "$WAYFINDER/SKILL.md"
  done
}

@test "wayfinder has no issue tracker and no push" {
  for file in "$WAYFINDER/SKILL.md" "$WAYFINDER/VAULT.md"; do
    [ -f "$file" ]
    ! grep -qiE 'git push|push the branch|issue tracker|wayfinder:map|assign' "$file" || false
  done
}

@test "wayfinder stops in a board worker" {
  grep -q 'BOARD_ROLE=worker' "$WAYFINDER/SKILL.md"
}

@test "VAULT.md gives each vault operation" {
  for heading in '## Map note' '## Ticket note' '## Frontier' '## Claim' '## Resolve' '## Map card' '## Board edits'; do
    grep -qx "$heading" "$WAYFINDER/VAULT.md"
  done
  grep -q 'read the card line again' "$WAYFINDER/VAULT.md"
}

@test "VAULT.md finds the map card by its card title and column" {
  grep -qF 'whose `title` is `[<project>] <map title>` and whose `column`' "$WAYFINDER/VAULT.md"
}

@test "VAULT.md adds the map card only when the board has none" {
  grep -qF 'When a card with that title exists, tell the user and add nothing' "$WAYFINDER/VAULT.md"
}

@test "VAULT.md copies the Done form of the board" {
  grep -qF 'done_top' "$WAYFINDER/VAULT.md"
}

@test "VAULT.md finds the tickets with a fixed-string grep" {
  grep -qF "grep -rlF -- 'map: \"[[Tasks/<map title>]]\"'" "$WAYFINDER/VAULT.md"
}

@test "a dropped blocker unblocks its tickets" {
  grep -qF '`status: done` or `status: dropped`' "$WAYFINDER/VAULT.md"
  grep -qF 'every ticket blocking it is done or dropped' "$WAYFINDER/SKILL.md"
}

@test "VAULT.md edits no card without the MCP tools" {
  grep -qF 'edit no card' "$WAYFINDER/VAULT.md"
}

@test "VAULT.md creates notes with obsidian_save_note and blocked-by in flow form" {
  grep -qF 'obsidian_save_note' "$WAYFINDER/VAULT.md"
  grep -qF 'flow form' "$WAYFINDER/VAULT.md"
}

@test "a map is clear only with no open and no in-progress ticket" {
  grep -qF 'no ticket with status `open` or `in-progress`' "$WAYFINDER/SKILL.md"
}
