#!/usr/bin/env bats
# dispatch.sh workers, resumable, resume, resume-clear, close, last, remind, answer.

bats_require_minimum_version 1.5.0
load helper

dispatch() { run bash "$SKILL_DIR/dispatch.sh" "$@"; }
records() { cat "$XDG_STATE_HOME/board-orchestrator-hc/workers"; }

@test "resumable lists a worker whose terminal is gone" {
  record_worker t9 garden s1
  dispatch resumable garden
  [ "$status" -eq 0 ]
  [ "$(jq -r .session <<<"$output")" = s1 ]
  [ "$(jq -r .name <<<"$output")" = fix-login ]
  [ "$(jq -r .mode <<<"$output")" = task ]
  [ "$(jq -r .cwd <<<"$output")" = "$BATS_TEST_TMPDIR/repo" ]
}

@test "resumable gives the report fields and done" {
  record_worker t9 garden s1
  printf 'RESULT: DONE\n' >"$XDG_STATE_HOME/board-orchestrator-hc/fix-login-1.md"
  dispatch resumable garden
  [ "$(jq -r .report_exists <<<"$output")" = true ]
  [ "$(jq -r .first_line <<<"$output")" = "RESULT: DONE" ]
  [ "$(jq -r .done <<<"$output")" = true ]
}

@test "resume-clear SESSION drops only that record" {
  record_worker t8 garden s0
  record_worker t7 garden s3
  dispatch resume-clear garden s0
  [ "$(records | cut -f5)" = s3 ]
}

@test "last of an exited worker reads the session jsonl of its workers line" {
  record_worker t9 garden s1
  mkdir -p "$HOME/.claude/projects/p"
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Done, see the PR."}]}}' \
    >"$HOME/.claude/projects/p/s1.jsonl"
  dispatch last t9
  [ "$status" -eq 0 ]
  [ "$output" = "Done, see the PR." ]
}

@test "last of a terminal with no workers line says no agent" {
  dispatch last t9
  [ "$status" -eq 1 ]
  [[ "$output" == *"no agent in t9"* ]]
}

# The Rex versions of the tests above. Each one starts with rsetup.
O=block:01a1ef15-4833-735e-9530-226d79648a16
W=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef276
W2=block:01a1ef1f-4f92-7b07-8a51-9be2d9aef277

rsetup() {
  rex_setup
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$STATE"
}

rex_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-$1-${2:-1}.args"; }

# rex_lost BLOCK BOARD SESSION [PROGRAM]: a worker block after a restart: a shell in the
# place of claude. With PROGRAM, that program runs in front of the shell.
rex_lost() {
  rex_worker "$1" "$2" "$3"
  local f="$FAKE_DIR/rex/process-$1.json"
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$f"
  if [ -n "${4:-}" ]; then
    jq --arg p "$4" '.foreground.pid = 512 | .foreground.invoked_path = "/usr/bin/" + $p' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  fi
}

# wsocket REPLY: the fake switchboard socket, which answers REPLY to each client and logs
# the request line.
wsocket() {
  # A Unix socket path has at most about 104 bytes: use a short folder.
  SOCK_DIR=$(mktemp -d /tmp/bw.XXXX)
  export SWITCHBOARD_SOCKET="$SOCK_DIR/b.sock" FAKE_SOCKET_LOG="$SOCK_DIR/log"
  fake_socket "$1"
}

teardown() {
  [ -z "${SOCK_PID:-}" ] || kill "$SOCK_PID" 2>/dev/null || true
  [ -z "${SOCK_DIR:-}" ] || rm -rf "$SOCK_DIR"
}

# The rule of the worker list and its waits status is in the switchboard service, with its
# tests. These tests check the client only.
@test "workers prints each row of the service" {
  wsocket '{"v":1,"workers":[{"waits":true,"address":"block:a","name":"fix-login"},{"address":"block:b","waits":false}]}'
  dispatch workers garden
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = '{"address":"block:a","name":"fix-login","status":null,"mode":null,"cwd":null,"session":null,"report":null,"report_exists":null,"first_line":null,"report_mtime":null,"waits":true}' ]
  [ "$(jq -r .address <<<"${lines[1]}")" = block:b ]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(jq -c . "$FAKE_SOCKET_LOG")" = '{"v":1,"workers":"garden"}' ]
}

@test "workers prints nothing for a board with no live worker" {
  wsocket '{"v":1,"workers":[]}'
  dispatch workers garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -s "$FAKE_SOCKET_LOG" ]
}

@test "workers exits 1 when the service closes with no answer" {
  wsocket ''
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" workers garden
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "dispatch: the switchboard service does not answer: workers garden needs it." ]
}

@test "workers exits 1 when no service listens" {
  export SWITCHBOARD_SOCKET="$BATS_TEST_TMPDIR/none.sock"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" workers garden
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"does not answer: workers garden needs it."* ]]
}

@test "workers exits 1 on an error answer" {
  wsocket '{"v":1,"error":"not found"}'
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" workers garden
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"does not answer: workers garden needs it."* ]]
}

@test "resumable closes no block of another session (Rex)" {
  rsetup
  rex_lost "$W2" garden s2
  : >"$STATE/workers"
  record_worker "$W" garden s0
  dispatch resumable garden
  [ "$(jq -r .session <<<"$output")" = s0 ]
  [ -z "$(calls 'api call block.close')" ]
}

@test "resume closes the shell that a restart left in the place of the worker (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  rex_lost "$W" garden s1
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  close=$(grep -n -m 1 'api call block.close' "$FAKE_LOG" | cut -d: -f1)
  run=$(grep -n -m 1 'window new' "$FAKE_LOG" | cut -d: -f1)
  [ -n "$close" ] && [ -n "$run" ]
  [ "$close" -lt "$run" ]
  [ ! -f "$STATE/rex/$W.json" ]
  [ "$(records | cut -f1)" = "$(sed -n 1p <<<"$output")" ]
  [ "$(records | cut -f1)" != "$W" ]
}

@test "resume-clear drops the record of a worker that a restart replaced with a shell, and closes that shell (Rex)" {
  rsetup
  rex_lost "$W" garden s1
  dispatch resume-clear garden
  [ "$status" -eq 0 ]
  [ -z "$(records)" ]
  [ -n "$(calls 'api call block.close')" ]
  [ ! -f "$STATE/rex/$W.json" ]
}

@test "resume-clear closes the macOS shell that a restart left in the place of the worker (Rex)" {
  rsetup
  rex_lost "$W" garden s1
  cp "$SKILL_DIR/test/fixtures/rex/process-shell-macos.json" "$FAKE_DIR/rex/process-$W.json"
  dispatch resume-clear garden
  [ "$status" -eq 0 ]
  [ -n "$(calls 'api call block.close')" ]
}

@test "resumable lists a lost worker shell that runs a program, and does not close it (Rex)" {
  rsetup
  rex_lost "$W" garden s1 vim
  dispatch resumable garden
  [ "$(jq -r .session <<<"$output")" = s1 ]
  [ -z "$(calls 'api call block.close')" ]
  [ -f "$STATE/rex/$W.json" ]
}

@test "resumable lists a lost macOS worker shell that runs a program, and does not close it (Rex)" {
  rsetup
  rex_lost "$W" garden s1
  # Real ancestor entries have a path and no invoked_path.
  jq '.foreground = {pid: 21700, name: "vim", path: "/usr/bin/vim", invoked_path: "/usr/bin/vim"}
    | .ancestors += [{pid: 21696, name: "zsh", path: "/bin/zsh"}]' \
    "$SKILL_DIR/test/fixtures/rex/process-shell-macos.json" >"$FAKE_DIR/rex/process-$W.json"
  dispatch resumable garden
  [ "$(jq -r .session <<<"$output")" = s1 ]
  [ -z "$(calls 'api call block.close')" ]
  [ -f "$STATE/rex/$W.json" ]
}

@test "rex_get keeps no argv for a Linux child with no invoked_path (Rex)" {
  rsetup
  rex_worker "$W" garden s1
  jq 'del(.child.invoked_path)' "$SKILL_DIR/test/fixtures/rex/process-claude.json" \
    >"$FAKE_DIR/rex/process-$W.json"
  source "$SKILL_DIR/lib.sh"
  run rex_get "$W"
  [ "$status" -eq 0 ]
  [ "$(jq -c .argv <<<"$output")" = '[null]' ]
}

@test "resumable lists a worker whose block is gone (Rex)" {
  rsetup
  record_worker "$W" garden s1
  dispatch resumable garden
  [ "$status" -eq 0 ]
  [ "$(jq -r .session <<<"$output")" = s1 ]
  [ "$(jq -r .name <<<"$output")" = fix-login ]
  [ "$(jq -r .mode <<<"$output")" = task ]
  [ "$(jq -r .cwd <<<"$output")" = "$BATS_TEST_TMPDIR/repo" ]
}

@test "resumable gives the report fields and done (Rex)" {
  rsetup
  record_worker "$W" garden s1
  printf 'RESULT: DONE\n' >"$STATE/fix-login-1.md"
  dispatch resumable garden
  [ "$(jq -r .report_exists <<<"$output")" = true ]
  [ "$(jq -r .first_line <<<"$output")" = "RESULT: DONE" ]
  [ "$(jq -r .done <<<"$output")" = true ]
}

@test "resumable skips a live worker and another board (Rex)" {
  rsetup
  rex_worker "$W" garden s1
  record_worker "$W2" lab s2
  dispatch resumable garden
  [ -z "$output" ]
}

@test "resume starts with --resume and the cut-turn prompt (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1
  mkdir -p "$HOME/.claude/projects/-repo"
  : >"$HOME/.claude/projects/-repo/s1.jsonl"
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  new=$(sed -n 1p <<<"$output")
  [[ "$new" == block:* ]]
  [ "$(sed -n 3p <<<"$output")" = "${new: -8}" ]
  rex_args window-new
  [ "$(arg_after --resume)" = s1 ]
  has_arg BOARD_SESSION=s1
  [ "${RUN_ARGS[-2]}" = -- ]
  [[ "${RUN_ARGS[-1]}" == "The stop of the board orchestrator cut your turn. Continue the task. If you waited for an answer from the user, ask again."* ]]
  [ "$(records | cut -f1)" = "$new" ]
}

@test "resume starts with --session-id when the session has no transcript (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1
  prompt_file s1 'Fix the login bug.' >/dev/null
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --session-id)" = s1 ]
  [ "${RUN_ARGS[-1]}" = 'Fix the login bug.' ]
  [[ " ${RUN_ARGS[*]} " != *" --resume "* ]]
}

@test "resume gives the tell command and asks for no second send of the same report (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1 /r.md
  dispatch resume garden s1
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *'dispatch.sh tell "report fix-login /r.md"'* ]]
  [[ "${RUN_ARGS[-1]}" == *"The orchestrator already has the report that is in your report file now. Do not send it again."* ]]
  [[ "${RUN_ARGS[-1]}" != *"new address"* ]]
}

@test "resume tells the worker the file of its first prompt (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1 /r.md
  f=$(prompt_file s1 'Fix the login bug.')
  mkdir -p "$HOME/.claude/projects/-repo"
  : >"$HOME/.claude/projects/-repo/s1.jsonl"
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"Your first prompt is in $f."*"read that file with the Read tool before any other action"* ]]
}

@test "resume of a worker with no prompt file names no file (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1 /r.md
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" != *"Your first prompt is in"* ]]
  [ ! -e "$STATE/prompts/s1.md" ]
}

@test "resume-clear removes the prompt file of a dropped record (Rex)" {
  rsetup
  record_worker "$W2" garden s0
  rex_worker "$W" garden s1
  f0=$(prompt_file s0 one) f1=$(prompt_file s1 two)
  dispatch resume-clear garden
  [ "$status" -eq 0 ]
  [ ! -e "$f0" ]
  [ -f "$f1" ]
}

@test "resume exits 1 for an unknown session (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  dispatch resume garden nope
  [ "$status" -eq 1 ]
  [ -z "$(calls 'window new')" ]
}

# slow_claude N: each new Rex block shows a shell for its first N process reads, then
# claude: the time that claude takes to start in a new pane.
slow_claude() {
  local fix="$SKILL_DIR/test/fixtures/rex" known
  known=$(cd "$FAKE_DIR/rex" && ls process-*.json 2>/dev/null | tr '\n' ' ')
  cat >"$FAKE_DIR/rex/on-api" <<EOF
#!/usr/bin/env bash
[ "\$1" = block.method ] && [ "\$(jq -r .method <<<"\$2")" = process ] || exit 0
b=\$(jq -r '.block_id // empty' <<<"\$2")
case " $known " in *" process-\$b.json "*) exit 0 ;; esac
d="$FAKE_DIR/rex"
n=\$((\$(cat "\$d/n-\$b" 2>/dev/null || echo 0) + 1))
echo "\$n" >"\$d/n-\$b"
if [ "\$n" -le $1 ]; then cp "$fix/process-shell.json" "\$d/process-\$b.json"; else cp "$fix/process-claude.json" "\$d/process-\$b.json"; fi
EOF
  chmod +x "$FAKE_DIR/rex/on-api"
}

@test "resume waits until claude runs in the new pane, so a resume-clear right after keeps its record (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1
  slow_claude 2
  export BOARD_RESUME_EVERY=0
  dispatch resume garden s1
  [ "$status" -eq 0 ]
  new=$(sed -n 1p <<<"$output")
  dispatch resume-clear garden
  [ "$status" -eq 0 ]
  [ "$(records | cut -f1,5)" = "$new"$'\t'"s1" ]
}

@test "resume exits 1 with the end of the pane when claude does not start (Rex)" {
  rsetup
  rex_orchestrator "$O" garden
  repo_with_push_policy "$BATS_TEST_TMPDIR/repo"
  record_worker "$W" garden s1
  slow_claude 1000
  printf 'zsh: command not found: claude\n' >"$FAKE_DIR/rex/capture.txt"
  export BOARD_RESUME_WAIT=1 BOARD_RESUME_EVERY=0.2
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" resume garden s1
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"claude did not start in "*" in 1 s. The end of its pane:"*"zsh: command not found: claude"* ]]
  [[ "$stderr" == *"closed the pane "* ]]
  [ -n "$(calls 'api call block.close')" ]
}

@test "resume-clear drops the records that are not live (Rex)" {
  rsetup
  record_worker "$W2" garden s0
  rex_worker "$W" garden s1
  record_worker "$O" lab s2
  dispatch resume-clear garden
  [ "$status" -eq 0 ]
  [ "$(records | cut -f5 | tr '\n' ' ')" = "s1 s2 " ]
}

@test "resume-clear SESSION drops only that record (Rex)" {
  rsetup
  record_worker "$W2" garden s0
  record_worker "$W" garden s3
  dispatch resume-clear garden s0
  [ "$(records | cut -f5)" = s3 ]
}

