#!/usr/bin/env bats
load helper
bats_require_minimum_version 1.5.0

source_lib() { source "$SKILL_DIR/lib.sh"; }

@test "has_labels is false when the terminal is unknown" {
  source_lib
  run has_labels t7 garden worker
  [ "$status" -ne 0 ]
}

@test "board_slug makes a short lowercase slug" {
  source_lib
  run board_slug "Fix the Login!"
  [ "$output" = fix-the-login ]
}

@test "note_name replaces each link character with a space" {
  source_lib
  run note_name 'Read back PR #1374: m/clan [x] | y^z \w'
  [ "$output" = 'Read back PR 1374 m clan x y z w' ]
}

@test "new_uuid prints a lowercase UUID" {
  source_lib
  run new_uuid
  [[ "$output" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
}

@test "new_uuid lowercases an uppercase uuidgen (macOS)" {
  source_lib
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho 0A1B2C3D-0000-4000-8000-ABCDEF012345\n' >"$BATS_TEST_TMPDIR/bin/uuidgen"
  chmod +x "$BATS_TEST_TMPDIR/bin/uuidgen"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run new_uuid
  [ "$output" = 0a1b2c3d-0000-4000-8000-abcdef012345 ]
}

@test "state_dir makes the state folder" {
  source_lib
  run state_dir
  [ "$output" = "$XDG_STATE_HOME/board-orchestrator-hc" ]
  [ -d "$output" ]
}

@test "records_dir moves each old orchestrator record, and leaves the worker files" {
  source_lib
  st=$(state_dir)
  printf 'block:o1\tgarden\n' >"$st/orchestrator-garden"
  printf 'block:o2\tmy lab\n' >"$st/orchestrator-my-lab"
  printf 'block:o3\tgarden\n' >"$st/orchestrator-fix-20261210-172035-1-2.md"
  printf 'log\n' >"$st/orchestrator-fix-20261210-172035-1-2-direnv-wait.log"
  printf 'block:o4\tgarden\n' >"$st/orchestrator-fix"
  run records_dir
  [ "$status" -eq 0 ]
  [ "$output" = "$st/orchestrators" ]
  [ "$(cat "$st/orchestrators/garden")" = $'block:o1\tgarden' ]
  [ "$(cat "$st/orchestrators/my-lab")" = $'block:o2\tmy lab' ]
  [ ! -e "$st/orchestrator-garden" ] && [ ! -e "$st/orchestrator-my-lab" ]
  [ -f "$st/orchestrator-fix-20261210-172035-1-2.md" ]
  [ -f "$st/orchestrator-fix-20261210-172035-1-2-direnv-wait.log" ]
  [ -f "$st/orchestrator-fix" ]
  [ "$(ls "$st/orchestrators")" = $'garden\nmy-lab' ]
}

@test "records_dir moves no record that a worker writes after the first move" {
  source_lib
  st=$(state_dir)
  records_dir >/dev/null
  printf 'block:w1\tgarden\n' >"$st/orchestrator-garden"
  run records_dir
  [ "$status" -eq 0 ]
  [ -f "$st/orchestrator-garden" ]
  [ ! -e "$st/orchestrators/garden" ]
}

@test "record_file is in records_dir" {
  source_lib
  run record_file "My Lab"
  [ "$output" = "$(state_dir)/orchestrators/my-lab" ]
}

# --- Rex versions ---

# rex_block BOARD ROLE [claude|shell]: a live Rex block with a record.
rex_lib_block() {
  export REX_BIN="$BATS_TEST_DIRNAME/fake-rex" BOARD_REX_POLL=0
  export REX_BLOCK=block:00000000-0000-0000-0000-000000000001 REX_SESSION=session:fake-1
  mkdir -p "$FAKE_DIR/rex"
  RB=block:00000000-0000-0000-0000-000000000005
  fake_block session:fake-1 "$RB" window:fake-1 w "${3:-claude}"
  rex_record_file "$RB" "$(jq -cn --arg b "$1" --arg r "$2" \
    '{board:$b, role:$r, rex_session:"session:fake-1", window:"window:fake-1"}')"
  source_lib
}

@test "has_labels is true for a live terminal of that board and role (Rex)" {
  source_lib
  rex_lib_block garden worker
  run has_labels "$RB" garden worker
  [ "$status" -eq 0 ]
}

@test "has_labels is false for another board (Rex)" {
  source_lib
  rex_lib_block lab worker
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false for another role (Rex)" {
  source_lib
  rex_lib_block garden orchestrator
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false when rex get fails (Rex)" {
  source_lib
  rex_lib_block garden worker
  run has_labels block:00000000-0000-0000-0000-000000000006 garden worker
  [ "$status" -ne 0 ]
}

@test "has_labels is false for a closed block (Rex)" {
  source_lib
  rex_lib_block garden worker
  : >"$FAKE_DIR/rex/blocks.jsonl"
  run has_labels "$RB" garden worker
  [ "$status" -ne 0 ]
}

@test "term_labels prints the labels of a live block (Rex)" {
  source_lib
  rex_lib_block garden worker
  run term_labels "$RB"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.board' <<<"$output")" = garden ]
}

# The live switchboard service listens on $XDG_RUNTIME_DIR/switchboard.sock. A test must
# never reach it.
@test "the tests never use the socket of the live switchboard service" {
  source_lib
  run switchboard_socket
  [[ "$output" == "$BATS_TEST_TMPDIR"/* ]]
}

# --- Home board of a project ---

@test "project_board reads the board: field of a project note in each form" {
  source_lib
  local n="$BATS_TEST_TMPDIR/p.md"
  for v in '[[Boards/perso]]' '"[[Boards/perso|the perso board]]"' 'Boards/perso.md' 'perso' "'[[perso]]'"; do
    printf -- '---\ntype: project\nboard: %s\n---\n# P\n' "$v" >"$n"
    run project_board "$n"
    [ "$status" -eq 0 ]
    [ "$output" = perso ]
  done
}

@test "project_board prints nothing for a note with no board field or no note" {
  source_lib
  printf -- '---\ntype: project\n---\nboard: [[Boards/body]]\n' >"$BATS_TEST_TMPDIR/p.md"
  run project_board "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run project_board "$BATS_TEST_TMPDIR/missing.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "project_homes lists each project note with a board, and only those" {
  source_lib
  local v="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$v/Projects"
  printf -- '---\nboard: [[Boards/perso]]\n---\n' >"$v/Projects/dotfiles.md"
  printf -- '---\nboard: acme\n---\n' >"$v/Projects/web app.md"
  printf -- '---\ntype: project\n---\nboard: orchard\n' >"$v/Projects/free.md"
  run project_homes "$v"
  [ "$status" -eq 0 ]
  [ "$(sort <<<"$output")" = $'Projects/dotfiles\tperso\nProjects/web app\tacme' ]
}

@test "project_homes prints nothing for a vault with no Projects folder" {
  source_lib
  run project_homes "$BATS_TEST_TMPDIR/none"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# vm_setup [FRONTMATTER...]: a vault with the board "perso", a repo in ~/.workspace with a
# GitHub origin, two VM hosts in the hosts list.
vm_setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault" HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards" "$HOME/.workspace/dotfiles" "$HOME/.workspace/api"
  { printf -- '---\nkanban-plugin: board\n'; printf '%s\n' "$@"; printf -- '---\n\n## 🔨 In Progress\n\n'
    printf -- '- [ ] Fix (54c4ce02@sandbox-demo-01), now\n\n## ✅ Done\n\n- [x] Old 99999999@sandbox-done\n'
  } >"$OBSIDIAN_VAULT_PATH/Boards/perso.md"
  for r in dotfiles api; do
    git -C "$HOME/.workspace/$r" init -q
    git -C "$HOME/.workspace/$r" remote add origin "git@github.com:me/$r.git"
  done
  printf '[{"label":"sandbox-vmdev"},{"label":"sandbox-test1"},{"label":"other"},{"label":"sandbox-demo-01"},{"label":"sandbox-demo-02"}]\n' >"$FAKE_DIR/hosts.json"
  record_worker block:aaaaaaaa-0000-0000-0000-0000054c4ce02 perso s1
  record_worker block:aaaaaaaa-0000-0000-0000-000099999999 perso s2
  record_worker block:aaaaaaaa-0000-0000-0000-000012345678 perso s3
  source "$SKILL_DIR/lib.sh"
}

@test "card_host finds the token of a card, also in Done, not a longer word" {
  vm_setup
  run card_host block:aaaaaaaa-0000-0000-0000-0000054c4ce02
  [ "$output" = sandbox-demo-01 ]
  run card_host block:aaaaaaaa-0000-0000-0000-000099999999
  [ "$output" = sandbox-done ]
  run rex_host block:aaaaaaaa-0000-0000-0000-000099999999
  [ "$output" = sandbox-done ]
  sed -i 's/(54c4ce02@/(x54c4ce02@/' "$OBSIDIAN_VAULT_PATH/Boards/perso.md"
  run card_host block:aaaaaaaa-0000-0000-0000-0000054c4ce02
  [ -z "$output" ]
}

@test "card_host refuses the token of another address" {
  vm_setup
  run card_host block:aaaaaaaa-0000-0000-0000-000012345678
  [ -z "$output" ]
}

@test "rex_host: a card token wins, a vault card with no token uses the record, no vault uses the record" {
  vm_setup
  rex_record_file block:aaaaaaaa-0000-0000-0000-0000054c4ce02 '{"host":"rec-host"}'
  rex_record_file block:aaaaaaaa-0000-0000-0000-000012345678 '{"host":"rec-host"}'
  run rex_host block:aaaaaaaa-0000-0000-0000-0000054c4ce02
  [ "$output" = sandbox-demo-01 ]
  run rex_host block:aaaaaaaa-0000-0000-0000-000012345678
  [ "$output" = rec-host ]
  rm -f "$XDG_STATE_HOME"/board-orchestrator-hc/rex/block:aaaaaaaa-0000-0000-0000-000012345678.json
  run rex_host block:aaaaaaaa-0000-0000-0000-000012345678
  [ -z "$output" ]
  rex_record_file block:aaaaaaaa-0000-0000-0000-000012345678 '{"host":"rec-host"}'
  unset OBSIDIAN_VAULT_PATH
  export HOME="$BATS_TEST_TMPDIR/nohome"
  vault_path() { return 1; }
  run rex_host block:aaaaaaaa-0000-0000-0000-000012345678
  [ "$output" = rec-host ]
}

@test "board_list reads a flow list" {
  vm_setup 'vm-laptop-repos: [dotfiles, board]'
  run board_list perso vm-laptop-repos
  [ "$output" = $'dotfiles\nboard' ]
}

@test "vm_pick answers with the asked host when it answers, and asks no other host" {
  vm_setup 'vm-workers: true'
  run vm_pick perso "$HOME/.workspace/api" task "" sandbox-demo-02
  [ "$status" -eq 0 ]
  [ "$output" = sandbox-demo-02 ]
  grep -q -- '-S sandbox-demo-02.*session.list' "$FAKE_LOG"
  ! grep -q -- '-S sandbox-demo-01' "$FAKE_LOG"
}

@test "vm_pick tells why a host that is not a worker VM, or that Rex does not know, stays on the laptop" {
  vm_setup 'vm-workers: true'
  for h in sandbox-vmdev sandbox-test1 other; do
    run --separate-stderr vm_pick perso "$HOME/.workspace/api" task "" "$h"
    [ -z "$output" ]
    [ "$stderr" = "dispatch: $h is not a sandbox VM for workers: the worker starts on the laptop." ]
  done
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" task "" sandbox-nope
  [ -z "$output" ]
  [ "$stderr" = "dispatch: Rex has no host sandbox-nope: the worker starts on the laptop." ]
  ! grep -q -- 'session.list' "$FAKE_LOG"
}

@test "vm_pick tells why a laptop repo, a non-GitHub origin, --from and no key stay on the laptop" {
  vm_setup 'vm-workers: true' 'vm-laptop-repos: [dotfiles]'
  run --separate-stderr vm_pick perso "$HOME/.workspace/dotfiles" task "" sandbox-demo-01
  [ -z "$output" ]
  [ "$stderr" = "dispatch: the board perso keeps dotfiles on the laptop (vm-laptop-repos): the worker starts on the laptop." ]
  git -C "$HOME/.workspace/api" remote set-url origin git@gitlab.com:me/api.git
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" task "" sandbox-demo-01
  [ -z "$output" ]
  [ "$stderr" = "dispatch: the origin of $HOME/.workspace/api is not on github.com: the worker starts on the laptop." ]
  git -C "$HOME/.workspace/api" remote set-url origin git@github.com:me/api.git
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" task block:x sandbox-demo-01
  [ -z "$output" ]
  [ "$stderr" = "dispatch: a start with --from runs on the laptop." ]
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" shell ""
  [ -z "$output" ]
  sed -i "/^vm-workers/d" "$OBSIDIAN_VAULT_PATH/Boards/perso.md"
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" task "" sandbox-demo-01
  [ -z "$output" ]
  [ "$stderr" = "dispatch: the board perso has no vm-workers: true: the worker starts on the laptop." ]
}

@test "vm_pick tells why a repo outside ~/.workspace or nested in it stays on the laptop" {
  vm_setup 'vm-workers: true'
  mkdir -p "$HOME/.workspace/org/deep" "$BATS_TEST_TMPDIR/elsewhere"
  for d in "$HOME/.workspace/org/deep" "$BATS_TEST_TMPDIR/elsewhere"; do
    git -C "$d" init -q
    git -C "$d" remote add origin git@github.com:me/x.git
    run --separate-stderr vm_pick perso "$d" task "" sandbox-demo-01
    [ -z "$output" ]
    [[ "$stderr" == "dispatch: "*" is not a repo at the top of ~/.workspace: the worker starts on the laptop." ]]
  done
}

@test "vm_pick tells on stderr when the host does not answer" {
  vm_setup 'vm-workers: true'
  printf 'down\n' >"$FAKE_DIR/host-sandbox-demo-01.fail"
  run --separate-stderr vm_pick perso "$HOME/.workspace/api" task "" sandbox-demo-01
  [ -z "$output" ]
  [[ "$stderr" == *"rex host sandbox-demo-01: down"* ]]
  [[ "$stderr" == *"dispatch: the host sandbox-demo-01 does not answer: the worker starts on the laptop." ]]
}

@test "deploy_policy reads the repo settings through lib.sh" {
  source_lib
  mkdir -p "$BATS_TEST_TMPDIR/repo/.claude"
  printf '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}\n' >"$BATS_TEST_TMPDIR/repo/.claude/settings.json"
  run deploy_policy "$BATS_TEST_TMPDIR/repo"
  [ "$status" -eq 0 ]
  [ "$output" = allow ]
}

@test "lib.sh loads with no deploy-policy helper, as in the skill copy of a VM" {
  mkdir -p "$BATS_TEST_TMPDIR/copy"
  cp "$SKILL_DIR"/*.sh "$BATS_TEST_TMPDIR/copy/"
  run bash -c 'set -euo pipefail; source "$1/lib.sh"; echo loaded' _ "$BATS_TEST_TMPDIR/copy"
  [ "$status" -eq 0 ]
  [ "$output" = loaded ]
}
