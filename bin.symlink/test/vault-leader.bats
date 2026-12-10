#!/usr/bin/env bats
# Tests of vault-leader, with a bare repo as the remote and a fake gpg (vault-helper.bash).
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031,SC2153 # Each test sets its own env: bats runs each test in a subshell. vault-helper.bash sets STATUS.
bats_require_minimum_version 1.5.0

load vault-helper

setup() {
  vault_setup
  VL="$BIN/vault-leader"
}

last_line() { printf '%s\n' "$output" | tail -n 1; }

@test "status prints the status file and a summary line" {
  make_remote pop-os
  clone_vault
  "$BIN/vault-sync"
  run "$VL" status
  [ "$status" -eq 0 ]
  [[ "$output" == *'"leader": "pop-os"'* ]]
  [ "$(last_line)" = "vault: leader pop-os (this host), 0 changes wait" ]
}

@test "status with no status file says so" {
  run "$VL" status
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "vault: no status file" ]
}

@test "take clones the vault, writes this host, pushes and starts the timer" {
  make_remote none
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(cat "$VAULT/.vault-leader")" = pop-os ]
  [ "$(git -C "$VAULT" log -1 --format=%s)" = "vault: pop-os takes the leader role" ]
  git -C "$VAULT" cat-file commit HEAD | grep -q '^gpgsig '
  [ "$(git -C "$VAULT" config --local gpg.program)" = "$BIN/vault-gpg" ]
  grep -q '^ssh -o BatchMode=yes -T git@github.com$' "$FAKE_LOG"
  grep -q '^systemctl --user enable --now vault-sync.timer$' "$FAKE_LOG"
  [ "$(status_of leader)" = pop-os ]
  [ "$(status_of error)" = null ]
  [ "$(status_of last_push_at)" != null ]
  [ "$(last_line)" = "vault: pop-os is the leader" ]
}

@test "take refuses when another host is the leader" {
  make_remote MBP-de-Awea
  head=$(remote_head)
  run "$VL" take
  [ "$status" -eq 2 ]
  [ "$(remote_head)" = "$head" ]
  [ "$(last_line)" = "vault: refused, MBP-de-Awea is the leader (take --force takes the role)" ]
  run ! grep -q '^systemctl' "$FAKE_LOG"
}

@test "take --force takes the role from another host" {
  make_remote MBP-de-Awea
  run "$VL" take --force
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(last_line)" = "vault: pop-os is the leader" ]
}

@test "take after a release commits the notes that wait in the take commit" {
  make_remote none
  clone_vault
  printf 'board\n' >"$VAULT/board.md"
  printf 'changed\n' >"$VAULT/note.md"
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(remote_file board.md)" = board ]
  [ "$(remote_file note.md)" = changed ]
  [ -z "$(git -C "$VAULT" status --porcelain)" ]
  [ "$(git -C "$VAULT" log -1 --format=%s)" = "vault: pop-os takes the leader role" ]
  body=$(git -C "$VAULT" log -1 --format=%b)
  [[ "$body" == *"A  board.md"* ]]
  [[ "$body" == *"M  note.md"* ]]
  [[ "$body" != *".vault-leader"* ]]
  git -C "$VAULT" cat-file commit HEAD | grep -q '^gpgsig '
  [ "$(status_of pending_changes)" = 0 ]
  [ "$(last_line)" = "vault: pop-os is the leader" ]
}

@test "the body of a take commit lists 50 changes and counts the rest" {
  make_remote none
  clone_vault
  for i in $(seq 1 51); do printf 'n\n' >"$VAULT/n$i.md"; done
  run "$VL" take
  [ "$status" -eq 0 ]
  body=$(git -C "$VAULT" log -1 --format=%b)
  [ "$(printf '%s\n' "$body" | grep -c '^A  n[0-9]*\.md$')" -eq 50 ]
  [ "$(printf '%s\n' "$body" | tail -n 1)" = "... and 1 more" ]
  [[ "$body" != *".vault-leader"* ]]
}

@test "take refuses local changes when main differs from origin/main" {
  make_remote none
  clone_vault
  remote_commit other.md other
  printf 'draft\n' >"$VAULT/draft.md"
  head=$(remote_head)
  run "$VL" take
  [ "$status" -eq 2 ]
  [[ "$output" == *"draft.md"* ]]
  [ "$(remote_head)" = "$head" ]
  [ "$(cat "$VAULT/draft.md")" = draft ]
  [ "$(last_line)" = "vault: refused, 1 local changes and main differs from origin/main" ]
  run ! grep -q '^systemctl' "$FAKE_LOG"
}

@test "take --force refuses local changes and shows them" {
  make_remote MBP-de-Awea
  clone_vault
  printf 'draft\n' >"$VAULT/draft.md"
  head=$(remote_head)
  run "$VL" take --force
  [ "$status" -eq 2 ]
  [[ "$output" == *"draft.md"* ]]
  [ "$(remote_head)" = "$head" ]
  [ "$(last_line)" = "vault: refused, 1 local changes" ]
  run ! grep -q '^systemctl' "$FAKE_LOG"
}

@test "take when this host is the leader leaves the changes to vault-sync" {
  make_remote pop-os
  clone_vault
  printf 'draft\n' >"$VAULT/draft.md"
  head=$(remote_head)
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_head)" = "$head" ]
  [ "$(git -C "$VAULT" status --porcelain)" = "?? draft.md" ]
  grep -q '^systemctl --user enable --now vault-sync.timer$' "$FAKE_LOG"
  [ "$(status_of pending_changes)" = 1 ]
  [ "$(last_line)" = "vault: pop-os is the leader" ]
}

@test "take with an empty gpg cache keeps the notes that wait in the tree" {
  make_remote none
  clone_vault
  printf 'board\n' >"$VAULT/board.md"
  touch "$FAKE_GPG_LOCKED"
  run "$VL" take
  [ "$status" -eq 1 ]
  [ "$(cat "$VAULT/.vault-leader")" = none ]
  [ "$(git -C "$VAULT" status --porcelain)" = "?? board.md" ]
  [ "$(remote_file .vault-leader)" = none ]
  [ "$(last_line)" = "vault: run gpg-unlock, then try again" ]
}

@test "a rejected take push keeps the notes that wait in the tree" {
  make_remote none
  clone_vault
  printf 'board\n' >"$VAULT/board.md"
  printf '#!/bin/sh\nexit 1\n' >"$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  run "$VL" take
  [ "$status" -eq 1 ]
  [ "$(git -C "$VAULT" rev-parse HEAD)" = "$(remote_head)" ]
  [ "$(cat "$VAULT/.vault-leader")" = none ]
  [ "$(git -C "$VAULT" status --porcelain)" = "?? board.md" ]
  [ "$(status_of error)" = push-rejected ]
}

@test "take refuses when ssh to GitHub fails" {
  make_remote none
  touch "$FAKE_SSH_FAIL"
  run "$VL" take
  [ "$status" -eq 2 ]
  [ ! -e "$VAULT" ]
  [ "$(last_line)" = "vault: refused, ssh -o BatchMode=yes -T git@github.com fails" ]
}

@test "take with an empty gpg cache leaves no leader commit" {
  make_remote none
  clone_vault
  touch "$FAKE_GPG_LOCKED"
  run "$VL" take
  [ "$status" -eq 1 ]
  [ "$(cat "$VAULT/.vault-leader")" = none ]
  [ -z "$(git -C "$VAULT" status --porcelain)" ]
  [ "$(remote_file .vault-leader)" = none ]
  [ "$(status_of error)" = gpg-locked ]
  [ "$(last_line)" = "vault: run gpg-unlock, then try again" ]
}

@test "take stops when its push is rejected and goes back to the state of origin" {
  make_remote none
  clone_vault
  printf '#!/bin/sh\nexit 1\n' >"$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  run "$VL" take
  [ "$status" -eq 1 ]
  [ "$(git -C "$VAULT" rev-parse HEAD)" = "$(remote_head)" ]
  [ "$(cat "$VAULT/.vault-leader")" = none ]
  run ! grep -q '^systemctl' "$FAKE_LOG"
  [ "$(status_of error)" = push-rejected ]
}

@test "take when this host is already the leader starts the timer and changes nothing" {
  make_remote pop-os
  clone_vault
  head=$(remote_head)
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_head)" = "$head" ]
  grep -q '^systemctl --user enable --now vault-sync.timer$' "$FAKE_LOG"
}

@test "take on macOS enables and loads the LaunchAgent" {
  export FAKE_OS=Darwin
  make_remote none
  mkdir -p "$HOME/Library/LaunchAgents"
  touch "$HOME/Library/LaunchAgents/fr.awea.vault-sync.plist"
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = MBP-de-Awea ]
  grep -q "^launchctl enable gui/$(id -u)/fr.awea.vault-sync$" "$FAKE_LOG"
  grep -q "^launchctl bootstrap gui/$(id -u) $HOME/Library/LaunchAgents/fr.awea.vault-sync.plist$" "$FAKE_LOG"
}

@test "take with no installed timer is still the leader and says so" {
  export FAKE_OS=Darwin
  make_remote none
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = MBP-de-Awea ]
  [ "$(last_line)" = "vault: MBP-de-Awea is the leader, but the timer did not start: run make vault-units" ]
}

@test "release pushes the changes, writes none and stops the timer" {
  make_remote pop-os
  clone_vault
  printf 'late\n' >"$VAULT/late.md"
  run "$VL" release
  [ "$status" -eq 0 ]
  [ "$(remote_file late.md)" = late ]
  [ "$(remote_file .vault-leader)" = none ]
  [ -z "$(git -C "$VAULT" status --porcelain)" ]
  grep -q '^systemctl --user disable --now vault-sync.timer$' "$FAKE_LOG"
  [ "$(status_of leader)" = none ]
  [ "$(last_line)" = "vault: no leader now" ]
}

@test "release with an empty gpg cache keeps the role and the timer" {
  make_remote pop-os
  clone_vault
  printf 'late\n' >"$VAULT/late.md"
  touch "$FAKE_GPG_LOCKED"
  run "$VL" release
  [ "$status" -eq 1 ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(status_of error)" = gpg-locked ]
  [ "$(grep '^systemctl' "$FAKE_LOG" | tail -n 1)" = "systemctl --user enable --now vault-sync.timer" ]
}

@test "release refuses when another host is the leader" {
  make_remote MBP-de-Awea
  clone_vault
  run "$VL" release
  [ "$status" -eq 1 ]
  [ "$(remote_file .vault-leader)" = MBP-de-Awea ]
  [ "$(last_line)" = "vault: refused, MBP-de-Awea is the leader, not pop-os" ]
}

@test "release with no leader stops the timer and succeeds" {
  make_remote none
  clone_vault
  run "$VL" release
  [ "$status" -eq 0 ]
  grep -q '^systemctl --user disable --now vault-sync.timer$' "$FAKE_LOG"
}

@test "an unknown command is an error" {
  run "$VL" grab
  [ "$status" -eq 1 ]
  [[ "$(last_line)" == "vault: usage:"* ]]
}

@test "take with an unknown flag is an error" {
  make_remote none
  run "$VL" take --now
  [ "$status" -eq 1 ]
  [ ! -e "$VAULT" ]
}

@test "a refusal before the clone writes no status for the git repo of the caller" {
  make_remote none
  touch "$FAKE_SSH_FAIL"
  git init -q "$BATS_TEST_TMPDIR/caller"
  cd "$BATS_TEST_TMPDIR/caller"
  run "$VL" take
  [ "$status" -eq 2 ]
  [ ! -e "$STATUS" ]
}

@test "a rejected release push keeps a note that an agent wrote during the release" {
  make_remote pop-os
  clone_vault
  printf 'late\n' >"$VAULT/late.md"
  # The remote refuses the commit that writes none to .vault-leader.
  # shellcheck disable=SC2016 # The hook expands it, not the test.
  printf '#!/bin/sh\nread -r old new ref\n[ "$(git show "$new:.vault-leader")" != none ]\n' >"$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  export FAKE_GPG_HOOK="printf 'agent\\n' >'$VAULT/agent.md'"
  run "$VL" release
  [ "$status" -eq 1 ]
  [ "$(cat "$VAULT/agent.md")" = agent ]
  [ "$(cat "$VAULT/.vault-leader")" = pop-os ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(remote_file late.md)" = late ]
  [ "$(status_of error)" = push-rejected ]
  [ "$(last_line)" = "vault: the push was rejected: another host can have the role now" ]
  [ "$(grep '^systemctl' "$FAKE_LOG" | tail -n 1)" = "systemctl --user enable --now vault-sync.timer" ]
}

@test "a failure outside the known paths still prints a summary line" {
  make_remote none
  clone_vault
  # git config cannot write .git/config.lock: a failure under set -e.
  chmod a-w "$VAULT/.git"
  run "$VL" take
  chmod u+w "$VAULT/.git"
  [ "$status" -ne 0 ]
  [ "$(last_line)" = "vault: failed, see $HOME/.local/state/vault-sync/vault-sync.log" ]
}

@test "release waits for the end of a vault-sync run that started" {
  make_remote pop-os
  clone_vault
  echo 2 >"$FAKE_ACTIVE_RUNS"
  run "$VL" release
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_ACTIVE_RUNS")" -eq 0 ]
  [ "$(grep -c '^systemctl --user is-active -q vault-sync.service$' "$FAKE_LOG")" -ge 3 ]
}

@test "release says so when the timer does not stop" {
  make_remote none
  clone_vault
  touch "$FAKE_ACTIVE_RUNS.disable-fails"
  run "$VL" release
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "vault: no leader now, but the timer did not stop" ]
}

@test "release says so when a vault-sync run is still on after the wait" {
  make_remote none
  clone_vault
  echo 100 >"$FAKE_ACTIVE_RUNS"
  printf '#!/bin/sh\n' >"$FAKE_BIN/sleep"
  chmod +x "$FAKE_BIN/sleep"
  run "$VL" release
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "vault: no leader now, but the timer did not stop" ]
}

# The Alloy of the Claude usage (system/claude-usage) follows the leader role.
@test "take starts the Alloy of the Claude usage" {
  make_remote none
  run "$VL" take
  [ "$status" -eq 0 ]
  grep -q '^systemctl --user enable --now --no-block claude-usage-alloy.service$' "$FAKE_LOG"
  [ "$(last_line)" = "vault: pop-os is the leader" ]
}

@test "take is still the leader when the Alloy of the Claude usage does not start" {
  make_remote none
  echo claude-usage-alloy >"$FAKE_ACTIVE_RUNS.unit-fails"
  run "$VL" take
  [ "$status" -eq 0 ]
  [ "$(remote_file .vault-leader)" = pop-os ]
  [ "$(last_line)" = "vault: pop-os is the leader" ]
  [[ "$output" == *"claude-usage-alloy did not start: run make claude-usage-units"* ]]
}

@test "release stops the Alloy of the Claude usage" {
  make_remote pop-os
  clone_vault
  run "$VL" release
  [ "$status" -eq 0 ]
  grep -q '^systemctl --user disable --now claude-usage-alloy.service$' "$FAKE_LOG"
  [ "$(last_line)" = "vault: no leader now" ]
}

@test "take on macOS does not run systemctl for the Alloy of the Claude usage" {
  export FAKE_OS=Darwin
  make_remote none
  run "$VL" take
  [ "$status" -eq 0 ]
  run ! grep -q 'claude-usage' "$FAKE_LOG"
}
