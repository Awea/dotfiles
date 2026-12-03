#!/usr/bin/env bats
# dispatch.sh vm-review: fetch the branch of a VM worker, then start a read-only review worker.

bats_require_minimum_version 1.5.0
load helper

setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards" "$HOME/.workspace"
  printf -- '---\nkanban-plugin: board\nvm-workers: true\n---\n\n## 🔨 In Progress\n\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  REPO="$HOME/.workspace/app"
  mkdir -p "$REPO"
  git -C "$REPO" init -q
  git -C "$REPO" remote add origin git@github.com:me/app.git
  git -C "$REPO" -c user.email=a@b -c user.name=a commit -q --allow-empty -m first
  repo_with_push_policy "$REPO"
  printf '[{"label":"sandbox-demo-01"}]\n' >"$FAKE_DIR/hosts.json"
  mkdir -p "$FAKE_DIR/host-sandbox-demo-01/root/home/awea/.local/share"
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  RO=block:01a1ef15-4833-735e-9530-226d79648a16
  rex_orchestrator "$RO" garden
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  WT="$HOME/.workspace/.worktrees/app/sandbox-demo-01-fix-login"
  # The fetch command: logs its 3 arguments.
  export BOARD_FETCH_CMD="$BATS_TEST_TMPDIR/fetch"
  printf '#!/bin/sh\nprintf "fetch %%s\\n" "$*" >>"%s"\n[ -z "$FETCH_FAIL" ] || { echo no branch >&2; exit 1; }\n' "$FAKE_LOG" >"$BOARD_FETCH_CMD"
  chmod +x "$BOARD_FETCH_CMD"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --host sandbox-demo-01
  [ "$status" -eq 0 ]
  ADDR=${lines[0]}
  printf -- '- [ ] Fix login %s@sandbox-demo-01\n' "${ADDR: -8}" >>"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  # The fetched branch: a worktree of the repo and the remote-tracking ref of the fetch.
  git -C "$REPO" update-ref refs/remotes/origin/master HEAD
  BASE1=$(git -C "$REPO" rev-parse HEAD)
  git -C "$REPO" worktree add -q --detach "$WT" HEAD
  printf 'one\n' >"$WT/a.txt"
  git -C "$WT" add a.txt
  git -C "$WT" -c user.email=a@b -c user.name=a commit -q -m 'add a'
  git -C "$REPO" update-ref refs/remotes/sandbox-demo-01/fix-login "$(git -C "$WT" rev-parse HEAD)"
  git -C "$WT" reset -q --hard "$BASE1"
  : >"$FAKE_LOG"
}

vm_review() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" vm-review "$ADDR"; }
# review_gone: the review worker of the first vm-review ends (its line leaves the workers file).
review_gone() { grep -vF "$(<"$STATE/vm/fix-login.review")" "$STATE/workers" >"$STATE/workers.new" && mv "$STATE/workers.new" "$STATE/workers"; }
wn_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-${1:-1}.args"; }

@test "vm-review runs the fetch with the name, the repo and the branch" {
  vm_review
  [ "$status" -eq 0 ]
  grep -qx 'fetch demo-01 app fix-login' "$FAKE_LOG"
  ls "$STATE/vm/"*-fetch.log
}

@test "vm-review starts a review worker with no shell and only the diff" {
  vm_review
  [ "$status" -eq 0 ]
  [ -d "$STATE/review/fix-login" ]
  [ -z "$(ls -A "$STATE/review/fix-login")" ]
  wn_args 1
  [ "$(arg_after --cwd)" = "$STATE/review/fix-login" ]
  [ "$(arg_after --setting-sources)" = user ]
  [ "$(arg_after --permission-mode)" = dontAsk ]
  ! has_arg --mcp-config
  # --allowedTools: the values up to the next option.
  allowed=$(printf '%s\n' "${RUN_ARGS[@]}" | sed -n '/^--allowedTools$/,/^--$/p' | sed '1d;$d' | sort)
  [[ "$allowed" == *"Read(/$STATE/review/fix-login.log)"* ]]
  [[ "$allowed" == *"Read(/$STATE/review/fix-login.diff)"* ]]
  [[ "$allowed" == *"Read(/$WT.handoff.md)"* ]]
  [[ "$allowed" == *"Edit(/$STATE/"* ]]
  [[ "$allowed" == *"dispatch.sh tell"* ]]
  [ "$(wc -l <<<"$allowed")" -eq 6 ]
  ! grep -qF "$WT/" <<<"$allowed"
  ! grep -q 'Bash(git' <<<"$allowed"
  settings=$(arg_after --settings)
  [ "$(jq -r '.hooks // empty' <<<"$settings")" = "" ]
  # A deny of Bash would beat the allow of the tell rule.
  [ "$(jq -c '.permissions.deny' <<<"$settings")" = '["Write","NotebookEdit","WebFetch"]' ]
  [ "$(jq -r '.permissions.deny | index("Bash")' <<<"$settings")" = null ]
  [[ "$(tail -n1 "$STATE/workers")" == *$'\treview\t'* ]]
  [ -f "$STATE/vm/fix-login.review" ]
}

@test "vm-review writes the log and the diff of the fetched ref" {
  vm_review
  [ "$status" -eq 0 ]
  grep -q 'add a' "$STATE/review/fix-login.log"
  grep -q 'a.txt' "$STATE/review/fix-login.log"
  grep -q '^+one$' "$STATE/review/fix-login.diff"
  # The laptop branch HEAD is not the range: the worktree stays at the base.
  [ "$(git -C "$WT" rev-parse HEAD)" = "$BASE1" ]
  grep -q "$STATE/review/fix-login.diff" "$STATE/review/fix-login-prompt.md"
}

@test "vm-review reviews from the saved tip on a later run" {
  vm_review
  grep -qF "origin/master...$(git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login)" "$STATE/review/fix-login-prompt.md"
  printf '%s\n' "$BASE1" >"$STATE/vm/fix-login.tip"
  review_gone
  vm_review
  [ "$status" -eq 0 ]
  grep -qF "$BASE1...$(git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login)" "$STATE/review/fix-login-prompt.md"
}

@test "resume of a review worker refuses and names vm-review" {
  vm_review
  sess=$(tail -n1 "$STATE/workers" | cut -f5)
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" resume garden "$sess"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"dispatch: run vm-review again for fix-login-review."* ]]
}

@test "a review worker with no review inputs does not start" {
  vm_review
  rm "$STATE/review/fix-login.diff"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start review "$STATE/review/fix-login" "x (review)" "$STATE/review/fix-login-prompt.md"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"review inputs"* ]]
}

@test "vm-review stops with no review worker when the fetch fails" {
  export FETCH_FAIL=1
  vm_review
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: the fetch of fix-login from sandbox-demo-01 failed: see "*".log."* ]]
  [ ! -e "$STATE/review/fix-login" ]
}

# vm-push: sign the reviewed commits on the laptop, push, open the PR.
push_setup() {
  git -C "$WT" checkout -q -b fix-login
  git init -q --bare "$BATS_TEST_TMPDIR/origin.git"
  git -C "$REPO" remote set-url origin "$BATS_TEST_TMPDIR/origin.git"
  git -C "$REPO" push -q origin HEAD:refs/heads/master
  printf '#!/bin/sh\ncat >/dev/null\necho "[GNUPG:] KEY_CONSIDERED AAAA 0" >&2\necho "[GNUPG:] SIG_CREATED D 1 8 00 1 AAAA" >&2\nprintf -- "-----BEGIN PGP SIGNATURE-----\\n\\nZm9v\\n-----END PGP SIGNATURE-----\\n"\n' >"$BATS_TEST_TMPDIR/gpg-stub"
  chmod +x "$BATS_TEST_TMPDIR/gpg-stub"
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
  unset XDG_CONFIG_HOME
  git config --global gpg.program "$BATS_TEST_TMPDIR/gpg-stub"
  git config --global user.email a@b
  git config --global user.name a
  git config --global user.signingkey AAAA
  mkdir -p "$HOME/.local/bin"
  cat >"$HOME/.local/bin/gh" <<EOG
#!/bin/sh
printf 'gh %s\n' "\$*" >>"$FAKE_LOG"
[ -z "\$GH_FAIL" ] || exit 1
while [ \$# -gt 0 ]; do [ "\$1" != --body-file ] || cp "\$2" "$BATS_TEST_TMPDIR/body"; shift; done
echo https://github.com/me/app/pull/7
EOG
  chmod +x "$HOME/.local/bin/gh"
  export BOARD_PUSH_CMD="$BATS_TEST_TMPDIR/push"
  printf '#!/bin/sh\nprintf "push %%s\\n" "$*" >>"%s"\ngit -C "$1" push origin "$2" >/dev/null 2>&1\n' "$FAKE_LOG" >"$BOARD_PUSH_CMD"
  chmod +x "$BOARD_PUSH_CMD"
  printf 'Add a file\n\nBody line.\n' >"$WT.handoff.md"
}
vm_push() {
  local sha=${1-}
  [ "$#" -gt 0 ] || sha=$(cat "$STATE/vm/fix-login.reviewed" 2>/dev/null || true)
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" vm-push "$ADDR" "$sha"
}

@test "vm-push without a review stops" {
  push_setup
  vm_push
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: run vm-review first for fix-login."* ]]
}

@test "vm-push with no PR title stops before any change" {
  push_setup
  vm_review
  : >"$WT.handoff.md"
  vm_push
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: no PR title in $WT.handoff.md: ask the VM worker for the handoff file."* ]]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$BASE1" ]
}

@test "first vm-push signs, pushes and opens the PR" {
  push_setup
  vm_review
  vm_push
  [ "$status" -eq 0 ]
  [ "$output" = https://github.com/me/app/pull/7 ]
  git -C "$WT" cat-file commit HEAD | grep -q '^gpgsig '
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git --git-dir="$BATS_TEST_TMPDIR/origin.git" rev-parse fix-login)" ]
  grep -qx "push $WT fix-login" "$FAKE_LOG"
  grep -q -- "--title Add a file" "$FAKE_LOG"
  [ "$(<"$BATS_TEST_TMPDIR/body")" = "Body line." ]
  grep -q -- "--head fix-login --base master" "$FAKE_LOG"
  [ "$(<"$STATE/vm/fix-login.tip")" = "$(<"$STATE/vm/fix-login.reviewed")" ]
  [ "$(<"$STATE/vm/fix-login.pr")" = https://github.com/me/app/pull/7 ]
}

@test "first vm-push stops when the laptop branch has other commits" {
  push_setup
  git -C "$WT" commit -q --allow-empty -m mine
  vm_review
  vm_push
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: the laptop branch fix-login has commits that are not from the VM: ask the user."* ]]
  [ ! -e "$STATE/vm/fix-login.tip" ]
}

@test "second vm-push cherry-picks only the new commits and opens no PR" {
  push_setup
  vm_review
  vm_push
  [ "$status" -eq 0 ]
  first=$(<"$STATE/vm/fix-login.tip")
  git -C "$REPO" worktree add -q --detach "$BATS_TEST_TMPDIR/tmpwt" "$first"
  printf 'two\n' >"$BATS_TEST_TMPDIR/tmpwt/b.txt"
  git -C "$BATS_TEST_TMPDIR/tmpwt" add b.txt
  git -C "$BATS_TEST_TMPDIR/tmpwt" commit -q -m 'add b'
  git -C "$REPO" update-ref refs/remotes/sandbox-demo-01/fix-login "$(git -C "$BATS_TEST_TMPDIR/tmpwt" rev-parse HEAD)"
  # The fake Rex gives the review worker the address of the VM worker: write what a second vm-review saves.
  git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login >"$STATE/vm/fix-login.reviewed"
  vm_push
  [ "$status" -eq 0 ]
  [ "$(git -C "$WT" rev-list --count origin/master..HEAD 2>/dev/null || git -C "$WT" rev-list --count "$BASE1"..HEAD)" -eq 2 ]
  git -C "$WT" cat-file commit HEAD | grep -q '^gpgsig '
  [ "$(grep -c '^gh ' "$FAKE_LOG")" -eq 1 ]
  [ "$(grep -c '^push ' "$FAKE_LOG")" -eq 2 ]
  [ "$output" = https://github.com/me/app/pull/7 ]
}

@test "a rewritten VM branch stops the next vm-push" {
  push_setup
  vm_review
  vm_push
  [ "$status" -eq 0 ]
  git -C "$REPO" update-ref refs/remotes/sandbox-demo-01/fix-login "$BASE1"
  git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login >"$STATE/vm/fix-login.reviewed"
  vm_push
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: the VM branch does not hold the signed tip: ask the user."* ]]
}

@test "vm-push signs only up to the reviewed commit after a later fetch" {
  push_setup
  vm_review
  reviewed=$(<"$STATE/vm/fix-login.reviewed")
  git -C "$REPO" worktree add -q --detach "$BATS_TEST_TMPDIR/tmpwt" "$reviewed"
  printf 'x\n' >"$BATS_TEST_TMPDIR/tmpwt/c.txt"
  git -C "$BATS_TEST_TMPDIR/tmpwt" add c.txt
  git -C "$BATS_TEST_TMPDIR/tmpwt" commit -q -m 'late'
  git -C "$REPO" update-ref refs/remotes/sandbox-demo-01/fix-login "$(git -C "$BATS_TEST_TMPDIR/tmpwt" rev-parse HEAD)"
  vm_push
  [ "$status" -eq 0 ]
  [ ! -e "$WT/c.txt" ]
  [ "$(git -C "$WT" log --format=%s -1)" = 'add a' ]
  [ "$(<"$STATE/vm/fix-login.tip")" = "$reviewed" ]
}

@test "a gh failure then a retry opens the PR with no new signing" {
  push_setup
  vm_review
  GH_FAIL=1 vm_push
  [ "$status" -eq 1 ]
  [ ! -e "$STATE/vm/fix-login.tip" ]
  head=$(git -C "$WT" rev-parse HEAD)
  [ "$(<"$STATE/vm/fix-login.signed")" = "$(<"$STATE/vm/fix-login.reviewed")" ]
  vm_push
  [ "$status" -eq 0 ]
  [ "$output" = https://github.com/me/app/pull/7 ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$head" ]
  [ "$(<"$STATE/vm/fix-login.tip")" = "$(<"$STATE/vm/fix-login.reviewed")" ]
}

@test "a failed push then a retry pushes without signing again" {
  push_setup
  vm_review
  printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/pushfail"
  chmod +x "$BATS_TEST_TMPDIR/pushfail"
  BOARD_PUSH_CMD="$BATS_TEST_TMPDIR/pushfail" vm_push
  [ "$status" -eq 1 ]
  [ ! -e "$STATE/vm/fix-login.tip" ]
  head=$(git -C "$WT" rev-parse HEAD)
  vm_push
  [ "$status" -eq 0 ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$head" ]
  [ "$head" = "$(git --git-dir="$BATS_TEST_TMPDIR/origin.git" rev-parse fix-login)" ]
}

@test "a conflict aborts the operation and says so" {
  push_setup
  # origin/master moves with a file that the VM commit adds too.
  git -C "$REPO" worktree add -q --detach "$BATS_TEST_TMPDIR/mwt" "$BASE1"
  printf 'other\n' >"$BATS_TEST_TMPDIR/mwt/a.txt"
  git -C "$BATS_TEST_TMPDIR/mwt" add a.txt
  git -C "$BATS_TEST_TMPDIR/mwt" commit -q -m other
  git -C "$REPO" update-ref refs/remotes/origin/master "$(git -C "$BATS_TEST_TMPDIR/mwt" rev-parse HEAD)"
  vm_review
  vm_push
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: the signing of fix-login stopped on a conflict: ask the user."* ]]
  gd=$(git -C "$WT" rev-parse --git-dir)
  [ ! -d "$gd/rebase-merge" ] && [ ! -d "$gd/rebase-apply" ]
  [ ! -e "$STATE/vm/fix-login.signed" ] && [ ! -e "$STATE/vm/fix-login.tip" ]
}

@test "a rerun with nothing new prints the PR URL" {
  push_setup
  vm_review
  vm_push
  [ "$status" -eq 0 ]
  : >"$FAKE_LOG"
  vm_push
  [ "$status" -eq 0 ]
  [ "$output" = https://github.com/me/app/pull/7 ]
  [ ! -s "$FAKE_LOG" ]
}

@test "vm-review prints the reviewed sha after the start lines" {
  vm_review
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "reviewed: $(<"$STATE/vm/fix-login.reviewed")" ]
  [ "${lines[-1]}" = "reviewed: $(git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login)" ]
}

@test "the review worker is named slug-review" {
  vm_review
  [[ "$(tail -n1 "$STATE/workers")" == *$'\tfix-login-review' ]]
}

@test "vm-review refuses while the review worker of the slug is live" {
  vm_review
  first=$(<"$STATE/vm/fix-login.review")
  reviewed=$(<"$STATE/vm/fix-login.reviewed")
  : >"$FAKE_LOG"
  vm_review
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: a review of fix-login runs: $first."* ]]
  [ -z "$(calls '^fetch ')" ]
  [ "$(<"$STATE/vm/fix-login.reviewed")" = "$reviewed" ]
}

@test "vm-review closes the record of a review worker that is no longer live" {
  vm_review
  first=$(<"$STATE/vm/fix-login.review")
  review_gone
  : >"$FAKE_LOG"
  vm_review
  [ "$status" -eq 0 ]
  [ "$(<"$STATE/vm/fix-login.review")" != "$first" ]
}

@test "vm-push refuses a sha that is not the reviewed commit" {
  push_setup
  vm_review
  reviewed=$(<"$STATE/vm/fix-login.reviewed")
  vm_push "$BASE1"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"dispatch: the reviewed commit of fix-login is now $reviewed, not $BASE1: ask the user again."* ]]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$BASE1" ]
  vm_push ""
  [ "$status" -eq 1 ]
  vm_push "$reviewed"
  [ "$status" -eq 0 ]
}

@test "vm-review and vm-push run no hook and no filter of the branch" {
  push_setup
  pw="$BATS_TEST_TMPDIR/PWNED"
  mkdir -p "$REPO/.git/hooks"
  for h in post-checkout post-merge post-rewrite pre-commit post-commit reference-transaction; do
    printf '#!/bin/sh\ntouch "%s"\n' "$pw" >"$REPO/.git/hooks/$h"
    chmod +x "$REPO/.git/hooks/$h"
  done
  # The VM commit carries a .gitattributes that selects the filter.
  git -C "$REPO" worktree add -q --detach "$BATS_TEST_TMPDIR/tmpwt" "$(git -C "$REPO" rev-parse refs/remotes/sandbox-demo-01/fix-login)"
  printf 'a.txt filter=evil\n' >"$BATS_TEST_TMPDIR/tmpwt/.gitattributes"
  printf 'changed\n' >"$BATS_TEST_TMPDIR/tmpwt/a.txt"
  git -C "$BATS_TEST_TMPDIR/tmpwt" add -A
  git -C "$BATS_TEST_TMPDIR/tmpwt" -c core.hooksPath=/dev/null commit -q -m attrs
  git -C "$REPO" update-ref refs/remotes/sandbox-demo-01/fix-login "$(git -C "$BATS_TEST_TMPDIR/tmpwt" rev-parse HEAD)"
  git -C "$REPO" config filter.evil.clean "touch $pw; cat"
  git -C "$REPO" config filter.evil.smudge "touch $pw; cat"
  git -C "$REPO" config filter.evil.process "touch $pw"
  # The setup above ran hooks of its own (git worktree add): start clean.
  rm -f "$pw"
  vm_review
  [ "$status" -eq 0 ]
  [ ! -e "$pw" ]
  # The fake push command uses plain git: remove the hooks it would run.
  rm -f "$REPO"/.git/hooks/*
  vm_push
  [ "$status" -eq 0 ]
  [ ! -e "$pw" ]
}
