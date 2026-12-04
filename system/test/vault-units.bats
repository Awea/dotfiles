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
