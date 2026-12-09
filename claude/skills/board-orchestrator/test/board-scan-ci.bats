#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
# Tests for board-scan.sh ci. A fake vault, a fake switchboard service and a fake
# forge-checks in the test folder.
load helper

setup() {
  PLUGIN_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V="$OBSIDIAN_VAULT_PATH"
  mkdir -p "$HOME" "$V/Boards"
  export FAKE_FORGE="$BATS_TEST_TMPDIR/forge"
  mkdir -p "$FAKE_FORGE"
  : >"$FAKE_FORGE/calls.log"
  export FORGE_CHECKS_BIN="$BATS_TEST_TMPDIR/forge-checks"
  # The fake prints the head line and the last line of forge-checks for the state in the
  # fixture file of the PR number or the SHA, with the exit code of that state.
  cat >"$FORGE_CHECKS_BIN" <<'FAKE'
#!/usr/bin/env bash
echo "$* GH_TOKEN=${GH_TOKEN:-} FORGEJO_ACCESS_TOKEN=${FORGEJO_ACCESS_TOKEN:-}" >>"$FAKE_FORGE/calls.log"
sha='' n=''
while [ $# -gt 0 ]; do
  case $1 in -H) h=$2; shift ;; -R) r=$2; shift ;; -c) sha=$2; shift ;; *) n=$1 ;; esac
  shift
done
id=${sha:-$n}
[ -f "$FAKE_FORGE/sleep_$id" ] && exec sleep 20
# A late answer: the read gives its output when the watchdog stops it, with the exit code
# in the late file.
if [ -f "$FAKE_FORGE/late_$id" ]; then
  trap 'echo "https://$h/$r/pull/$n #$n abc1234"; cat "$FAKE_FORGE/${h}_${r%/*}_${r#*/}_$id"; echo; exit "$(cat "$FAKE_FORGE/late_$id")"' TERM
  sleep 20 &
  wait
fi
f="$FAKE_FORGE/${h}_${r%/*}_${r#*/}_$id"
[ -f "$f" ] || { echo "forge-checks: HTTP 404" >&2; exit 1; }
if [ -n "$sha" ]; then echo "https://$h/$r/commit/$sha abc1234"; else echo "https://$h/$r/pull/$n #$n abc1234"; fi
case $(cat "$f") in
  green) echo "pass build"; echo green; exit 0 ;;
  red) echo "fail build"; echo red; exit 3 ;;
  running) echo "running build"; echo running; exit 4 ;;
  none) echo "no checks"; exit 5 ;;
esac
FAKE
  chmod +x "$FORGE_CHECKS_BIN"
  export FORGE_FIND_BIN="$BATS_TEST_TMPDIR/forge-find"
  printf '#!/usr/bin/env bash\necho "find $*" >>"$FAKE_FORGE/calls.log"\nexit 1\n' >"$FORGE_FIND_BIN"
  chmod +x "$FORGE_FIND_BIN"
  unset GH_TOKEN FORGEJO_ACCESS_TOKEN BOARD_SCAN_FORGE_TOKENS_ONLY
  fake_scan
  : >"$FAKE_SCAN_DIR/card.out"
}

teardown() { stop_scan; }

SHA=0123456789abcdef0123456789abcdef01234567

# The card answer of the fake switchboard service: the Waiting On cards given as
# "title|context" pairs.
make_board() {
  local c
  for c in "$@"; do fake_card "⏳ Waiting On" "[alpha] ${c%%|*}" "${c#*|}"; done
}

state() { printf "%s" "$5" >"$FAKE_FORGE/$1_$2_$3_$4"; }
scan() { "$PLUGIN_DIR/board-scan.sh" ci main; }

@test "ci prints a line for each CI URL of Waiting On cards, with its state and sha" {
  make_board "One|waits for ci: https://github.com/Awea/x/pull/1" \
    "Two|waits for ci: https://github.com/Awea/x/commit/$SHA" \
    "Three|waits for ci: https://github.com/Awea/x/pull/3" \
    "Four|waits for ci: https://git.example/m/orchard/pulls/4"
  state github.com Awea x 1 green
  state github.com Awea x "$SHA" red
  state github.com Awea x 3 running
  state git.example m orchard 4 none
  run scan
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 5 ]
  [ "$(jq -r .state <<<"${lines[0]}")" = green ]
  [ "$(jq -r .state <<<"${lines[1]}")" = red ]
  [ "$(jq -r .state <<<"${lines[2]}")" = running ]
  [ "$(jq -r .state <<<"${lines[3]}")" = none ]
  [ "$(jq -r .sha <<<"${lines[1]}")" = abc1234 ]
  [ "$(jq -r .title <<<"${lines[0]}")" = "[alpha] One" ]
  [ "$(jq -r .url <<<"${lines[1]}")" = "https://github.com/Awea/x/commit/$SHA" ]
  [ "${lines[4]}" = '{"board":"main","checked":4,"ended":3,"failed":0,"skipped":0}' ]
}

@test "ci calls forge-checks with -c for a commit URL and with the number for a PR URL" {
  make_board "One|waits for ci: https://github.com/Awea/x/pull/1" \
    "Two|waits for ci: https://git.example/m/orchard/commit/$SHA"
  state github.com Awea x 1 green
  state git.example m orchard "$SHA" green
  run scan
  grep -q -- '^-H github.com -R Awea/x 1 ' "$FAKE_FORGE/calls.log"
  grep -q -- "^-H git.example -R m/orchard -c $SHA " "$FAKE_FORGE/calls.log"
}

@test "ci reads only the ci URL of a line that also waits for a merge, and merged only the merge URL" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1, waits for ci: https://github.com/Awea/x/pull/2"
  state github.com Awea x 2 green
  run scan
  [ "${#lines[@]}" -eq 2 ]
  [ "$(jq -r .url <<<"${lines[0]}")" = "https://github.com/Awea/x/pull/2" ]
  [ "$(grep -c . "$FAKE_FORGE/calls.log")" -eq 1 ]
  : >"$FAKE_FORGE/calls.log"
  run "$PLUGIN_DIR/board-scan.sh" merged main
  [ "$(grep -c . "$FAKE_FORGE/calls.log")" -eq 1 ]
  grep -q '^find -H github.com -R Awea/x -i 1$' "$FAKE_FORGE/calls.log"
}

@test "ci gives an error line for a short SHA or a branch URL, with no forge call" {
  make_board "One|waits for ci: https://github.com/Awea/x/commit/0123456" \
    "Two|waits for ci: https://github.com/Awea/x/tree/main"
  run scan
  [ "$status" -eq 0 ]
  [ "$(jq -r .error <<<"${lines[0]}")" = "not a PR or commit URL" ]
  [ "$(jq -r .error <<<"${lines[1]}")" = "not a PR or commit URL" ]
  [ "${lines[2]}" = '{"board":"main","checked":0,"ended":0,"failed":2,"skipped":0}' ]
  [ ! -s "$FAKE_FORGE/calls.log" ]
}

@test "ci gives an error line when forge-checks exits 1, and exits 0" {
  make_board "One|waits for ci: https://github.com/Awea/x/pull/1"
  run scan
  [ "$status" -eq 0 ]
  [[ "$(jq -r .error <<<"${lines[0]}")" == *"HTTP 404"* ]]
  [[ "${lines[1]}" == *'"failed":1'* ]]
}

@test "with tokens only, ci uses the token of the owner and skips an owner with no token" {
  make_board "One|waits for ci: https://github.com/studio-org/web/pull/1" \
    "Two|waits for ci: https://github.com/wearemd/sp/pull/2" \
    "Three|waits for ci: https://git.example/m/orchard/pulls/3"
  state github.com studio-org web 1 running
  export BOARD_SCAN_FORGE_TOKENS_ONLY=1 GH_TOKEN_STUDIO_ORG=tok-o
  run scan
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 1 ]
  grep -q 'GH_TOKEN=tok-o' "$FAKE_FORGE/calls.log"
  [[ "${lines[-1]}" == *'"checked":1,"ended":0,"failed":0,"skipped":2'* ]]
}

@test "ci stops a read with no answer and still gives the other URLs" {
  make_board "One|waits for ci: https://github.com/Awea/x/pull/1" \
    "Two|waits for ci: https://github.com/Awea/x/pull/2"
  state github.com Awea x 1 green
  state github.com Awea x 2 green
  : >"$FAKE_FORGE/sleep_1"
  export BOARD_SCAN_FORGE_TIMEOUT=1
  start=$SECONDS
  run scan
  [ $((SECONDS - start)) -lt 5 ]
  [ "$(jq -r .error <<<"${lines[0]}")" = "no answer in 1 s" ]
  [ "$(jq -r .state <<<"${lines[1]}")" = green ]
}

@test "ci keeps the output of a read that ends with its own exit code when the watchdog stops it" {
  make_board "One|waits for ci: https://github.com/Awea/x/pull/1" \
    "Two|waits for ci: https://github.com/Awea/x/pull/2"
  state github.com Awea x 1 green
  state github.com Awea x 2 red
  echo 0 >"$FAKE_FORGE/late_1"
  echo 3 >"$FAKE_FORGE/late_2"
  BOARD_SCAN_FORGE_TIMEOUT=1 run scan
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"${lines[0]}")" = green ]
  [ "$(jq -r .state <<<"${lines[1]}")" = red ]
}

@test "ci gives the worker address and not a session ID or a SHA" {
  make_board 'One|waits for ci: https://github.com/Awea/x/pull/1 9c07fa48 session `a4890ba4-8163-44d1-b699-3d63aef67c9f` [[Projects/a]]'
  state github.com Awea x 1 red
  run scan
  [ "$(jq -c .addresses <<<"${lines[0]}")" = '["9c07fa48"]' ]
}

@test "ci with no BOARD is a usage error" {
  run --separate-stderr "$PLUGIN_DIR/board-scan.sh" ci
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"usage: board-scan.sh ci BOARD"* ]]
}
