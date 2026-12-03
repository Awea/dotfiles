#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
# Tests for board-scan.sh merged. A fake vault and a fake forge-find in the test folder.

setup() {
  PLUGIN_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V="$OBSIDIAN_VAULT_PATH"
  mkdir -p "$HOME" "$V/Boards"
  export FAKE_FORGE="$BATS_TEST_TMPDIR/forge"
  mkdir -p "$FAKE_FORGE"
  : >"$FAKE_FORGE/calls.log"
  export FORGE_FIND_BIN="$BATS_TEST_TMPDIR/forge-find"
  cat >"$FORGE_FIND_BIN" <<'FAKE'
#!/usr/bin/env bash
echo "$* GH_TOKEN=${GH_TOKEN:-} FORGEJO_ACCESS_TOKEN=${FORGEJO_ACCESS_TOKEN:-}" >>"$FAKE_FORGE/calls.log"
while [ $# -gt 0 ]; do
  case $1 in -H) h=$2 ;; -R) r=$2 ;; -i) n=$2 ;; esac
  shift
done
[ -f "$FAKE_FORGE/sleep_$n" ] && exec sleep 20
[ -f "$FAKE_FORGE/long_$n" ] && { printf 'x%.0s' $(seq 300) >&2; exit 1; }
f="$FAKE_FORGE/${h}_${r%/*}_${r#*/}_$n"
if [ -f "$f" ]; then
  echo "https://$h/$r"
  echo "#$n $(cat "$f") PR title"
else
  echo "forge-find: HTTP 404" >&2
  exit 1
fi
FAKE
  chmod +x "$FORGE_FIND_BIN"
  unset GH_TOKEN FORGEJO_ACCESS_TOKEN BOARD_SCAN_FORGE_TOKENS_ONLY
}

# Write the board main with the Waiting On cards given as "title|context" pairs.
make_board() {
  {
    printf -- '---\nkanban-plugin: board\n---\n\n## ⏳ Waiting On\n\n'
    local c
    for c in "$@"; do
      printf -- '- [ ] 🟢 **[alpha] %s**\n\t%s\n' "${c%%|*}" "${c#*|}"
    done
  } >"$V/Boards/main.md"
}

state() { printf "%s" "$5" >"$FAKE_FORGE/$1_$2_$3_$4"; }
scan() { "$PLUGIN_DIR/board-scan.sh" merged main; }

@test "merged prints the merged and the closed PR of Waiting On cards, not the open one" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1" \
    "Two|waits for merge: https://github.com/Awea/x/pull/2" \
    "Three|waits for merge: https://github.com/Awea/x/pull/3"
  state github.com Awea x 1 merged
  state github.com Awea x 2 closed
  state github.com Awea x 3 open
  run scan
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "$(echo "${lines[0]}" | jq -r .state)" = merged ]
  [ "$(echo "${lines[1]}" | jq -r .state)" = closed ]
  [ "$(echo "${lines[0]}" | jq -r .title)" = "[alpha] One" ]
  [ "$(echo "${lines[1]}" | jq -r .title)" = "[alpha] Two" ]
  [ "${lines[2]}" = '{"board":"main","checked":3,"merged":2,"failed":0,"skipped":0}' ]
}

@test "merged ignores a PR link with no fixed text and a fixed text outside Waiting On" {
  make_board "One|[PR #5](https://github.com/Awea/x/pull/5) merged."
  printf '\n## 📥 Backlog\n\n- [ ] **[alpha] Six**\n\twaits for merge: https://github.com/Awea/x/pull/6\n' >>"$V/Boards/main.md"
  run scan
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == *'"checked":0'* ]]
  [ ! -s "$FAKE_FORGE/calls.log" ]
}

@test "merged reads each PR of a card that waits for 2 PRs" {
  make_board "Both|waits for merge: https://github.com/Awea/x/pull/1 and waits for merge: https://github.com/Awea/x/pull/2."
  state github.com Awea x 1 merged
  state github.com Awea x 2 merged
  run scan
  [ "${#lines[@]}" -eq 3 ]
  [ "$(echo "${lines[0]}" | jq -r .title)" = "$(echo "${lines[1]}" | jq -r .title)" ]
  [ "$(echo "${lines[1]}" | jq -r .url)" = "https://github.com/Awea/x/pull/2" ]
}

@test "merged gives the worker address and not a session ID or a SHA" {
  make_board 'One|waits for merge: https://github.com/Awea/x/pull/1 9c07fa48 session `a4890ba4-8163-44d1-b699-3d63aef67c9f` ec1c65b0-x [[Projects/a]]'
  state github.com Awea x 1 merged
  run scan
  [ "$(echo "${lines[0]}" | jq -c .addresses)" = '["9c07fa48"]' ]
}

@test "merged gives an error line for a failed read and a non-PR URL, and exits 0" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1" \
    "Two|waits for merge: https://github.com/Awea/x/issues/4"
  run scan
  [ "$status" -eq 0 ]
  [[ "$(echo "${lines[0]}" | jq -r .error)" == *"HTTP 404"* ]]
  [ "$(echo "${lines[1]}" | jq -r .error)" = "not a PR URL" ]
  [[ "${lines[2]}" == *'"failed":2'* ]]
}

@test "merged reads a Forgejo pulls URL" {
  make_board "One|waits for merge: https://git.example/m/orchard/pulls/1561"
  state git.example m orchard 1561 merged
  run scan
  [ "$(echo "${lines[0]}" | jq -r .state)" = merged ]
  grep -q -- '-H git.example -R m/orchard -i 1561' "$FAKE_FORGE/calls.log"
}

@test "with tokens only, merged uses the token of the owner and skips an owner with no token" {
  make_board "One|waits for merge: https://github.com/studio-org/web/pull/1" \
    "Two|waits for merge: https://github.com/wearemd/sp/pull/2" \
    "Three|waits for merge: https://git.example/m/orchard/pulls/3"
  state github.com studio-org web 1 open
  export BOARD_SCAN_FORGE_TOKENS_ONLY=1 GH_TOKEN_STUDIO_ORG=tok-o
  run scan
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 1 ]
  grep -q 'GH_TOKEN=tok-o' "$FAKE_FORGE/calls.log"
  [[ "${lines[-1]}" == *'"checked":1,"merged":0,"failed":0,"skipped":2'* ]]
}

@test "with no tokens-only flag, merged calls forge-find with the env of the caller" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1"
  state github.com Awea x 1 open
  run scan
  grep -q 'GH_TOKEN= ' "$FAKE_FORGE/calls.log"
  [[ "${lines[-1]}" == *'"skipped":0'* ]]
}

@test "merged with no BOARD is a usage error" {
  run --separate-stderr "$PLUGIN_DIR/board-scan.sh" merged
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"usage: board-scan.sh merged BOARD"* ]]
}

@test "with tokens only, merged calls forge-find for a Forgejo PR when FORGEJO_ACCESS_TOKEN is set" {
  make_board "One|waits for merge: https://git.example/m/orchard/pulls/3"
  state git.example m orchard 3 open
  export BOARD_SCAN_FORGE_TOKENS_ONLY=1 FORGEJO_ACCESS_TOKEN=fj-tok
  run scan
  grep -q 'FORGEJO_ACCESS_TOKEN=fj-tok' "$FAKE_FORGE/calls.log"
  [[ "${lines[-1]}" == *'"checked":1'*'"skipped":0'* ]]
}

@test "merged cuts an error text at 200 characters" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1"
  : >"$FAKE_FORGE/long_1"
  run scan
  [ "$(echo "${lines[0]}" | jq -r '.error | length')" -eq 200 ]
}

@test "merged stops a read with no answer and still gives the other PRs" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1" \
    "Two|waits for merge: https://github.com/Awea/x/pull/2"
  state github.com Awea x 1 merged
  state github.com Awea x 2 merged
  : >"$FAKE_FORGE/sleep_1"
  export BOARD_SCAN_FORGE_TIMEOUT=1
  start=$SECONDS
  run scan
  [ $((SECONDS - start)) -lt 5 ]
  [ "$(echo "${lines[0]}" | jq -r .error)" = "no answer in 1 s" ]
  [ "$(echo "${lines[1]}" | jq -r .state)" = merged ]
  [[ "${lines[2]}" == *'"failed":1'* ]]
}

@test "merged reads a PR URL that ends before a backtick" {
  make_board 'One|`waits for merge: https://github.com/Awea/x/pull/5`'
  state github.com Awea x 5 merged
  run scan
  [ "$status" -eq 0 ]
  [ "$(echo "${lines[0]}" | jq -r .state)" = merged ]
}
