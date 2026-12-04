#!/usr/bin/env bats
# Tests of vault-sync, with a bare repo as the remote and a fake gpg (vault-helper.bash).
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031,SC2153 # Each test sets its own env: bats runs each test in a subshell. vault-helper.bash sets STATUS.
bats_require_minimum_version 1.5.0

load vault-helper

setup() {
  vault_setup
  VS="$BIN/vault-sync"
}

@test "a host that is not the leader makes no commit" {
  make_remote other-host
  clone_vault
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(git -C "$VAULT" rev-list --count HEAD)" -eq 1 ]
  [ "$(status_of host)" = pop-os ]
  [ "$(status_of leader)" = other-host ]
  [ "$(status_of error)" = null ]
  [ "$(status_of pending_changes)" -eq 1 ]
}

@test "the leader commits with a signature and pushes" {
  make_remote pop-os
  clone_vault
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 0 ]
  git -C "$VAULT" cat-file commit HEAD | grep -q '^gpgsig '
  [ "$(git -C "$VAULT" log -1 --format=%s)" = "vault: auto-commit from pop-os" ]
  git -C "$VAULT" log -1 --format=%b | grep -q 'new.md'
  grep -q -- '--pinentry-mode error' "$FAKE_LOG"
  [ "$(remote_head)" = "$(git -C "$VAULT" rev-parse HEAD)" ]
  [ "$(status_of leader)" = pop-os ]
  [ "$(status_of error)" = null ]
  [ "$(status_of pending_changes)" -eq 0 ]
  [[ "$(status_of last_push_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]
  [[ "$(status_of updated_at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]
}

@test "with no change the leader makes no commit and keeps the last push time" {
  make_remote pop-os
  clone_vault
  printf 'new\n' >"$VAULT/new.md"
  "$VS"
  last=$(status_of last_push_at)
  head=$(git -C "$VAULT" rev-parse HEAD)
  sleep 1
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(git -C "$VAULT" rev-parse HEAD)" = "$head" ]
  [ "$(status_of last_push_at)" = "$last" ]
  [ "$(status_of error)" = null ]
}

@test "the first status has no last push time" {
  make_remote pop-os
  clone_vault
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(status_of last_push_at)" = null ]
}

@test "an empty gpg cache keeps the changes on the disk and still pushes older commits" {
  make_remote pop-os
  clone_vault
  printf 'older\n' >"$VAULT/older.md"
  git -C "$VAULT" add -A
  git -C "$VAULT" commit -q -m older
  touch "$FAKE_GPG_LOCKED"
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(git -C "$VAULT" log -1 --format=%s)" = older ]
  [ "$(remote_file older.md)" = older ]
  [ "$(cat "$VAULT/new.md")" = new ]
  [ "$(status_of error)" = gpg-locked ]
  [ "$(status_of pending_changes)" -eq 1 ]
  [ "$(grep -c '^notify-send .*run gpg-unlock' "$FAKE_LOG")" -eq 1 ]
}

@test "the gpg-unlock notification shows at most once an hour" {
  make_remote pop-os
  clone_vault
  touch "$FAKE_GPG_LOCKED"
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(grep -c '^notify-send .*run gpg-unlock' "$FAKE_LOG")" -eq 1 ]
}

@test "after gpg-unlock the next run commits" {
  make_remote pop-os
  clone_vault
  touch "$FAKE_GPG_LOCKED"
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  rm "$FAKE_GPG_LOCKED"
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(remote_file new.md)" = new ]
  [ "$(status_of error)" = null ]
  [ "$(status_of pending_changes)" -eq 0 ]
}

@test "a leader that moved stops the commits and the push and notifies the waiting changes" {
  make_remote pop-os
  clone_vault
  remote_commit .vault-leader MBP-de-Awea
  head=$(remote_head)
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(git -C "$VAULT" rev-list --count HEAD)" -eq 1 ]
  [ "$(remote_head)" = "$head" ]
  [ "$(status_of leader)" = MBP-de-Awea ]
  [ "$(status_of error)" = leader-moved ]
  grep -q '^notify-send .*MBP-de-Awea' "$FAKE_LOG"
}

@test "a leader that moved with no change does not notify" {
  make_remote pop-os
  clone_vault
  remote_commit .vault-leader MBP-de-Awea
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(status_of error)" = leader-moved ]
  run ! grep -q '^notify-send' "$FAKE_LOG"
}

@test "a rejected push keeps the local commit and never forces" {
  make_remote pop-os
  clone_vault
  # A push from another machine that keeps pop-os as the leader: the fetch sees it,
  # but the local main does not have it.
  remote_commit elsewhere.md "from elsewhere"
  head=$(remote_head)
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(remote_head)" = "$head" ]
  [ "$(git -C "$VAULT" log -1 --format=%s)" = "vault: auto-commit from pop-os" ]
  [ "$(status_of error)" = push-rejected ]
  grep -q '^notify-send .*push' "$FAKE_LOG"
}

@test "a failed fetch makes no commit" {
  make_remote pop-os
  clone_vault
  git -C "$VAULT" remote set-url origin "$BATS_TEST_TMPDIR/gone.git"
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(git -C "$VAULT" rev-list --count HEAD)" -eq 1 ]
  [ "$(status_of error)" = fetch-failed ]
  [ "$(status_of pending_changes)" -eq 1 ]
}

@test "the next run commits the rest of a note that an agent wrote during a run" {
  make_remote pop-os
  clone_vault
  printf 'start\n' >"$VAULT/note.md"
  export FAKE_GPG_HOOK="printf 'end\\n' >>'$VAULT/note.md'"
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(remote_file note.md)" = start ]
  [ "$(status_of pending_changes)" -eq 1 ]
  run "$VS"
  [ "$status" -eq 0 ]
  [ "$(remote_file note.md)" = "$(printf 'start\nend')" ]
}

@test "git does not track the Signal inbox" {
  make_remote pop-os
  clone_vault
  mkdir -p "$VAULT/_inbox"
  printf 'signal\n' >"$VAULT/_inbox/msg.md"
  run "$VS"
  [ "$status" -eq 0 ]
  run ! git --git-dir="$REMOTE" cat-file -e main:_inbox/msg.md 2>/dev/null
  [ -f "$VAULT/_inbox/msg.md" ]
  [ "$(status_of pending_changes)" -eq 0 ]
}

@test "on macOS the host name comes from scutil and the notification from osascript" {
  export FAKE_OS=Darwin
  make_remote MBP-de-Awea
  clone_vault
  touch "$FAKE_GPG_LOCKED"
  printf 'new\n' >"$VAULT/new.md"
  run "$VS"
  [ "$status" -eq 1 ]
  [ "$(status_of host)" = MBP-de-Awea ]
  [ "$(status_of error)" = gpg-locked ]
  grep -q '^osascript .*run gpg-unlock' "$FAKE_LOG"
}

@test "with no git copy it fails and writes no status" {
  run "$VS"
  [ "$status" -eq 1 ]
  [ ! -e "$STATUS" ]
}

@test "the status file is valid JSON with the keys of the interface" {
  make_remote pop-os
  clone_vault
  "$VS"
  [ "$(jq -r 'keys | join(",")' "$STATUS")" = "error,host,last_push_at,leader,pending_changes,updated_at" ]
  [ "$(jq -r '.pending_changes | type' "$STATUS")" = number ]
}
