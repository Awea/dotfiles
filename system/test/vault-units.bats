#!/usr/bin/env bats
# Tests of make vault-units: it copies the timer of vault-sync and enables nothing.
# Run: bats system/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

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

# make claude-usage-units: the Alloy of the Claude usage of the leader (system/claude-usage).
usage_units() { run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" make -s -C "$REPO" claude-usage-units HOME="$H" os="$1"; }

@test "claude-usage-units on Linux copies the unit and the config, and enables nothing" {
  usage_units linux
  [ "$status" -eq 0 ]
  unit="$H/.config/systemd/user/claude-usage-alloy.service"
  [ -f "$unit" ] && [ ! -L "$unit" ]
  cmp -s "$REPO/system/claude-usage/config.alloy" "$H/.config/claude-usage/config.alloy"
  [ "$(cat "$FAKE_LOG")" = "systemctl --user daemon-reload" ]
  grep -q '^ExecStart=%h/.nix-profile/bin/alloy run .*--server.http.listen-addr=127.0.0.1:12346 .*%h/.config/claude-usage/config.alloy$' "$unit"
}

@test "claude-usage-units on macOS copies nothing yet and says so" {
  usage_units macos
  [ "$status" -eq 0 ]
  [ ! -e "$H/.config/claude-usage" ]
  [ ! -s "$FAKE_LOG" ]
  [[ "$output" == *"Linux only"* ]]
}

@test "home-manager installs Alloy" {
  grep -q '^    grafana-alloy$' "$REPO/config/nix/home.nix"
}

@test "the Claude usage files read the push URL from a local file and name no server" {
  grep -q '"/.config/claude-usage/push-url"' "$REPO/system/claude-usage/config.alloy"
  run grep -niE 'https?://[a-z]|[a-z0-9]\.(fr|com|net|org|io)\b' \
    "$REPO/system/claude-usage/config.alloy" "$REPO/system/claude-usage/claude-usage-alloy.service" \
    "$REPO/claude/otel-env.sh" "$REPO/claude/statusline.sh" "$REPO/bin.symlink/lib/vault.sh"
  [ "$status" -ne 0 ]
}
