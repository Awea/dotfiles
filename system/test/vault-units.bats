#!/usr/bin/env bats
# Tests of make vault-units (it copies the timer of vault-sync and enables nothing) and make
# claude-usage-units.
# Run: bats system/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
bats_require_minimum_version 1.5.0

setup() {
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H" "$BATS_TEST_TMPDIR/bin"
  export FAKE_LOG="$BATS_TEST_TMPDIR/fake.log"
  : >"$FAKE_LOG"
  printf '#!/bin/sh\necho "systemctl $*" >>"$FAKE_LOG"\n' >"$BATS_TEST_TMPDIR/bin/systemctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/systemctl"
}

units() { run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" make -s -C "$REPO" vault-units HOME="$H" os="$1"; }

@test "on Linux it copies the units, reloads systemd and enables nothing" {
  units linux
  [ "$status" -eq 0 ]
  [ -f "$H/.config/systemd/user/vault-sync.service" ] && [ ! -L "$H/.config/systemd/user/vault-sync.service" ]
  [ -f "$H/.config/systemd/user/vault-sync.timer" ] && [ ! -L "$H/.config/systemd/user/vault-sync.timer" ]
  [ "$(cat "$FAKE_LOG")" = "systemctl --user daemon-reload" ]
  grep -qx 'ExecStart=%h/.bin/vault-sync' "$H/.config/systemd/user/vault-sync.service"
  grep -qx 'OnUnitActiveSec=5min' "$H/.config/systemd/user/vault-sync.timer"
}

@test "on macOS it copies a disabled LaunchAgent that runs every 300 seconds" {
  units macos
  [ "$status" -eq 0 ]
  plist="$H/Library/LaunchAgents/fr.awea.vault-sync.plist"
  [ -f "$plist" ] && [ ! -L "$plist" ]
  [ ! -s "$FAKE_LOG" ]
  python3 -I -c '
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
assert d["Label"] == "fr.awea.vault-sync", d
assert d["StartInterval"] == 300, d
assert d["Disabled"] is True, d
assert d["ProgramArguments"][-1].endswith("exec \"$HOME/.bin/vault-sync\""), d
' "$plist"
}

# make claude-usage-units: the Alloy of the Claude usage of a usage host (system/claude-usage).
# A fake launchctl logs its calls, and its print says that no agent is loaded.
usage_units() {
  printf '#!/bin/sh\necho "launchctl $*" >>"$FAKE_LOG"\n[ "$1" != print ]\n' >"$BATS_TEST_TMPDIR/bin/launchctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/launchctl"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" make -s -C "$REPO" claude-usage-units HOME="$H" os="$1"
}

give_password() { mkdir -p "$H/.config/claude-usage" && echo secret >"$H/.config/claude-usage/push-password"; }

PLIST_LABEL=fr.awea.claude-usage-alloy

@test "claude-usage-units on Linux with a push password copies the unit and the config, enables and restarts it" {
  give_password
  usage_units linux
  [ "$status" -eq 0 ]
  unit="$H/.config/systemd/user/claude-usage-alloy.service"
  [ -f "$unit" ] && [ ! -L "$unit" ]
  cmp -s "$REPO/system/claude-usage/config.alloy" "$H/.config/claude-usage/config.alloy"
  [ "$(cat "$FAKE_LOG")" = "systemctl --user daemon-reload
systemctl --user enable claude-usage-alloy.service
systemctl --user restart --no-block claude-usage-alloy.service" ]
}

@test "claude-usage-units on Linux with no push password stops and disables the unit, and says so" {
  usage_units linux
  [ "$status" -eq 0 ]
  [ -f "$H/.config/systemd/user/claude-usage-alloy.service" ]
  [ "$(cat "$FAKE_LOG")" = "systemctl --user daemon-reload
systemctl --user disable --now claude-usage-alloy.service" ]
  [[ "$output" == *"no push password"* ]]
}

@test "the unit pushes with the short host name as the user" {
  unit="$REPO/system/claude-usage/claude-usage-alloy.service"
  grep -qx 'Environment=CLAUDE_USAGE_PUSH_USER=%l' "$unit"
  grep -q '^ExecStart=%h/.nix-profile/bin/alloy run .*--server.http.listen-addr=127.0.0.1:12346 .*%h/.config/claude-usage/config.alloy$' "$unit"
}

@test "claude-usage-units on macOS with a push password copies the LaunchAgent and the config, and loads it again" {
  give_password
  usage_units macos
  [ "$status" -eq 0 ]
  plist="$H/Library/LaunchAgents/$PLIST_LABEL.plist"
  [ -f "$plist" ] && [ ! -L "$plist" ]
  cmp -s "$REPO/system/claude-usage/config.alloy" "$H/.config/claude-usage/config.alloy"
  [ "$(cat "$FAKE_LOG")" = "launchctl bootout gui/$(id -u)/$PLIST_LABEL
launchctl print gui/$(id -u)/$PLIST_LABEL
launchctl bootstrap gui/$(id -u) $plist" ]
}

@test "claude-usage-units on macOS with no push password unloads the LaunchAgent, and says so" {
  usage_units macos
  [ "$status" -eq 0 ]
  [ -f "$H/Library/LaunchAgents/$PLIST_LABEL.plist" ]
  [[ "$output" == *"no push password"* ]]
  grep -qx "launchctl bootout gui/$(id -u)/$PLIST_LABEL" "$FAKE_LOG"
  run ! grep -q 'bootstrap\|systemctl' "$FAKE_LOG"
}

@test "the LaunchAgent starts at login, restarts after a failure and runs in the background" {
  python3 -I -c '
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
assert d["Label"] == sys.argv[2], d
assert d["RunAtLoad"] is True, d
assert d["KeepAlive"] == {"SuccessfulExit": False}, d
assert d["ThrottleInterval"] == 30, d
assert d["ProcessType"] == "Background", d
assert d["ProgramArguments"][:2] == ["/bin/sh", "-c"], d
' "$REPO/system/claude-usage/$PLIST_LABEL.plist" "$PLIST_LABEL"
}

# agent_script: run the shell line of the LaunchAgent with a fake scutil and a fake alloy,
# which print the push user and the arguments.
agent_script() {
  mkdir -p "$H/.nix-profile/bin" "$H/Library/Logs"
  printf '#!/bin/sh\n[ "$*" = "--get LocalHostName" ] && echo My-Mac\n' >"$H/.nix-profile/bin/scutil"
  printf '#!/bin/sh\necho "user=$CLAUDE_USAGE_PUSH_USER args=$*"\n' >"$H/.nix-profile/bin/alloy"
  chmod +x "$H/.nix-profile/bin/scutil" "$H/.nix-profile/bin/alloy"
  line=$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["ProgramArguments"][2])' \
    "$REPO/system/claude-usage/$PLIST_LABEL.plist")
  run env -i HOME="$H" USER=awea /bin/sh -c "$line"
}

@test "the LaunchAgent runs Alloy with the LocalHostName as the push user, and logs to Library/Logs" {
  give_password
  agent_script
  [ "$status" -eq 0 ]
  log="$H/Library/Logs/claude-usage-alloy.log"
  grep -q "^user=My-Mac args=run --disable-reporting --server.http.listen-addr=127.0.0.1:12346 --storage.path=$H/.local/state/claude-usage/alloy $H/.config/claude-usage/config.alloy$" "$log"
}

@test "the LaunchAgent exits 0 and runs no Alloy with no push password" {
  agent_script
  [ "$status" -eq 0 ]
  [ ! -s "$H/Library/Logs/claude-usage-alloy.log" ]
}

@test "the Alloy config pushes with the user of CLAUDE_USAGE_PUSH_USER" {
  grep -q 'username *= *coalesce(sys.env("CLAUDE_USAGE_PUSH_USER"), constants.hostname)' "$REPO/system/claude-usage/config.alloy"
  run ! grep -q '"leader"' "$REPO/system/claude-usage/config.alloy"
  if command -v alloy >/dev/null; then alloy fmt "$REPO/system/claude-usage/config.alloy" >/dev/null; fi
}

@test "home-manager installs Alloy" {
  grep -q '^    grafana-alloy$' "$REPO/config/nix/home.nix"
}

@test "the Claude usage files read the push URL from a local file and name no server" {
  grep -q '"/.config/claude-usage/push-url"' "$REPO/system/claude-usage/config.alloy"
  # The DOCTYPE of a plist names apple.com: it is no server of the push.
  run bash -c 'cat "$@" | grep -v "^<!DOCTYPE plist" | grep -niE "https?://[a-z]|[a-z0-9]\.(fr|com|net|org|io)\b"' _ \
    "$REPO/system/claude-usage/config.alloy" "$REPO/system/claude-usage/claude-usage-alloy.service" \
    "$REPO/system/claude-usage/$PLIST_LABEL.plist" \
    "$REPO/claude/otel-env.sh" "$REPO/claude/statusline.sh" "$REPO/bin.symlink/lib/vault.sh"
  [ "$status" -ne 0 ]
}
