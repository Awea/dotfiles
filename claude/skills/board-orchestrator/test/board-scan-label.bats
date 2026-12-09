#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
# Tests for board-scan.sh label. A fake vault, a fake switchboard service and a fake
# forge-find in the test folder.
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
  export FORGE_FIND_BIN="$BATS_TEST_TMPDIR/forge-find"
  # The fake prints the PR line, then with -l a line "label NAME" for each word of the
  # labels file of the PR.
  cat >"$FORGE_FIND_BIN" <<'FAKE'
#!/usr/bin/env bash
echo "$* GH_TOKEN=${GH_TOKEN:-} FORGEJO_ACCESS_TOKEN=${FORGEJO_ACCESS_TOKEN:-}" >>"$FAKE_FORGE/calls.log"
l=''
while [ $# -gt 0 ]; do
  case $1 in -H) h=$2 ;; -R) r=$2 ;; -i) n=$2 ;; -l) l=1 ;; esac
  shift
done
[ -f "$FAKE_FORGE/sleep_$n" ] && exec sleep 20
f="$FAKE_FORGE/${h}_${r%/*}_${r#*/}_$n"
[ -f "$f" ] || { echo "forge-find: HTTP 404" >&2; exit 1; }
echo "https://$h/$r"
echo "#$n open PR title"
if [ -n "$l" ]; then
  for label in $(cat "$f"); do echo "label $label"; done
fi
FAKE
  chmod +x "$FORGE_FIND_BIN"
  unset GH_TOKEN FORGEJO_ACCESS_TOKEN BOARD_SCAN_FORGE_TOKENS_ONLY FORGE_FIND_FORGEJO_HOSTS
  export XDG_CONFIG_HOME="$HOME/.config"
  fake_scan
  : >"$FAKE_SCAN_DIR/card.out"
}

teardown() { stop_scan; }

# The card answer of the fake switchboard service: the Waiting On cards given as
# "title|context" pairs.
make_board() {
  local c
  for c in "$@"; do fake_card "⏳ Waiting On" "[alpha] ${c%%|*}" "${c#*|}"; done
}

# labels HOST OWNER REPO N LABEL...: the labels of a PR.
labels() { printf "%s " "${@:5}" >"$FAKE_FORGE/$1_$2_$3_$4"; }
scan() { "$PLUGIN_DIR/board-scan.sh" label main; }
# deploy_label TEXT: the vault file of the deploy labels, and git.forge.test as the Forgejo
# host of forge-find.
deploy_label() {
  mkdir -p "$V/_board-resources" "$XDG_CONFIG_HOME/forge-find"
  printf '%s' "$1" >"$V/_board-resources/deploy-label"
  printf 'export FORGE_FIND_FORGEJO_HOSTS="git.forge.test"\n' >"$XDG_CONFIG_HOME/forge-find/config"
}

@test "label prints the PR that has the label, not the PR without it" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/1 deployed" \
    "Two|waits for label: https://github.com/Awea/x/pull/2 deployed."
  labels github.com Awea x 1 bug deployed
  labels github.com Awea x 2 bug
  run scan
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = '{"title":"[alpha] One","url":"https://github.com/Awea/x/pull/1","label":"deployed","state":"labeled","addresses":[]}' ]
  [ "${lines[1]}" = '{"board":"main","checked":2,"labeled":1,"failed":0,"skipped":0}' ]
  grep -q -- '-H github.com -R Awea/x -i 1 -l' "$FAKE_FORGE/calls.log"
}

@test "label compares the label with no case" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/1 deployed"
  labels github.com Awea x 1 Deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -r .label)" = deployed ]
  [[ "${lines[-1]}" == *'"labeled":1'* ]]
}

@test "label reads only the label wait of a card that also waits for a merge" {
  make_board "One|waits for merge: https://github.com/Awea/x/pull/1, waits for label: https://github.com/Awea/x/pull/2 deployed"
  labels github.com Awea x 1 deployed
  labels github.com Awea x 2 deployed
  run scan
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 1 ]
  grep -q -- '-i 2 -l' "$FAKE_FORGE/calls.log"
  [ "$(echo "${lines[0]}" | jq -r .url)" = "https://github.com/Awea/x/pull/2" ]
}

@test "label gives an error line for a URL with no label word, and reads no forge" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/3" \
    "Two|waits for label: https://github.com/Awea/x/pull/4, waits for ci: https://github.com/Awea/x/pull/4"
  labels github.com Awea x 3 waits
  labels github.com Awea x 4 waits
  run scan
  [ "$status" -eq 0 ]
  [ "$(echo "${lines[0]}" | jq -r .error)" = "no label" ]
  [ "$(echo "${lines[1]}" | jq -r .error)" = "no label" ]
  [ "${lines[2]}" = '{"board":"main","checked":0,"labeled":0,"failed":2,"skipped":0}' ]
  [ ! -s "$FAKE_FORGE/calls.log" ]
}

@test "label takes no worker address as the label" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/1 9c07fa48 session"
  labels github.com Awea x 1 deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -r .error)" = "no label" ]
  [ "$(echo "${lines[0]}" | jq -c .addresses)" = null ]
  [ ! -s "$FAKE_FORGE/calls.log" ]
}

@test "label takes a label in quotes" {
  make_board 'One|waits for label: https://github.com/Awea/x/pull/1 "deployed".'
  labels github.com Awea x 1 deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -r .label)" = deployed ]
  [[ "${lines[-1]}" == *'"labeled":1'* ]]
}

@test "label gives an error line for a failed read and a non-PR URL, and exits 0" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/1 deployed" \
    "Two|waits for label: https://github.com/Awea/x/issues/4 deployed"
  run scan
  [ "$status" -eq 0 ]
  [[ "$(echo "${lines[0]}" | jq -r .error)" == *"HTTP 404"* ]]
  [ "$(echo "${lines[1]}" | jq -r .error)" = "not a PR URL" ]
  [[ "${lines[2]}" == *'"failed":2'* ]]
}

@test "label gives the worker address" {
  make_board 'One|waits for label: https://github.com/Awea/x/pull/1 deployed 9c07fa48 session `a4890ba4-8163-44d1-b699-3d63aef67c9f`'
  labels github.com Awea x 1 deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -c .addresses)" = '["9c07fa48"]' ]
}

@test "label reads a Forgejo pulls URL and a label that ends before a backtick" {
  make_board 'One|`waits for label: https://git.example/m/orchard/pulls/1561 deployed`'
  labels git.example m orchard 1561 deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -r .label)" = deployed ]
  grep -q -- '-H git.example -R m/orchard -i 1561 -l' "$FAKE_FORGE/calls.log"
}

@test "with tokens only, label uses the token of the owner and skips an owner with no token" {
  make_board "One|waits for label: https://github.com/studio-org/web/pull/1 deployed" \
    "Two|waits for label: https://github.com/wearemd/sp/pull/2 deployed"
  labels github.com studio-org web 1 bug
  export BOARD_SCAN_FORGE_TOKENS_ONLY=1 GH_TOKEN_STUDIO_ORG=tok-o
  run scan
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 1 ]
  grep -q 'GH_TOKEN=tok-o' "$FAKE_FORGE/calls.log"
  [[ "${lines[-1]}" == *'"checked":1,"labeled":0,"failed":0,"skipped":1'* ]]
}

@test "label stops a read with no answer and still gives the other PRs" {
  make_board "One|waits for label: https://github.com/Awea/x/pull/1 deployed" \
    "Two|waits for label: https://github.com/Awea/x/pull/2 deployed"
  labels github.com Awea x 1 deployed
  labels github.com Awea x 2 deployed
  : >"$FAKE_FORGE/sleep_1"
  export BOARD_SCAN_FORGE_TIMEOUT=1
  run scan
  [ "$status" -eq 0 ]
  [ "$(echo "${lines[0]}" | jq -r .error)" = "no answer in 1 s" ]
  [ "$(echo "${lines[1]}" | jq -r .state)" = labeled ]
}

@test "label with no BOARD is a usage error" {
  run --separate-stderr "$PLUGIN_DIR/board-scan.sh" label
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"usage: board-scan.sh label BOARD"* ]]
}

@test "label: a PR of a deploy label repo waits for the deploy label with no clause" {
  make_board "Deploy|[PR #1805](https://git.forge.test/M/shop/pulls/1805) is merged, see https://git.forge.test/m/shop/pulls/1805. Not https://git.forge.test/m/other/pulls/2 or https://git.forge.test/m/shop/issues/3. 69053b24"
  deploy_label $'# board repo label\nmain git.forge.test/m/shop deployed\n\n'
  labels git.forge.test M shop 1805 Deployed
  labels git.forge.test m other 2 deployed
  run --separate-stderr scan
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = '{"title":"[alpha] Deploy","url":"https://git.forge.test/M/shop/pulls/1805","label":"deployed","state":"labeled","addresses":["69053b24"]}' ]
  [ "${lines[1]}" = '{"board":"main","checked":1,"labeled":1,"failed":0,"skipped":0}' ]
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 1 ]
  [ -z "$stderr" ]
}

@test "label: a label clause of a PR wins over the deploy label, and merged reads no deploy wait" {
  make_board "One|waits for label: https://git.forge.test/m/shop/pulls/7 deploy/indexer, waits for merge: https://git.forge.test/m/shop/pulls/7" \
    "Two|see https://git.forge.test/m/shop/pulls/8"
  deploy_label 'main git.forge.test/m/shop deployed'
  labels git.forge.test m shop 7 deploy/indexer deployed
  labels git.forge.test m shop 8 deployed
  run scan
  [ "$(echo "${lines[0]}" | jq -r '.url + " " + .label')" = "https://git.forge.test/m/shop/pulls/7 deploy/indexer" ]
  [ "$(echo "${lines[1]}" | jq -r '.url + " " + .label')" = "https://git.forge.test/m/shop/pulls/8 deployed" ]
  [ "${lines[2]}" = '{"board":"main","checked":2,"labeled":2,"failed":0,"skipped":0}' ]
  run "$PLUGIN_DIR/board-scan.sh" merged main
  [ "${lines[0]}" = '{"board":"main","checked":1,"merged":0,"failed":0,"skipped":0}' ]
}

@test "label skips a deploy label line of another board, a bad line and a host that is not a known forge" {
  make_board "One|https://git.forge.test/m/ok/pulls/1 https://github.com/Awea/x/pull/2 https://git.forge.test/m/shop/pulls/3 https://git.forge.test/m/gallery/pulls/4 https://codeberg.org/m/cb/pulls/5 https://git.forge.test/m/bad/pulls/6"
  deploy_label 'gallery git.forge.test/m/gallery deployed
main git.forge.test/m deployed
main git.forge.test/m/bad/ deployed
main git.forge.test/../shop deployed
main git.forge.test/m/shop
main git.forge.test/m/shop deployed now
main git.forge.test/m/shop de"ployed
main codeberg.org/m/cb deployed
main github.com/Awea/x shipped
main git.forge.test/m/ok deployed # the bot label'
  labels git.forge.test m ok 1 deployed
  labels github.com Awea x 2 shipped
  run --separate-stderr scan
  [ "$(echo "${lines[0]}" | jq -r .url)" = https://git.forge.test/m/ok/pulls/1 ]
  [ "$(echo "${lines[1]}" | jq -r '.url + " " + .label')" = "https://github.com/Awea/x/pull/2 shipped" ]
  [ "${lines[2]}" = '{"board":"main","checked":2,"labeled":2,"failed":0,"skipped":0}' ]
  [ "$(wc -l <"$FAKE_FORGE/calls.log")" -eq 2 ]
  [[ "$stderr" == *"line 2 of deploy-label is skipped: the repo is not HOST/OWNER/REPO"* ]]
  [[ "$stderr" == *"line 3 of deploy-label is skipped: the repo is not HOST/OWNER/REPO"* ]]
  [[ "$stderr" == *"line 4 of deploy-label is skipped: a bad repo or label"* ]]
  [[ "$stderr" == *"line 5 of deploy-label is skipped: not 3 fields"* ]]
  [[ "$stderr" == *"line 6 of deploy-label is skipped: not 3 fields"* ]]
  [[ "$stderr" == *"line 7 of deploy-label is skipped: a bad repo or label"* ]]
  [[ "$stderr" == *"line 8 of deploy-label is skipped: the host is not github.com or a Forgejo host of forge-find"* ]]
  [[ "$stderr" != *"line 1 "* && "$stderr" != *"line 9 "* && "$stderr" != *"line 10 "* ]]
}
