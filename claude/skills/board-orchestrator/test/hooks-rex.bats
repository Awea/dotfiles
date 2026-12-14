#!/usr/bin/env bats
# hooks/guard.sh and hooks/compact.sh in a Renux pane (REX_BLOCK set).

bats_require_minimum_version 1.5.0
load helper

setup() { rex_setup; }

guard() {
  local json
  json=$(jq -cn --arg c "$1" --arg d "${2:-${REPO:-$BATS_TEST_TMPDIR}}" --arg s "${3:-s1}" --arg t "${TRANSCRIPT:-}" \
    '{session_id: $s, cwd: $d, tool_name: "Bash", tool_input: {command: $c}}
      + (if $t == "" then {} else {transcript_path: $t} end)')
  run bash "$SKILL_DIR/hooks/guard.sh" <<<"$json"
}
decision() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$output"; }

rex_worker() { export REX_BLOCK=b1 REX_SESSION=rs1 BOARD=garden BOARD_ROLE=worker BOARD_NAME=w1; }

# blocked REASON: the guard refused the call for REASON. A path rule names the text it
# found after a colon.
blocked() {
  [ "$status" -eq 2 ]
  [[ "$output" == *"board-orchestrator: a board worker cannot $1. Write it in the report: the orchestrator does it."* ]] ||
    [[ "$output" == *"board-orchestrator: a board worker cannot $1: "* ]]
}

@test "guard blocks rex window new for a Rex worker" {
  rex_worker
  guard 'rex window new'
  blocked 'change the Renux window (rex window new)'
}

@test "guard blocks rex do for a Rex worker" {
  rex_worker
  guard 'cd /tmp && rex do x'
  blocked 'change the Renux window (rex do)'
}

@test "guard blocks rex api call session.focus_block for a Rex worker" {
  rex_worker
  guard 'rex api call session.focus_block {}'
  blocked 'change the Renux window (rex api call session.focus_block)'
}

@test "guard blocks a prefixed full path rex kill for a Rex worker" {
  rex_worker
  guard 'FOO=1 /usr/bin/rex kill s'
  blocked 'change the Renux window (rex kill)'
}

@test "guard blocks rex server stop but allows rex server status" {
  rex_worker
  guard 'rex server stop'
  blocked 'change the Renux window (rex server stop)'
  guard 'rex server status'
  [ "$status" -eq 0 ]
}

@test "guard allows rex capture and rex api call session.view for a Rex worker" {
  rex_worker
  guard 'rex capture b1'
  [ "$status" -eq 0 ]
  guard 'rex api call session.view {}'
  [ "$status" -eq 0 ]
  guard 'rex --help'
  [ "$status" -eq 0 ]
}

@test "guard lets a Rex worker use rex-pane" {
  rex_worker
  guard '~/.bin/rex-pane type below gpg-unlock'
  [ "$status" -eq 0 ]
  guard 'rex-pane read right 20'
  [ "$status" -eq 0 ]
  guard '~/.bin/rex-pane shell /home/u/repo'
  [ "$status" -eq 0 ]
  guard "~/.bin/rex-pane type below 'make deploy' && ~/.bin/rex-pane wait below"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard lets a Rex worker open a file in a pane with rex-pane open" {
  rex_worker
  guard '~/.bin/rex-pane open README.md 12'
  [ "$status" -eq 0 ]
  guard 'rex-pane open "$PWD/a b.txt"'
  [ "$status" -eq 0 ]
}

@test "guard tells a Rex worker to open a file with rex-pane open on a rex run split" {
  rex_worker
  local c
  for c in 'rex run --split right -- fresh a.txt' 'rex run --focus=false --split=right -- fresh a.txt'; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"board-orchestrator: To show a file to the user in a pane on the right, run ~/.bin/rex-pane open PATH [LINE]."* ]]
  done
  for c in 'rex block focus b9' 'rex run -- make'; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" != *"rex-pane open"* ]] || { echo "a hint for: $c"; return 1; }
  done
}

@test "guard lets a Rex worker wait for a shared job" {
  rex_worker
  guard 'rex wait block:01a1 --for 3600s --json'
  [ "$status" -eq 0 ]
}

@test "guard allows a Rex worker a job tab with no focus in its session" {
  rex_worker
  for c in 'rex run -s "$REX_SESSION" --focus=false --keep-open --interactive --label t-test --cwd /tmp --json -- ~/.bin/when-free make test' \
    'rex run -s "$REX_SESSION" --focus=false --keep-open --interactive --label t-test --cwd /tmp --json -- ~/.bin/rex-starter "$REX_BLOCK" ~/.bin/when-free make test' \
    'rex run --session $REX_SESSION --focus=false -- make' 'rex run -s rs1 --focus=false -- make' 'rex run --focus=false -- make' \
    'rex run --session=rs1 --focus=false --wait -c /tmp --shell=none -- make' 'rex run --focus=false -- make -s rs2 --split=right' \
    'rex run --session "rs1" --focus=false --cwd "$PWD" --label="x" -- make'; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; return 1; }
  done
}

@test "guard blocks a Rex worker a job tab with focus, in another session or with a split" {
  rex_worker
  guard 'rex run -s s1 --label x -- make'
  blocked 'change the Renux window (rex run)'
  for c in 'rex run -s "$REX_SESSION" --focus=true -- make' 'rex run -s rs2 --focus=false -- make' \
    'rex run --session=rs2 --focus=false -- make' 'rex run --focus=false --focus=true -- make' \
    'rex run --session rs2 --focus=false -- make' 'rex run -s "$REX_SESSION" --focus=false --split=right -- make' \
    'rex run --focus=false -b b2 --split right -- make' 'rex run --focus=false -w w9 -- make' \
    'rex run -srs2 --focus=false -- make' 'rex run -vs rs2 --focus=false -- make' \
    'rex run -s "$REX_SESSION" --label --focus=false -- make' 'rex run --focus=false --label -- -s rs2 -- make' \
    'rex run --focus=false make' 'REX_SESSION=rs2; rex run -s "$REX_SESSION" --focus=false -- make' \
    'export REX_SESSION=rs2 && rex run --session=$REX_SESSION --focus=false -- make' \
    'rex run --focus=false -c $(printf "/tmp --split=right") -- make' 'rex run --focus=false --label=x`echo --split=right` -- make' \
    'rex run --focus=false --label=x${A} -- make' 'rex run --focus=false --label "a -- b" --split=right -- make' \
    'X="a --split=right"; rex run --focus=false --label $X -- make' "rex run -s '\$REX_SESSION' --focus=false -- make"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
  done
}

# rex_blocks: full block IDs. W the worker, O the orchestrator and P a pane in its window,
# J a job tab of W, W2 another worker. rex_worker gives REX_BLOCK a short name: here it
# is the full ID of W.
W=block:00000000-0000-0000-0000-00000000000a O=block:00000000-0000-0000-0000-00000000000b
P=block:00000000-0000-0000-0000-00000000000c J=block:00000000-0000-0000-0000-00000000000d
W2=block:00000000-0000-0000-0000-00000000000e
rex_blocks() {
  rex_worker
  export REX_BLOCK=$W REX_SESSION=rs1 BOARD_ORCHESTRATOR=$O
  fake_block rs1 "$W" win-w w
  fake_block rs1 "$O" win-o o
  fake_block rs1 "$P" win-o p
  fake_block rs1 "$J" win-j j
  fake_block rs1 "$W2" win-w2 w2
  record_worker "$W2" garden s2
}

@test "guard allows a Rex worker to close a block, and blocks the other block calls" {
  rex_blocks
  guard "rex block close -s rs1 $J"
  [ "$status" -eq 0 ]
  guard 'rex block focus b9'
  blocked 'change the Renux window (rex block focus)'
}

@test "guard lets a worker type into its job tab and close it" {
  rex_blocks
  for c in "rex send -b $J 'y'" "rex block send -b $J 'y'" "rex block close $J" "rex send --block=$J y" \
    "rex send -vb$J y" "rex send -b $W 'y'" 'rex send -b "$REX_BLOCK" y' "rex send -b $J \$'make test\\n'" \
    "rex send -b $J -- '-x y'" "rex send -b $J \"a\\\"b\" 'cost \$5' \$'it\\'s' \"cost \$\"" \
    "~/.bin/self-compact 'plan docs/p.md: rex send of a key'" "rex split -b $J --split=below --focus=false -- htop" 'rex split -b "$REX_BLOCK" --split=below -- htop' \
    "rex split -s rs2 -b $J --label x --cwd /tmp -- make test"; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; return 1; }
    [ -z "$output" ] || { echo "output: $c: $output"; return 1; }
  done
}

@test "guard refuses a worker typing into the orchestrator or the pane" {
  rex_blocks
  for c in "rex send -b $O 'x'" "rex send -b $P 'x'" "rex block send -b $O x" "rex send --block $P x" \
    "rex send -b $J -b $O x"; do
    guard "$c"
    blocked 'change the orchestrator window' || { echo "not blocked: $c: $output"; return 1; }
  done
}

@test "guard refuses a split or a close in the orchestrator window" {
  rex_blocks
  guard "rex split -b $O -- sh"
  blocked 'change the orchestrator window'
  guard "rex block close $P"
  blocked 'change the orchestrator window'
  guard "rex block close $J $P"
  blocked 'change the orchestrator window'
}

@test "guard refuses typing into another worker" {
  rex_blocks
  guard "rex send -b $W2 'x'"
  blocked 'type into another agent'
  guard "rex split -b $W2 -- sh"
  [ "$status" -eq 0 ]
}

@test "guard refuses a REX_BLOCK that the command sets" {
  rex_blocks
  local c
  for c in "REX_BLOCK=$O; rex send -b \"\$REX_BLOCK\" x" "export REX_BLOCK=$O && rex send -b \$REX_BLOCK x" \
    "read REX_BLOCK <<<$O; rex send -b \$REX_BLOCK x" "for REX_BLOCK in $O; do rex send -b \"\${REX_BLOCK}\" x; done" \
    "REX_\"\"BLOCK=$O; rex split -b \$REX_BLOCK -- sh" "REX_BLOCK=$O; rex block close \$REX_BLOCK"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"give the full block ID"* ]] || { echo "wrong: $c: $output"; return 1; }
  done
}

@test "guard uses the live orchestrator of the record when the env one is old" {
  rex_blocks
  export BOARD_ORCHESTRATOR=block:00000000-0000-0000-0000-0000000000ee
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/orchestrators"
  printf '%s\tgarden\n' "$O" >"$XDG_STATE_HOME/board-orchestrator-hc/orchestrators/garden"
  for c in "rex send -b $P x" "rex block close $O" "rex split -b $O -- sh"; do
    guard "$c"
    blocked 'change the orchestrator window' || { echo "not blocked: $c: $output"; return 1; }
  done
}

@test "guard refuses closing another agent, and reads -w of close as an option" {
  rex_blocks
  guard "rex block close $W2"
  blocked 'close another agent'
  guard "rex block close -w win-j $J"
  [ "$status" -eq 0 ]
}

@test "guard refuses a block with no Rex session" {
  rex_blocks
  export REX_SESSION= FAKE_REX_FAIL=1
  guard "rex send -b $J x"
  blocked "check the block $J: no Rex session"
}

@test "guard refuses a block out of the session" {
  rex_blocks
  guard 'rex send -b block:00000000-0000-0000-0000-0000000000ff x'
  blocked 'act on a block out of its session'
}

@test "guard refuses a send with no block or a short block" {
  rex_blocks
  guard "rex send 'x'"
  blocked 'type or split in the focused block (give -b with a block ID)'
  guard 'rex split -- sh'
  blocked 'type or split in the focused block (give -b with a block ID)'
  guard 'rex block close'
  blocked 'type or split in the focused block (give -b with a block ID)'
  guard "rex send -b 0b0a2d00 'x'"
  blocked 'read the block 0b0a2d00 (give the full block ID)'
}

@test "guard refuses when Rex does not answer" {
  rex_blocks
  export FAKE_REX_FAIL=1
  guard "rex send -b $J x"
  blocked "check the block $J: Rex does not answer"
}

@test "guard refuses after 2 seconds when Rex is slow" {
  rex_blocks
  export FAKE_REX_SLEEP=6
  local t=$SECONDS
  guard "rex send -b $J x"
  blocked "check the block $J: Rex does not answer"
  [ $((SECONDS - t)) -lt 5 ]
}

@test "guard checks the command of a Rex worker split" {
  rex_worker
  local c
  for c in 'rex split -b b2 -- rex window new' "rex split '--' rex window new" 'rex split "--" rex window new' \
    'rex split \-- rex window new' 'rex split --label -- -- rex window new' 'rex split -b -- -- rex window new' \
    'rex split -vb b2 -- rex window new' 'rex split -vc /tmp -- rex window new' \
    'rex split --label --help -- rex window new' 'rex split --focus=false rex window new'; do
    guard "$c"
    [[ "$output" == *"(rex window new)"* ]] || { echo "not blocked: $c: $output"; return 1; }
  done
}

@test "guard reads a --help value of a Rex worker job tab as a value" {
  rex_worker
  guard 'rex run --focus=false --label --help -- rex window new'
  blocked 'change the Renux window (rex window new)'
}

@test "guard blocks a Rex worker send-key" {
  rex_worker
  guard 'rex send-key -b b2 enter'
  blocked 'change the Renux window (rex send-key)'
  guard 'rex block send-key -b b2 enter'
  blocked 'change the Renux window (rex block send-key)'
}

# Each line of the heredocs is a command, with @J for the job tab of the worker.
@test "guard refuses a rex send that types a key, as rex send-key" {
  rex_blocks
  while IFS= read -r c; do
    guard "${c//@J/$J}"
    blocked 'type a key with rex send (a key code or an Enter alone)' || { echo "not blocked: $c: $output"; return 1; }
  done <<'EOF'
rex send -b @J $'\e[B'
rex send -b @J $'\r'
rex block send -b @J $'\x1b'
rex send -b @J -- $'y\r'
rex send -b @J $'\n'
rex send -b "$REX_BLOCK" $'\e'
rex send -b @J $'\u001b[A'
rex send -b @J "x"$'\cM'
rex send -b @J $'\033'
rex send -b @J $'\t'
rex send -b @J ' '
EOF
  guard "rex send -b $J '"$'\e'"[B'"
  blocked 'type a key with rex send (a key code or an Enter alone)'
  guard "rex send -b $J '"$'\n'"'"
  blocked 'type a key with rex send (a key code or an Enter alone)'
  for c in "rex send -b $J \"\\"$'\e'"[B\"" "rex send -b $J \\"$'\r' "rex send -b $J \"\\"$'\r'"\"" \
    "rex send -b $J "$'\xc2\x9b'"A"; do
    guard "$c"
    blocked 'type a key with rex send (a key code or an Enter alone)' || { echo "not blocked: $c: $output"; return 1; }
  done
}

@test "guard refuses a rex send of a text that it cannot read" {
  rex_blocks
  while IFS= read -r c; do
    guard "${c//@J/$J}"
    blocked 'type a text that it cannot read with rex send (stdin, a variable, a glob or a $( ))' ||
      { echo "not blocked: $c: $output"; return 1; }
  done <<'EOF'
printf 'y\n' | rex block send -b @J
printf '\e[B' | rex send -b @J
rex send -b @J <<<$'\r'
rex send -b @J "$(printf '\r')"
k=$'\r'; rex send -b @J "$k"
rex send -b @J `printf x`
rex send -b @J -- "a${k}"
printf '\r' | xargs -I{} rex send -b @J {}
printf '\r' | rex send -b @J ''
rex send -b @J ?[B
rex send -b @J [^a-z][[]B
rex send -b @J *
rex send -b @J 'make 'te?t
EOF
}

@test "guard allows grep rex file" {
  rex_worker
  guard 'grep rex file'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# allowed COMMAND...: the guard lets each command run with no output.
allowed() {
  local c
  for c in "$@"; do
    guard "$c"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not allowed: $c: $output"; return 1; }
  done
}

# refused COMMAND...: the guard blocks each command.
refused() {
  local c
  for c in "$@"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
  done
}

@test "guard does not split a quoted pipe or semicolon" {
  rex_worker
  allowed 'grep -n -i "herdr\|rex" Brewfile' \
    "systemctl --user list-units | grep -i -E 'hc|herdr|rex|renux'" \
    "pgrep -af 'hc.*core|rex'" \
    'echo "a; rex kill s"' \
    "echo a\\;rex kill s" \
    'grep "x\"; rex kill s" f' \
    'grep -n "herdr-app do" f' \
    "awk '/x/ { print \"rex window new\" }' f"
}

@test "guard does not read a heredoc body as a command" {
  rex_worker
  allowed $'cat > /tmp/x <<\'EOF\'\nrex kill s\nEOF\necho done' \
    $'cat <<-"EOF"\n\trex window new | x\n\tEOF' \
    $'cat <<EOF\nrex kill s $HOME\nEOF' \
    $'cat <<A <<B\nrex kill a\nA\nrex kill b\nB'
  refused $'cat <<EOF\n$(rex kill s)\nEOF' \
    $'cat <<EOF\n`rex kill s`\nEOF' \
    $'cat <<\'EOF\'\nrex ls\nEOF\nrex kill s'
}

@test "guard does not read a comment as a command" {
  rex_worker
  allowed '# rex kill s' $'echo a # rex kill s\necho b'
  refused $'# a comment\nrex kill s' 'echo a#b; rex kill s'
}

@test "guard allows the rex reads" {
  rex_worker
  allowed 'rex ls' 'rex ls --json 2>/dev/null | head -c 3000' 'rex list' \
    'rex wait b2 --for 110s --json' 'rex whoami' 'rex window rename --help' \
    'rex help window' \
    'rex api call com.superlogical.terminal.title "{\"session_id\":\"$REX_SESSION\",\"block_id\":\"$REX_BLOCK\"}"' \
    "rex api call com.superlogical.terminal.process '{}'" \
    "rex api call com.superlogical.terminal.program_status '{}'"
}

@test "guard allows the rex reads of blocks, sessions, windows, clients, the API and the version" {
  rex_worker
  allowed 'rex --version' 'rex block ls' 'rex block list --json' 'rex block inspect b2' \
    'rex block info b2' 'rex block types' 'rex session list --json 2>/dev/null' 'rex session ls' \
    'rex session inspect s1' 'rex window ls' 'rex window inspect w1' 'rex client list' \
    'rex client inspect c1' 'rex api describe session.new_split' 'rex api list' 'rex api ls' \
    'rex config check' 'rex -v block ls' 'rex -S 127.0.0.1:1 --timeout 1s ls' \
    'rex --autostart=false api call session.list_blocks "{}"' \
    'rex api call -s "$REX_SESSION" session.view' 'rex api call session.view -s rs1' \
    'rex api call --session=rs1 com.superlogical.terminal.program_status "{}"' \
    'rex api call session.list_clients' 'rex api call client.list' 'rex api call server.status'
}

@test "guard blocks a rex call that changes the window after options" {
  rex_worker
  refused 'rex --force ls kill s' 'rex --timeout ls kill s' \
    'rex -C c1 focus b2' 'rex block --x ls focus b2' 'rex session kill s' 'rex session rename s x' \
    'rex window focus w' 'rex window close w' 'rex client kill c' 'rex config reload' \
    'rex api call -s rs1 session.focus_block {}' 'rex api call --session rs1 session.new_split' \
    'rex api call -s session.view session.focus_block' 'rex api call --autostart' \
    'rex --autostart=false run --focus=false -- make' 'rex -s ls kill s' \
    'rex api call -vs session.view session.focus_block {}' 'rex api call -vC session.view session.new_split {}' \
    'rex -vC kill ls' 'rex --version ls kill s' \
    'rex api call -s=rs1 session.focus_block session.view' 'rex api call -srs1 session.focus_block session.view' \
    'rex api call -Cc1 session.new_split session.list' 'rex -Cc1 api call session.focus_block session.view'
  allowed 'rex api call -srs1 session.view' 'rex -Cc1 api call -s rs1 session.list_blocks {}'
}

@test "guard does not take the value of an option as --help" {
  rex_worker
  refused 'rex -C --help kill s' 'rex api call -s --help session.focus_block {}' \
    'rex run --label --help --focus=true -- make' 'rex window new --label --help' \
    'rex --timeout -h kill s'
  allowed 'rex kill --help' 'rex -v window new -h' 'rex api call session.focus_block --help'
}

@test "guard allows a job tab in the folder of the call in zsh" {
  rex_worker
  export SHELL=/bin/zsh
  allowed 'rex run -s "$REX_SESSION" --focus=false --keep-open --interactive --label x --cwd $PWD --json -- make' \
    'rex run --focus=false --cwd $PWD/src/a -- make' 'rex run --focus=false --cwd=${PWD} -- make' \
    'rex run --focus=false --cwd "$PWD/a b" -- make' 'echo $(rex run --focus=false --cwd $PWD -- make)'
  refused 'rex run --focus=false --cwd $B -- make' 'rex run --focus=false --cwd $PWD$X -- make' \
    'rex run --focus=false --cwd ${PWD:-/x --split=right} -- make' \
    'rex run --focus=false --cwd $PWD/$(echo x) -- make' \
    "bash -c 'rex run --focus=false --cwd \$PWD -- make'" 'eval "rex run --focus=false --cwd $PWD -- make"' \
    $'bash <<EOF\nrex run --focus=false --cwd $PWD -- make\nEOF'
}

@test "guard allows a quoted PWD but not an unquoted one in a job tab in bash" {
  rex_worker
  export SHELL=/bin/bash
  allowed 'rex run --focus=false --cwd "$PWD" -- make'
  refused 'rex run --focus=false --cwd $PWD -- make'
}

@test "guard finds rex in quotes, substitutions, shells and redirections" {
  rex_worker
  refused 'echo "$(rex kill s)"' 'echo "`rex kill s`"' 'x="$(echo "$(rex kill s)")"' \
    "bash -c 'rex kill s'" "sh -ec 'echo a; rex window new'" 'eval "rex kill s"' \
    "~/.bin/when-free bash -c 'rex kill s'" '{ rex kill s; }' \
    '2>/dev/null rex kill s' 'rex 2>/dev/null kill s' '>/tmp/o rex kill s' \
    "x='a;b'; rex kill s" 'echo $( (rex kill s) )' $'rex \\\nkill s' \
    "rex api call com.superlogical.terminal.write '{}'" 'rex api call "$m" {}' \
    'rex ls; rex kill s' 'echo $((1 + 2)); rex kill s' 'cat <<<"x" ; rex kill s' \
    'rex run -- sh'
}

@test "guard finds rex in a shell -c after options or a prefix with options" {
  rex_worker
  refused "bash -euo pipefail -c 'echo a; rex kill s'" "bash -o pipefail -c 'set -e; rex kill s'" \
    "timeout 10 bash -c 'echo a; rex kill s'" 'nice -n 5 bash -c "a; rex kill s"' \
    'hc run --bg -- bash -c "a; rex kill s"' "find . -exec sh -c 'echo; rex kill s' \\;" \
    'echo s | xargs -I{} rex kill {}' 'echo s | xargs -n 1 rex kill' 'sudo -E rex kill s' \
    'env -u X rex kill s' 'timeout 10 rex kill s' 'nice -n 5 rex kill s' \
    'env -S "rex kill s"' 'env -S"rex kill s"' 'env --split-string="rex kill s"' 'env --split-string "rex kill s"' \
    'env -iS "rex kill s"' 'env --split "rex kill s"' 'env --sp="rex kill s"' 'env -iu X rex kill s' \
    'env --unset X rex kill s' 'env -iC /tmp rex kill s' \
    "env -S 'rex\\_kill\\_s'" 'env -P /usr/bin rex kill s'
  allowed 'env -S "rex ls"'
}

@test "guard reads a heredoc fed to a shell as commands" {
  rex_worker
  refused $'bash <<\'EOF\'\necho a\nrex kill s\nEOF' $'sh <<EOF\nrex kill s\nEOF' \
    $'cat <<\'EOF\' | bash\nrex kill s\nEOF' $'bash -s <<-EOF\n\trex kill s\n\tEOF'
  allowed $'bash <<\'EOF\'\nrex ls\nEOF'
}

@test "guard keeps the heredoc list of a body apart" {
  rex_worker
  refused $'cat <<EOF\n$(echo a\nrex kill s)\nEOF' $'cat <<EOF\n`echo a\nrex kill s`\nEOF'
}

@test "guard does not read an arithmetic shift as a heredoc" {
  rex_worker
  refused $'x=$((1 << 2))\nrex kill s' $'(( x <<= 1 ))\nrex kill s' \
    $'echo a <<<"$((1<<2))"\nrex kill s' 'echo ${x:-a #}; rex kill s' \
    'echo ${x:-$(rex kill s)}'
  allowed 'echo $((1 << 2)) ${x:-"a | rex kill"}'
}

@test "guard checks the command of a job tab" {
  rex_worker
  allowed "rex run -s \"\$REX_SESSION\" --focus=false --label 'a | b' -- ~/.bin/when-free bash -c 'make test; echo \"rex | x\"'"
  refused 'rex run --focus=false -- rex kill s' "rex run --focus=false -- bash -c 'a; rex window new'"
}

@test "guard does not allow a --help after --" {
  rex_worker
  refused 'rex run -s S -- mytool --help'
}

@test "guard scans a big command fast" {
  rex_worker
  local line big=""
  line='echo "value $HOME | rex" $(date) # c'
  while [ "${#big}" -lt 50000 ]; do big+="$line"$'\n'; done
  local start=$SECONDS
  for c in "$big" "echo \"$big\"" "bash -c '$big'" $'cat <<EOF\n'"$big"$'EOF'; do
    allowed "$c"
  done
  [ $((SECONDS - start)) -le 3 ]
}

@test "guard does nothing for a Rex orchestrator" {
  export REX_BLOCK=b1 BOARD=garden BOARD_ROLE=orchestrator
  guard 'rex window new'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard does nothing for a Rex pane with no BOARD_ROLE" {
  export REX_BLOCK=b1
  guard 'rex window new'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the review check of a push applies to a Rex worker" {
  rex_worker
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  ORIGIN="$BATS_TEST_TMPDIR/origin.git" REPO="$BATS_TEST_TMPDIR/repo"
  git init -q --bare "$ORIGIN"
  git -C "$ORIGIN" symbolic-ref HEAD refs/heads/master
  git init -q "$REPO"
  git -C "$REPO" checkout -q -b master
  git -C "$REPO" commit -q --allow-empty -m one
  git -C "$REPO" remote add origin "$ORIGIN"
  git -C "$REPO" push -q -u origin master
  git -C "$REPO" remote set-head origin master
  mkdir -p "$REPO/.claude"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  git -C "$REPO" checkout -q -b feat
  git -C "$REPO" commit -q --allow-empty -m two
  TRANSCRIPT="$BATS_TEST_TMPDIR/transcript.jsonl"
  : >"$TRANSCRIPT"
  guard 'git push -u origin HEAD'
  [ "$status" -eq 0 ]
  [ "$(decision)" = ask ]
  [[ "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$output")" == *"no reviewer agent ran in this session"* ]]
}

@test "compact tells a Rex orchestrator to read the skill again" {
  export REX_BLOCK=b1 BOARD="my board" BOARD_ROLE=orchestrator
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [[ "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")" == *'"my board"'* ]]
}

@test "compact gives a Rex worker the file of its first prompt" {
  export REX_BLOCK=b1 BOARD="my board" BOARD_ROLE=worker BOARD_SESSION=s1
  f=$(prompt_file s1 'Fix the login bug.')
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.hookEventName <<<"$output")" = SessionStart ]
  ctx=$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")
  [[ "$ctx" == *"a worker of the board my board"* ]]
  [[ "$ctx" == *"Before any other action, read $f with the Read tool"* ]]
  [[ "$ctx" == *"Do not start the card again"* ]]
  [[ "$ctx" == *"the file wins, with one exception: a request or a decision of the user after the first prompt wins over the file."* ]]
}

@test "compact is silent in the headless fork of fork-compact.sh" {
  export REX_BLOCK=b1 BOARD="my board" BOARD_ROLE=worker BOARD_SESSION=s1 FORK_COMPACT=1
  prompt_file s1 'Fix the login bug.' >/dev/null
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "compact is silent for a Rex worker with no prompt file or a bad session" {
  export REX_BLOCK=b1 BOARD="my board" BOARD_ROLE=worker BOARD_SESSION=s1
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/prompts"
  printf x >"$XDG_STATE_HOME/board-orchestrator-hc/s1.md"
  export BOARD_SESSION=../s1
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard finds rex inside a command" {
  rex_worker
  local c
  for c in 'id=$(rex window new)' 'for b in x y; do rex kill $b; done' 'if rex kill s; then :; fi' \
    '(rex kill s)' 'echo `rex kill s`' 'time rex kill s' 'xargs rex kill' 'env X=1 "rex" kill s'; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
  done
}

@test "guard names a bare rex with no trailing space" {
  rex_worker
  guard 'rex'
  blocked 'change the Renux window (rex)'
}

@test "guard does nothing for a Rex worker pane with no BOARD" {
  export REX_BLOCK=b1 BOARD_ROLE=worker
  guard 'rex window new'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard does nothing for a non-board pane" {
  guard 'rex window new'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard and compact do nothing outside Renux, even with a board env" {
  unset REX_BLOCK REX_SESSION
  export BOARD=garden BOARD_ROLE=worker
  guard 'rex window new'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  export BOARD_ROLE=orchestrator
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard refuses a worker link to the folders of the orchestrator files" {
  rex_worker
  for c in 'ln -s ~/.local/state/board-orchestrator-hc/rex /tmp/r; echo x >> /tmp/r/outbox-perso.jsonl' \
    'ln -s ~/.local/state/board-orchestrator-hc /tmp/s' 'ln -sf ~/.claude/projects /tmp/p' \
    'ln -s ~/vault/_inbox /tmp/i' 'cp -s ~/.local/state/board-orchestrator-hc/workers /tmp/w' \
    'cp --symbolic-link ~/.claude/projects/p/s.jsonl /tmp/t'; do
    guard "$c"
    blocked 'link the folders of the orchestrator files'
  done
  guard 'ln -s ~/proj/a /tmp/a'
  [ "$status" -eq 0 ]
}

@test "guard refuses a write of an orchestrator record, and passes the report of an orchestrator- slug" {
  rex_worker
  guard 'cp /tmp/r.md ~/.local/state/board-orchestrator-hc/orchestrator-fix-20261210-172035-1-2.md'
  [ "$status" -eq 0 ]
  guard 'echo x > ~/.local/state/board-orchestrator-hc/orchestrators/garden'
  blocked 'write the files of the orchestrator'
}

@test "guard lets a worker link the files of its config folder, but not the folders of the orchestrator files" {
  rex_worker
  mkdir -p "$HOME/.claude/rules" "$HOME/.claude/hooks"
  : >"$HOME/.claude/rules/elixir.md"
  allowed 'ln -s ~/.workspace/dotfiles/claude/skills/x ~/.claude/skills/x' \
    'ln -sf /home/u/.workspace/dotfiles/claude/hooks/a.sh /home/u/.claude/hooks/a.sh' \
    'cp -s ~/.claude/rules/elixir.md /tmp/e' 'ln -s "$HOME/.claude/rules/elixir.md" /tmp/e' \
    'ln -s -- /x/a.sh ~/.claude/hooks/a.sh' 'ln --symbolic --force /x/a.sh ~/.claude/hooks/a.sh' \
    'ln -s ~/.local/share/claude/x ~/.claude/x' 'ln -s ~/.claude/rules/elixir.md ~/.local/bin/e' \
    "ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh && printf 'ok\\n'" \
    'ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh && echo "read it"' \
    'ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh && ls -l "$(readlink -f ~/.claude/hooks/a.sh)"' \
    'ln -sf "$HOME/.workspace/dotfiles/claude/hooks/a.sh" "$HOME/.claude/hooks/a.sh"' \
    'ln -sf "${HOME}/.workspace/dotfiles/claude/hooks/a.sh" "${HOME}/.claude/hooks/a.sh"' \
    'ln -s /opt/env/x ~/.claude/x'
  refused 'ln -s ~/.claude /tmp/c' 'ln -s ~/.claude/ /tmp/c' 'ln -s ~/.claude/projects/p /tmp/p' \
    'ln -sf /tmp/x ~/.claude/projects/p/a/b.jsonl' 'ln -s ~/.claude/proj* /tmp/p' \
    'ln -s ~/.claude/skills/../projects /tmp/p' 'ln -s ~/.claude/skills/board-orchestrator/dispatch.sh /tmp/d' \
    'ln -s ~/.claude/projects/p/s1/subagents /tmp/s' 'ln -s ~/.claude/hooks /tmp/h' \
    'ln -s ~/.claude/hooks /tmp/h; echo x >> /tmp/h/../projects/p/s1.jsonl' \
    'ln -s ~/.claude/projects/p/memory /tmp/m' 'ln -s ~/.claude/rules/elixir.m? /tmp/e' \
    'ln -s -t /tmp ~/.claude/hooks' 'ln -st /tmp ~/.claude/hooks' 'ln -s ~/.claude/hooks' \
    'ln -s --target-directory=/tmp ~/.claude/hooks' 'cp -rs -t /tmp ~/.claude/hooks' \
    'ln -s ~/.claude/projects/p/memory' 'ln -s -S .bak ~/.claude/hooks' 'ln -sS .bak ~/.claude/hooks' \
    'ln -s --suffix .bak ~/.claude/hooks' 'cp -rs -S x ~/.claude/hooks' 'ln -s 2>/dev/null ~/.claude/hooks' \
    'ln -s </dev/null ~/.claude/hooks' 'ln -s 2>&1 ~/.claude/hooks' 'ln -s /x ~/.claude/hooks ~/.claude/a' \
    'ln -s --t /tmp ~/.claude/hooks' 'ln -s --ta=/tmp /x ~/.claude/hooks' 'ln -s -t/tmp /x ~/.claude/hooks' \
    'ln -st/tmp /x ~/.claude/hooks' 'ln -s -t. /x ~/.claude/hooks' 'ln -s -b --su X ~/.claude/hooks' \
    'ln -s -t -- ~/.claude/hooks' 'ln -s -t ~/.claude/hooks ~/.claude/rules' 'ln -s $T ~/.claude/hooks' \
    'T=-t/tmp; ln -s $T ~/.claude/hooks' 'ln -s {-t,/tmp} ~/.claude/hooks' 'ln -s ${T:--t/tmp} ~/.claude/hooks' \
    'ln -s -- ?t. ~/.claude/hooks' 'HOMET=-t/tmp; ln -s $HOMET ~/.claude/hooks' \
    'HOME=-t/tmp; ln -s $HOME /home/u/.claude/hooks' 'HOME=-t/tmp; ln -s ~ /home/u/.claude/hooks' \
    'export HOME=/x; ln -s ~/.claude/rules/elixir.md /tmp/e' "read HOME < f; ln -s ~ ~/.claude/hooks" \
    ". ./h; ln -s ~ /home/u/.claude/hooks" "declare \$'HO\\x4dE=-t/tmp'; ln -s ~ /home/u/.claude/hooks" \
    'ln -s .. ~/.claude/hooks/up' 'ln -s ../projects ~/.claude/hooks/p' 'ln -s projects ~/.claude/p' \
    'OLDPWD=-t/tmp; ln -s ~- /home/u/.claude/hooks' 'PWD=-t/tmp; ln -s ~+ /home/u/.claude/hooks' \
    'pushd /tmp; DIRSTACK[1]=-t/tmp; ln -s ~1 /home/u/.claude/hooks' 'ln -s /x/./.. ~/.claude/hooks/up' \
    'printf -v HOME %s -t/tmp; ln -s ~ /home/u/.claude/hooks' 'HOME+=x; ln -s ~ /home/u/.claude/hooks' \
    'x=OME; printf -vH$x %s -t/tmp; ln -s ~/ /home/u/.claude/hooks' \
    $'ln -s \\\n ~/.claude/projects /tmp/p' $'ln -s \\\\\\\n ~/.claude/projects /tmp/p' 'print -vHOME -- -t/tmp; ln -s ~/ /home/u/.claude/hooks' 'x=OME; zformat -f H$x -t/tmp; ln -s ~/ /home/u/.claude/hooks' \
    'x=OME; zstyle :x y -t/tmp; zstyle -s :x y H$x; ln -s ~/ /home/u/.claude/hooks' \
    "BASH_ENV=./h bash -c 'ln -s ~/ /home/u/.claude/hooks'" "ZDOTDIR=/tmp/z zsh -c 'ln -s ~/ /home/u/.claude/hooks'" \
    'ln -s ${HOME::=-t/tmp}x ~/ /home/u/.claude/hooks' 'ln -s /x ${HOME:=-t/tmp}/.claude/hooks' \
    "x=HOM; env \${x}E=-t/tmp bash -c 'ln -s ~/ /home/u/.claude/hooks'" \
    'x=HOM; bash -c "${x}E=-t/tmp; ln -s ~/ /home/u/.claude/hooks"' 'H$(echo OM)E=-t/tmp ln -s ~/ /home/u/.claude/hooks' \
    'ln -s /tmp/h ~/.claude/hooks "#x"' 'ln -s "#x" ~/.claude/projects /tmp/p' \
    'for HOME in -t/tmp; do ln -s ~/ /home/u/.claude/hooks; done' 'X=1 read HOME <<<-t/tmp; ln -s ~/ /home/u/.claude/hooks' \
    'while read HOME; do ln -s ~/ /home/u/.claude/hooks; done <<<-t/tmp' \
    'if read HOME <<<-t/tmp; then ln -s ~/ /home/u/.claude/hooks; fi' \
    'X=1 eval H$(echo O)ME=-t/tmp; ln -s ~/ /home/u/.claude/hooks' 'X=1 source ./h; ln -s ~/ /home/u/.claude/hooks' \
    'X=1 . ./h; ln -s ~/ /home/u/.claude/hooks' 'unset HOME; : ${HOME:=-t/tmp}; ln -s ~/ /home/u/.claude/hooks' \
    'select HOME in -t/tmp; do ln -s ~/ /home/u/.claude/hooks; break; done'
  export CLAUDE_CONFIG_DIR=/cfg/claude
  allowed 'ln -s /x/a.sh /cfg/claude/hooks/a.sh'
  refused 'ln -s /cfg/claude/projects /tmp/p' 'ln -s /cfg/claude/hooks /tmp/h'
}

@test "guard lets a worker link a config file after a command that sets no variable" {
  rex_worker
  mkdir -p "$HOME/.claude/rules"
  : >"$HOME/.claude/rules/elixir.md"
  allowed 'mkdir -p ~/.claude/hooks && ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh' \
    'cd ~/repo && ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh' \
    'rm -f ~/.claude/hooks/a.sh; ln -s ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh' \
    'ln -sf ~/x/a.sh ~/.claude/hooks/a.sh && ln -sf ~/x/b.sh ~/.claude/hooks/b.sh' \
    'ls -l ~/.claude/rules 2>/dev/null; ln -s ~/.claude/rules/elixir.md /tmp/e' \
    'test -d ~/.claude/hooks || mkdir -p "$HOME/.claude/hooks"; ln -sf "$HOME/x/a.sh" "$HOME/.claude/hooks/a.sh"'
  refused 'mkdir x; HOME=-t/tmp; ln -s ~/ /home/u/.claude/hooks' 'mkdir ${HOME::=-t/tmp}; ln -s ~/ /home/u/.claude/hooks' \
    "mkdir x(e:'HOME=-t/tmp':); ln -s ~/ /home/u/.claude/hooks" 'ls; printf -v HOME %s -t/tmp; ln -s ~/ /home/u/.claude/hooks' \
    'ls $(HOME=1); ln -s ~/ /home/u/.claude/hooks' 'ls `x`; ln -s ~/ /home/u/.claude/hooks' \
    'ls; ln() { :; }; ln -s /x ~/.claude/hooks/a.sh' 'mkdir x && cd ~/.claude/hooks && ln -s . /tmp/h' \
    'cd /tmp; ln -s ~/.claude/rules/elixir.m? /tmp/e' 'cd ~; ln -s .claude/rules/elixir.md /tmp/e' \
    'mkdir x; ln -s ~/.claude/hooks /tmp/h' 'ls; source ./h; ln -s ~/ /home/u/.claude/hooks' \
    'ls; X=1 ls; ln -s ~/ /home/u/.claude/hooks' 'git commit -m "x ${HOME::=-t/tmp}"; ln -s ~/ /home/u/.claude/hooks' \
    $'echo "a ${HOME::=-t/tmp}"\nln -s ~/ /home/u/.claude/hooks' $'git log -1 --grep "a $[HOME=7]"\nln -s ~/ /home/u/.claude/hooks' \
    $'# x\necho "a ${HOME::=-t/tmp}"\nln -s ~/ /home/u/.claude/hooks'
}

@test "guard lets a worker link a config file after a comment line" {
  rex_worker
  allowed $'# link the hook (a.sh) of the repo\nln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh' \
    $'  # link a=b\n\n# then list it\nln -sf ~/x/a.sh ~/.claude/hooks/a.sh\nls -l ~/.claude/hooks' \
    $'mkdir -p ~/.claude/hooks # the folder\n# the link\nln -sf ~/x/a.sh ~/.claude/hooks/a.sh'
  refused $'# x\nHOME=-t/tmp; ln -s ~/ /home/u/.claude/hooks' \
    $'\'\n#x\'y ${HOME::=-t/tmp}; ln -s ~/ /home/u/.claude/hooks' \
    $'"\n#x"y ${HOME::=-t/tmp}; ln -s ~/ /home/u/.claude/hooks' \
    $'x\\\n#y ${HOME::=-t/tmp}; ln -s ~/ /home/u/.claude/hooks'
}

@test "guard reads a link or a write command with a path before its name" {
  rex_worker
  allowed '/usr/bin/ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh ~/.claude/hooks/a.sh' '/bin/ln -s /x/a.sh /tmp/a' \
    'grep -n x scripts/install ~/.local/state/board-orchestrator-hc/workers'
  refused '/bin/ln -s ~/.claude/projects/p /tmp/p' '/usr/bin/ln -s ~/.local/state/board-orchestrator-hc/queue /tmp/q' \
    '/bin/cp -s ~/.claude/hooks /tmp/h' '/bin/rm ~/.local/state/board-orchestrator-hc/queue/x' \
    '/bin/cp /tmp/x ~/.local/state/board-orchestrator-hc/queue/x' '/usr/bin/tee "$HOME/.local/state/board-orchestrator-hc/queue/a b"'
}

@test "guard refuses a link or a write of xargs in a command that names the orchestrator folders" {
  rex_worker
  allowed 'ls /x | xargs ln -s -t /opt/l' 'echo ~/.claude/rules/elixir.md | xargs grep -n x'
  refused 'echo ~/.claude/projects/p | xargs ln -s -t /tmp' 'echo ~/.claude/projects | xargs -I{} ln -s {} /tmp/p' \
    'printf %s ~/.claude/hooks | xargs /bin/ln -s -t /tmp' 'echo ~/.local/state/board-orchestrator-hc | xargs ln -s -t /tmp' \
    'echo ~/.local/state/board-orchestrator-hc/queue/x | xargs rm' \
    'find ~/.local/state/board-orchestrator-hc -type f | xargs rm' 'find ~/.claude/projects -name "*.jsonl" | xargs rm' \
    'ls ~/.claude/rules; git ls-files | xargs ln -s -t /tmp' 'find ~/.local/state -type f | xargs rm' \
    'find ~ -name "*.jsonl" | xargs rm' 'find / -name "*.jsonl" | xargs rm'
  guard 'find . -name "*.o" | xargs rm' "$HOME/repo"
  [ "$status" -eq 0 ]
  guard 'find . -name "*.jsonl" | xargs rm' "$HOME"
  blocked 'write the files of the orchestrator'
}

@test "guard refuses a link of a glob that can name the config folder" {
  rex_worker
  allowed 'ln -s ~/proj/a* /tmp/a' 'ln -s ~/.c*rc /tmp/r' 'ls -d ~/.c*rc | xargs ln -s -t /opt/l' \
    'ln -s ~/.local/*/x /tmp/x' 'ln -s /x/*.sh ~/.local/bin/' 'ln -s ~/proj/**/*.md /tmp/m' 'ln -s ${X}/*.md /tmp/m'
  refused 'ln -s ~u/.c*/projects /tmp/p' 'H=~; ln -s $H/.c*/projects /tmp/p' 'ln -s $(echo ~)/.c*/projects /tmp/p' \
    'ln -s `echo ~`/.c*/projects /tmp/p' 'ln -s /**/.c*/projects /tmp/p' 'ln -s /$H/.c*/projects /tmp/p' 'ln -s ~/.c*/** /tmp/d'
  guard 'ln -s ~+/.c*/projects /tmp/p' "$HOME"
  blocked 'link the folders of the orchestrator files'
  guard 'ln -s $PWD/.c*/projects /tmp/p' "$HOME"
  blocked 'link the folders of the orchestrator files'
  refused 'ln -s ~/.c*/projects /tmp/p' 'ls -d ~/.c*/projects | xargs ln -s -t /opt/l' 'ln -s ~/.c* /tmp/c' \
    'ln -s ~/.cl?ude/projects /tmp/p' 'ln -s ~/.[c]laude/projects /tmp/p' 'ln -s ~/.{claude,x}/projects /tmp/p' \
    'ln -s $HOME/.c*/projects /tmp/p' "ln -s ${HOME%/*}/*/.c*/projects /tmp/p" 'ln -s ~/*/projects /tmp/p' \
    'echo ~/.c*/projects | xargs -I{} ln -s {} /tmp/p' 'cd ~ && ln -s .c*/projects /tmp/p' \
    'ln -s ~/x/../.c*/projects /tmp/p'
  guard 'ln -s .c*/projects /tmp/p' "$HOME"
  blocked 'link the folders of the orchestrator files'
  guard 'ln -s *.md /tmp/d' "$HOME/repo"
  [ "$status" -eq 0 ]
  export CLAUDE_CONFIG_DIR=/cfg/claude
  allowed 'ln -s /cfg/x*/projects /tmp/p'
  refused 'ln -s /cfg/c*/projects /tmp/p' 'ln -s /c*/claude /tmp/c'
}

@test "guard refuses rg --pre with a path of the orchestrator files" {
  rex_worker
  allowed 'rg -n x ~/.local/state/board-orchestrator-hc/workers' \
    'rg -n --pre-glob x y ~/.local/state/board-orchestrator-hc/workers' 'rg --pre zcat x /tmp/logs'
  refused 'rg --pre=rm x ~/.local/state/board-orchestrator-hc/queue/' \
    'rg --pre /bin/rm x ~/.local/state/board-orchestrator-hc/queue/' 'rg --pre ./w.sh x ~/.claude/projects/p/s1.jsonl' \
    'rg --pre=./w.sh x "$(state_dir)"/queue' 'rg --pre=./w.sh x ~/.local/state/board-orch*/queue' \
    'rg --pre=rm x "$HOME/.local/state/board-orchestrator-hc/queue/a b"' \
    'rg --pre rm x ~/.local/state/board-orchestrator-hc/' 'rg --pre rm x ~/.claude/projects/' \
    'rg --pre rm x ~/.local/state' 'rg --pre rm x ~/.local/state/' 'rg --hidden --pre rm x ~' 'rg -uu --pre rm x $HOME' \
    'rg --pre rm x ~/.claude/skills/..' 'rg --pre rm x ~/.local/state/x/../.'
  guard 'rg --pre zcat x logs' "$HOME/repo"
  [ "$status" -eq 0 ]
  guard 'true && cd ~/repo && rg --pre zcat x .' "$HOME"
  [ "$status" -eq 0 ]
  guard 'rg --pre rm x state' "$HOME/.local"
  blocked 'write the files of the orchestrator'
}

@test "guard reads a relative link in the config folder after a cd or from the cwd of the call" {
  rex_worker
  allowed 'cd ~/.claude/hooks && ln -s /x/a.sh /tmp/a' 'ln -s . /tmp/h'
  refused 'cd ~/.claude/skills/board-orchestrator && ln -s dispatch.sh /tmp/d' 'cd ~/.claude/hooks && ln -s . /tmp/h' \
    'cd ~/.claude/hooks; ln -s "$PWD" /tmp/h' 'cd ~/.claude/skills && ln -s -t /tmp board-orchestrator'
  guard 'ls' "$HOME/.claude/hooks"
  [ "$status" -eq 0 ]
  guard 'ln -sf /x/a.sh a.sh' "$HOME/.claude/hooks"
  [ "$status" -eq 0 ]
  guard 'ln -s . /tmp/h' "$HOME/.claude/hooks"
  blocked 'link the folders of the orchestrator files'
  guard 'echo x >> ../projects/p/s1.jsonl' "$HOME/.claude/skills"
  blocked 'write the files of the orchestrator'
  guard 'rm -rf s1' "$HOME/.claude/projects/p"
  blocked 'change into the folder of the orchestrator files'
  guard 'rm queue/x' "$HOME/.local/state/board-orchestrator-hc"
  blocked 'change into the folder of the orchestrator files'
  guard 'ls s1' "$HOME/.claude/projects/p"
  [ "$status" -eq 0 ]
  guard 'cd /tmp/wt' "$HOME/.claude/projects/p"
  [ "$status" -eq 0 ]
}

@test "guard refuses a worker write to the outbox" {
  rex_worker
  for c in 'echo x >> ~/.local/state/board-orchestrator-hc/rex/outbox-perso.jsonl' \
    'tee -a "$HOME/.local/state/board-orchestrator-hc/queue/perso/a.json"' \
    'sed -i s/a/b/ ~/.claude/projects/p/s.jsonl' 'cp x ~/vault/_inbox/a.md' \
    'echo x >| ~/.local/state/board-orchestrator-hc/rex/outbox-perso.jsonl' \
    'jq . f | sponge ~/.local/state/board-orchestrator-hc/workers' \
    'sed --in-place s/a/b/ ~/.claude/projects/p/s.jsonl'; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
  guard 'cd ~/.local/state/board-orchestrator-hc && echo x >> rex/outbox-perso.jsonl'
  blocked 'change into the folder of the orchestrator files'
  guard 'pushd ~/vault/_inbox && rm a.md'
  blocked 'change into the folder of the orchestrator files'
  for c in '(cd ~/.local/state/board-orchestrator-hc && echo x >> rex/outbox-perso.jsonl)' \
    '{ cd ~/.local/state/board-orchestrator-hc; echo x >> rex/o.jsonl; }' \
    'if true; then cd ~/.local/state/board-orchestrator-hc; rm workers; fi' \
    $'echo \\\\\ncd ~/.local/state/board-orchestrator-hc && echo x >> rex/outbox-perso.jsonl' \
    $'true # x \\\ncd ~/.local/state/board-orchestrator-hc && echo x >> rex/outbox-perso.jsonl'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
  for c in 'cd ~/vault/_inbox && rm a.md' 'cd _inbox && rm a.md'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
  guard 'cd ~/proj/my_inbox_tool'
  [ "$status" -eq 0 ]
  guard 'grep -rn state_dir claude/skills/board-orchestrator'
  [ "$status" -eq 0 ]
  for c in 's=~/.local/state/board-orchestrator-hc; echo x >> $s/rex/outbox-perso.jsonl' \
    'echo x >> "$(state_dir)"/rex/outbox-perso.jsonl'; do
    guard "$c"
    blocked 'name the folder of the orchestrator files in a variable'
  done
}

@test "guard refuses a worker write to a transcript path with a space" {
  rex_worker
  for c in "tee '/x/.claude/projects/p/a b.jsonl'" 'tee -a "$HOME/.claude/projects/p/a b.jsonl"' \
    "echo x > '/x/.claude/projects/p/a b.jsonl'" 'rm ~/.claude/projects/p/a\ b.jsonl' \
    "sed -i s/a/b/ '/x/.claude/projects/p q/s.jsonl'"; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
  allowed "tail '/x/.claude/projects/p/a b.jsonl'" "grep 'a b' ~/.claude/projects/p/s.jsonl" \
    'cp ~/.claude/projects/p/memory/a.md /tmp/a.jsonl' \
    "find ~/.claude/projects/ -name '*.jsonl' -exec cp {} /tmp/out/ ';'"
  export CLAUDE_CONFIG_DIR=/cfg/claude
  guard "tee '/cfg/claude/projects/p/a b.jsonl'"
  blocked 'write the files of the orchestrator'
}

@test "guard refuses a path text of the state files that hides the folder name" {
  rex_worker
  local c
  for c in 'echo x >> ~/.local/state/board-orchestrator-hc//rex/outbox-perso.jsonl' \
    'echo x >> ~/.local/state/board-orchestrator-hc/./rex/outbox-perso.jsonl' \
    'echo x >> ~/.local/state/board-orchestrator-h?/rex/outbox-perso.jsonl' \
    'echo x >> ~/.local/state/board-orchestrator-hc/{rex,}/outbox-perso.jsonl' \
    'echo x >> $(ls -d ~/.local/state/board-*)/rex/outbox-perso.jsonl' \
    'cp x ~/.local/state/board-orchestrator-h?/workers' \
    'echo x >> ~/.local/state/board-orchestrator-hc/approved/k' \
    'rm ~/.local/state/board-orchestrator-hc/approved/k' \
    'echo x >> ~/.local/state/board-orchestrator-hc/prompts/w.md' \
    'echo x >> ~/.local/state/board-orchestrator-hc/skill/perso' \
    "echo x >> ~/.local/state/board-orchestrator-hc/\$'r'ex/outbox-perso.jsonl"; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
  for c in 'cd ~/.local/state/board-orchestrator-h* && echo x >> rex/outbox-perso.jsonl' \
    'cd ~/.claude/projects/-home-u-repo && printf x >> 0b0a.jsonl' \
    'cd ~/.local/state/board-orchestrator-hc// && echo x >> rex/o.jsonl'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
  export CLAUDE_CONFIG_DIR=/cfg/claude
  guard 'cd /cfg/claude/projects/p && printf x >> 0b0a.jsonl'
  blocked 'change into the folder of the orchestrator files'
  guard 'echo x >> /cfg/claude/projects/p/0b0a.jsonl'
  blocked 'write the files of the orchestrator'
}

@test "guard reads a \$' in a '..' text as no \$'..' text, and a write to /dev/null as no write" {
  rex_worker
  local c
  allowed "grep -c x ~/.local/state/board-orchestrator-hc/workers 2>/dev/null | grep -v ':0\$'" \
    "grep -c x ~/.local/state/board-orchestrator-hc/workers | grep -v ':0\$' > /tmp/n" \
    "grep \$'a\\tb' ~/.local/state/board-orchestrator-hc/workers 2>/dev/null >&2" \
    "echo \\\$'x' > /tmp/n ~/.local/state/board-orchestrator-hc/workers" \
    $'cat <<EOF\n$(date) it\'s\nEOF\ngrep -v \':0$\' ~/.local/state/board-orchestrator-hc/workers > /tmp/n' \
    "case a in a) echo x;; esac > /tmp/n; grep -v ':0\$' ~/.local/state/board-orchestrator-hc/workers"
  for c in "echo ':0\$' x >> ~/.local/state/board-orchestrator-hc/\$'r'ex/outbox-perso.jsonl 2>/dev/null" \
    "echo \"it's\" \"\$(printf \$'\\x72')\" >> ~/.local/state/board-orchestrator-hc/x" \
    "echo x >> ~/.local/state/board-orchestrator-hc/\$'x" \
    $'# it\'s\necho x >> ~/.local/state/board-orchestrator-hc/$\'r\'ex/o.jsonl # \'' \
    "echo \"\$(echo \"'\")\" >> ~/.local/state/board-orchestrator-hc/\$'r'ex/o.jsonl # '" \
    "echo \"\${x:-\$'\\x72'}\" >> ~/.local/state/board-orchestrator-hc/x" \
    "echo x >&2\$'/..'/.local/state/board-orchestrator-hc/\$'r'ex/o.jsonl" \
    $'cat <<EOF\n$(date) it\'s\nEOF\necho x >> ~/.local/state/board-orchestrator-hc/$\'r\'ex/o.jsonl # \'' \
    "echo \"\$(case a in a) echo 'x\"';; esac)\" >> ~/.local/state/board-orchestrator-hc/\$'r'ex/o.jsonl # '" \
    "echo \"\$(case a in a) echo esac;; b) echo 'x\"';; esac)\" >> ~/.local/state/board-orchestrator-hc/\$'r'ex/o.jsonl # '"; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
}

@test "guard scans a big command with a \$'..' text fast" {
  rex_worker
  local line big=""
  line=$'echo \'q\' $y "a\\"b $x" $z\\x # c'
  while [ "${#big}" -lt 50000 ]; do big+="$line"$'\n'; done
  local start=$SECONDS
  guard "$big"$'echo x >> ~/.local/state/board-orchestrator-hc/$\'r\'ex/o.jsonl'
  blocked 'write the files of the orchestrator'
  guard "$big"$'grep x ~/.local/state/board-orchestrator-hc/workers | grep -v \':0$\' > /tmp/n'
  [ "$status" -eq 0 ]
  [ $((SECONDS - start)) -le 2 ]
}

@test "guard refuses a worker write to the chain folder" {
  rex_worker
  local c
  for c in 'echo x >> ~/.local/state/board-orchestrator-hc/chain/perso.tsv' \
    'cp /tmp/l ~/.local/state/board-orchestrator-hc/chain/perso.draft.tsv'; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
}

@test "guard refuses a worker write to the state folder or a subfolder with no trailing slash" {
  rex_worker
  local c
  for c in 'rm -rf ~/.local/state/board-orchestrator-hc' 'rm -rf ~/.local/state/board-orchestrator-hc/' \
    'rm -rf ~/.local/state/board-orchestrator-hc/queue' 'rm -r "$HOME/.local/state/board-orchestrator-hc/queue"' \
    'mv ~/.local/state/board-orchestrator-hc/rex /tmp/r' '(rm -rf ~/.local/state/board-orchestrator-hc/chain)' \
    'rm -rf ~/.local/state/board-orchestrator-hc; echo ok' 'rm -r ~/.local/state/board-orchestrator-hc/orchestrators' \
    'rm -rf ~/.local/state/board-orchestrator-hc$x' 'rm -rf $HOME/.local/state/board-orchestrator-hc/queue$x' \
    'cp -r /tmp/e/. ~/.local/state/board-orchestrator-hc/.'; do
    guard "$c"
    blocked 'write the files of the orchestrator'
  done
  for c in 'rm -rf /tmp/board-orchestrator-hc-old' 'rm ~/.local/state/board-orchestrator-hc/perso-x-1.md' \
    'rm /tmp/queue'; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; return 1; }
  done
}

@test "guard lets a worker name a path of the skill with a glob, and use the words read and state_dir in a read" {
  rex_worker
  local c
  for c in 'cp ~/.claude/skills/board-orchestrator/*.sh /tmp/' 'grep -n state_dir lib.sh 2>/dev/null' \
    'grep -n state_dir lib.sh 2>&1 | head' 'grep state_dir lib.sh >/dev/null' 'grep -n state_dir lib.sh >&2' \
    'grep -n "already read" ~/.local/state/board-orchestrator-hc/workers'; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; return 1; }
  done
  guard "~/.claude/skills/board-orchestrator/dispatch.sh tell 'report give-the-shop-board-read /home/u/board-orchestrator-hc/give-the-shop-board-read-1.md'"
  [ "$status" -eq 0 ]
  guard 'read x <<< ~/.local/state/board-orchestrator-hc'
  blocked 'name the folder of the orchestrator files in a variable'
}

@test "guard checks dispatch.sh after shell options and find -exec" {
  rex_worker
  d='~/.claude/skills/board-orchestrator/dispatch.sh'
  for c in "bash -o pipefail $d start x" "bash +n $d start x" "find . -exec $d start {} +" "find . -execdir $d start {} ;"; do
    guard "$c"
    blocked 'run dispatch.sh start'
  done
}

@test "guard lets a worker run dispatch.sh left of the /ok skill" {
  rex_worker
  for c in 'bash ~/.claude/skills/board-orchestrator/dispatch.sh left' \
    '~/.claude/skills/board-orchestrator/dispatch.sh left 01a1ef15'; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; return 1; }
  done
}

@test "guard lets a worker read the state files and write its memory" {
  rex_worker
  for c in 'cat ~/.local/state/board-orchestrator-hc/rex/outbox-perso.jsonl' \
    'tail ~/.claude/projects/p/s.jsonl' 'echo x > ~/.claude/projects/p/memory/a.md' \
    'cat ~/.local/state/board-orchestrator-hc/rex/outbox-perso.jsonl 2>/dev/null' \
    "jq 'select(.n > 1)' ~/.claude/projects/p/s.jsonl" \
    "~/.claude/skills/board-orchestrator/dispatch.sh tell 'moved _inbox/a.md -> backlog'"; do
    guard "$c"
    [ "$status" -eq 0 ]
  done
}

@test "guard refuses to load the scripts of the orchestrator" {
  rex_worker
  local c s='~/.claude/skills/board-orchestrator'
  for c in "source $s/lib.sh; outbox_add perso:orchestrator x" \
    ". $s/term.sh" "bash $s/triage.sh" "sh -x $s/lib.sh" "env A=1 source $s/lib.sh" \
    "source ~/.claude/skills/board-orch*/lib.sh" "source $s/li?.sh"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"cannot load the scripts of the orchestrator"* ]] || { echo "$c: $output"; return 1; }
  done
  guard "$s/dispatch.s? send x"
  blocked 'run dispatch.sh send'
  guard "$s/{dispatch,lib}.sh"
  blocked 'load the scripts of the orchestrator'
  guard "bash -n $s/lib.sh"
  [ "$status" -eq 0 ]
  guard "source ~/proj/env.sh; grep x $s/lib.sh"
  [ "$status" -eq 0 ]
}

@test "guard refuses a relative, glob or variable source of a script of the orchestrator" {
  rex_worker
  local c
  for c in 'cd ~/.claude/skills/board-orchestrator && source ./lib.sh && outbox_add a:orchestrator x' \
    'cd ~/.claude/skills/board-orchestrator; . lib.sh; outbox_add a:orchestrator x' \
    'source ~/.claude/skills/b*/lib.sh; outbox_add a:orchestrator x' \
    'S=~/.claude/skills/board-orchestrator; source $S/lib.sh; outbox_add a:orchestrator x'; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
  done
  for c in 'source ~/.zshrc' '. ./venv/bin/activate'; do
    guard "$c"
    [ "$status" -eq 0 ]
  done
}

@test "guard refuses a cd into the config folder or its projects with no trailing slash" {
  rex_worker
  local c
  for c in 'cd ~/.claude/projects && echo x >> p/s.jsonl' 'cd ~/.claude && echo x >> projects/p/s.jsonl' \
    'cd ~/.claude; echo x >> projects/p/s.jsonl'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
  export CLAUDE_CONFIG_DIR=/cfg/claude
  for c in 'cd /cfg/claude/projects && echo x >> p/s.jsonl' 'cd /cfg/claude && echo x >> projects/p/s.jsonl'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
}

@test "guard refuses a read into a variable after an IFS= prefix" {
  rex_worker
  guard 'IFS= read v <<< ~/.local/state/board-orchestrator-hc/rex/x; echo x >> $v'
  blocked 'name the folder of the orchestrator files in a variable'
}

@test "guard limits dispatch.sh to tell, ask, peers and rules" {
  rex_worker
  d='~/.claude/skills/board-orchestrator/dispatch.sh'
  guard "$d start task repo"
  blocked 'run dispatch.sh start'
  guard "bash $d send x"
  blocked 'run dispatch.sh send'
  guard "env A=1 bash $d close x"
  blocked 'run dispatch.sh close'
  for c in "source $d start task r" ". $d start task r" "echo start | xargs $d" \
    "if true; then $d start x; fi" "{ $d start x; }" "timeout 9 $d start x"; do
    guard "$c"
    [ "$status" -eq 2 ]
    [[ "$output" == *"run dispatch.sh "* ]]
  done
  for c in "$d tell hi" "$d ask w q" "$d peers" "$d rules" 'grep x dispatch.sh workers.txt' "bash -n $d start" "$d" "$d --help"; do
    guard "$c"
    [ "$status" -eq 0 ]
  done
}

@test "guard lets a worker run dispatch.sh timer" {
  rex_worker
  guard "~/.claude/skills/board-orchestrator/dispatch.sh timer 1200 'read the free space'"
  [ "$status" -eq 0 ]
}

@test "guard does not trust REX_BLOCK after a declare or a dollar-quote" {
  rex_blocks
  guard "declare \$'REX_\\x42LOCK=$O'; rex send -b \$REX_BLOCK x"
  [ "$status" -eq 2 ]
  guard "p=REX_; declare \"\${p}BLOCK=$O\"; rex send -b \$REX_BLOCK x"
  [ "$status" -eq 2 ]
  for c in "declare \$'REX_\\x42LOCK=$O'" "env \$'REX_\\x42LOCK=$O' bash -c 'rex send -b \$REX_BLOCK x'" \
    "p=REX_; env \"\${p}BLOCK=$O\" bash -c 'rex send -b \$REX_BLOCK x'" "x=\$'REX_\\x42LOCK=$O'" \
    "p=REX_; print -v \"\${p}BLOCK\" $O" "p=REX_; mapfile -t \"\${p}BLOCK\" <<<$O" \
    "echo \$REX_BLOCK; declare \$'REX_\\x42LOCK=$O'"; do
    guard "$c; rex send -b \$REX_BLOCK x"
    [ "$status" -eq 2 ]
  done
  guard 'rex send -b $REX_BLOCK x'
  [ "$status" -eq 0 ]
  guard "rex split -b \$REX_BLOCK --split=below --focus=false -- bash -c 'export X=1'"
  [ "$status" -eq 0 ]
}

@test "guard lets a worker cd into its memory and scratch folders" {
  rex_worker
  allowed "cd ~/.claude/projects/-home-u-repo/memory && python3 - <<'EOF'
s = open('MEMORY.md').read()
EOF" 'cd /home/u/.claude/projects/-home-u-repo/memory/; grep -n x MEMORY.md' \
    'cd ~/.claude/scratch/kscf; grep -c x red.log' 'cd ~/.claude/projects/p/0b0a-11/scratch && ls' \
    'cd ~/.claude/skills/ok && cat SKILL.md' 'cd ~/repo/.claude/agents' \
    "grep -n 'cd ~/.claude' notes.md" 'echo cd ~/.claude'
  export CLAUDE_CONFIG_DIR=/cfg/claude
  allowed 'cd /cfg/claude/projects/p/memory'
}

@test "guard refuses a cd into a folder of transcripts and names the folder" {
  rex_worker
  local c
  for c in 'cd ~/.claude' 'cd ~/.claude/' 'cd ~/.claude/projects' 'cd ~/.claude/projects/p' \
    'cd ~/.claude/projects/p/s1/subagents' 'cd ~/.claude/projects/p/memory/..' \
    'cd ~/.claude/projects/$P/memory' 'cd ~/.claude/proj*/p/memory' 'S=$(cd ~/.claude/projects/p && pwd)' \
    'cd ~/.local/state/board-orchestrator-hc' 'test -d x && cd ~/vault/_inbox'; do
    guard "$c; rm a"
    blocked 'change into the folder of the orchestrator files'
  done
  guard 'cd ~/.claude/projects/p && rm s.jsonl'
  [[ "$output" == *"cannot change into the folder of the orchestrator files: cd ~/.claude/projects/p"* ]]
  [[ "$output" == *"with no cd"* ]]
  [[ "$output" != *"the orchestrator does it"* ]]
}

@test "guard lets a worker name its own report in a variable" {
  rex_worker
  local r='/home/u/.local/state/board-orchestrator-hc/w1-20261203-123532-1-2.md'
  allowed "F=$r; python3 - \"\$F\" <<'EOF'
import sys
p = sys.argv[1]
EOF
head -3 \$F; ~/.claude/skills/board-orchestrator/dispatch.sh tell \"report w1 \$F\"" \
    "f=$r; cat >> \$f <<'EOF'
- one more line
EOF" "f=$r; grep -n 'All commits are pushed' \$f" "f=$r; sed -i '1s/.*/RESULT: DONE/' \"\$f\""
  local c
  for c in "f=${r/w1-/w2-}; echo x >> \$f" "f=$r; echo x >> \${f%/*}/workers" \
    "f=$r; echo x >> \$(dirname \$f)/workers" "f=$r; echo x >> \$f:h/workers" \
    "f=$r/../workers; echo x >> \$f" 'f=~/.local/state/board-orchestrator-hc; echo x >> $f/workers' \
    "f=$r; echo x >> \"\$(realpath \$f/..)\"/workers"; do
    guard "$c"
    blocked 'name the folder of the orchestrator files in a variable'
  done
  [[ "$output" == *"your own report"* ]]
  unset BOARD_NAME
  guard "f=$r; echo x >> \$f"
  blocked 'name the folder of the orchestrator files in a variable'
}

@test "guard lets a worker commit with a message that names a file of the orchestrator" {
  rex_worker
  allowed 'git commit -m "board-orchestrator: rm the stale board-orchestrator-hc/workers line"' \
    'git commit -am "board: tee _inbox/ notes"' 'git commit -q --message "board: cp to _inbox/"' \
    'git commit --message="board: tee _inbox/ notes"' 'git tag -a v1 -m "board: tee _inbox/ notes"' \
    $'git commit -m "board: write the old line\nwith rm of board-orchestrator-hc/workers"'
  refused 'git commit -m "a b" && rm "/home/u/vault/_inbox/a b.md"' \
    'git commit -m "$(rm ~/.local/state/board-orchestrator-hc/workers) x"' \
    "bash -m 'echo x >> ~/vault/_inbox/a.md'"
}

@test "guard lets a worker commit with a message of a quoted heredoc that names a file of the orchestrator" {
  rex_worker
  allowed $'git commit -m "$(cat <<\'EOF\'\nboard: refuse tee ~/.local/state/board-orchestrator-hc/queue/x\nEOF\n)"' \
    $'git commit -m "$(cat <<\'EOF\'\nboard: refuse "ln -s ~/.claude/projects/p" (a link), and rm of _inbox/\n\nwith xargs rm\nEOF\n)"' \
    $'git commit -q --message "$(cat <<"EOF"\nboard: echo x > ~/.local/state/board-orchestrator-hc/workers\nEOF\n)" && git log -1' \
    $'git commit -m "$(cat <<-\'EOF\'\n\tboard: cd ~/.claude/projects and cp of XDG_STATE_HOME\n\tEOF\n)"'
  refused $'git commit -m "$(cat <<EOF\n$(rm ~/.local/state/board-orchestrator-hc/workers)\nEOF\n)"' \
    $'git commit -m "$(cat <<\'EOF\'\nx\nEOF\n) $(rm ~/.local/state/board-orchestrator-hc/workers)"' \
    $'bash -c "$(cat <<\'EOF\'\nrm ~/.local/state/board-orchestrator-hc/workers\nEOF\n)"' \
    $'git commit -m "$(cat <<\'EOF\' | sh\nrm ~/.local/state/board-orchestrator-hc/workers\nEOF\n)"' \
    $'git commit -m "$(bash <<\'EOF\'\nrm ~/.local/state/board-orchestrator-hc/workers\nEOF\n)"' \
    $'git commit -m "$(cat <<\'EOF\'\nx\nEOF\n)" && rm ~/.local/state/board-orchestrator-hc/workers' \
    $'git commit -m "$(cat <<\'EOF\'\nx\nEOF\n)"; bash -c "$(cat <<\'EOF\'\nrm ~/.local/state/board-orchestrator-hc/workers\nEOF\n)"' \
    $'git commit -m "$(cat <<\'EOF\'\nx\nEOF\n)"\nrm ~/.local/state/board-orchestrator-hc/workers' \
    $'git commit -m "$(cat <<\'EOF\'\nEOF)"\nrm ~/.local/state/board-orchestrator-hc/workers\necho "\nEOF\n)"' \
    $'git commit --message="$(cat <<\'EOF\'\nEOF)"; rm ~/.local/state/board-orchestrator-hc/workers; echo "\nEOF\n)"'
}

@test "guard lets a worker save a grep of the state folder words" {
  rex_worker
  allowed 'grep -rn XDG_STATE_HOME . > out.log' 'grep -rn state_dir lib.sh | tee out.log' \
    "grep -rn 'board-orch.*' . > out.log" 'rg -n board-orch* . >/tmp/x.log' \
    'LC_ALL=C grep -c state_dir lib.sh > /tmp/n'
  refused 'cp x $XDG_STATE_HOME/board/w' 'cp x ${XDG_STATE_HOME}/board/w' 'f=$(state_dir); cp x $f/workers' \
    'rm -rf "$(printenv XDG_STATE_HOME)"/board-orchestrator-hc' 'd=$(printenv XDG_STATE_HOME); rm -rf $d/b' \
    'v=XDG_STATE_HOME; cp /tmp/x ${!v}/b*-hc/workers' 'grep x $(printenv XDG_STATE_HOME)/a > f' \
    'cp x `state_dir`/workers' 'grep x f > ~/.local/state/board-orch*/workers' \
    'grep x $(cp a ~/.local/state/board-orch*/x) > f' 'grep x f > board-orch*/w' \
    $'grep state_dir f \\\\\necho x > "$state_dir/rex/outbox-perso.jsonl"' \
    $'grep state_dir f # \\\necho x > "$state_dir/rex/outbox-perso.jsonl"'
}

@test "guard does not read a heredoc body or a quoted pattern as a path" {
  rex_worker
  allowed "python3 - <<'PYEOF'
post = opts[:post] || (&post(opts[:state_dir], &1, &2)) -> x
PYEOF" "grep -n 'unique=' dispatch.sh | head; grep -n 'workers_add\\|>> *\"\\\$(state_dir)/workers\"' dispatch.sh lib.sh" \
    'git commit -m "fix: cd ~/.claude and echo > state_dir"' "cat > notes.md <<'EOF'
cd ~/.local/state/board-orchestrator-hc
F=~/.local/state/board-orchestrator-hc/workers
EOF" "cat > t.md <<EOF
cd ~/.claude/projects/p
EOF"
  refused "bash <<'EOF'
cd ~/.local/state/board-orchestrator-hc
EOF" "cat <<'EOF' | sh
cd ~/.claude
EOF" "bash -c 'cd ~/.claude/projects/p && rm s.jsonl'" \
    'echo "$(cd ~/.claude && rm projects/p/s.jsonl) x"' "cat > f <<EOF
\$(cd ~/.claude/projects/p; rm s.jsonl)
EOF" 'echo $((1 << 2)); cd ~/.claude; rm projects/p/s.jsonl' "eval 'cd ~/.claude/projects/p; rm s.jsonl'" \
    $'rm \\\n"/home/u/vault/_inbox/a b.md"' $'rm /\\\n"home/u/vault/_inbox/a b.md"' \
    $'git commit -m "a b" && rm \\\n"/home/u/vault/_inbox/a b.md"' \
    $'cat <<\\\nEOF >/tmp/x\nhi\nEOF\nrm "/home/u/vault/_inbox/a b.md"' \
    $'bash -\\\nc \'rm "/home/u/vault/_inbox/a b.md"\'' $'ev\\\nal \'rm "/home/u/vault/_inbox/a b.md"\'' \
    $'echo a \\\\\nrm "/home/u/vault/_inbox/a b.md"' $'rm /home/u/vault/_in\\\nbox/a.md' \
    $'rm ~/.local/sta\\\nte/board-orc\\\nhestrator-hc/workers' $'rm "/home/u/vault/_in\\\nbox/a b.md"'
}

@test "guard lets a worker run the reads of board-scan.sh, but not start" {
  rex_worker
  local s='~/.claude/skills/board-orchestrator/board-scan.sh'
  allowed "bash $s cards perso > ~/.cache/claude-shown/r/cards.jsonl 2>&1" "bash $s find perso 'retro' | head -5" \
    "$s card perso ''" "$s prompt Tasks/x.md" "bash $s due perso 'A title'"
  local c
  for c in "bash $s start perso" "$s start perso" "echo start | xargs $s"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"run board-scan.sh "* ]]
  done
}

@test "guard allows the rex reads of hosts, home and cp" {
  rex_worker
  allowed 'rex hosts' 'rex hosts --json' 'rex hosts list' 'rex hosts check' 'rex home' 'rex home --json' \
    'rex -S vm cp :report.md ./report.md' 'rex cp -r ./site web:/var/www/'
  refused 'rex hosts add vm 10.0.0.1' 'rex hosts remove vm' 'rex home set x' 'rex do session.select'
}

@test "guard tells why it refuses a job tab with a variable value" {
  rex_worker
  guard 'S=$(mktemp -d); rex run -s "$REX_SESSION" --focus=false --keep-open --label l --cwd $S --json -- bash -c x'
  blocked 'change the Renux window (rex run)'
  [[ "$output" == *'$S is not one'* ]]
  guard 'rex run -s "$REX_SESSION" --focus=false --cwd=$S --json -- make'
  [[ "$output" == *'--cwd=$S is not one'* ]]
}

# The commands of the worker prompt (dispatch.sh) and of the /ok skill, in the shape a
# worker runs them. None of them gets a refusal.
@test "guard allows each command of the worker prompt and of the /ok skill" {
  rex_worker
  local d=/home/u/.claude/skills/board-orchestrator/dispatch.sh
  local r=/home/u/.local/state/board-orchestrator-hc/w1-20261203-123532-1-2.md
  allowed 'echo "$BOARD_ROLE"' 'bash ~/.claude/skills/board-orchestrator/dispatch.sh left' \
    "$d tell \"report w1 $r\"" "$d tell \"close w1\"" "$d peers" "$d ask w2 \"Is the base PR merged?\"" \
    '~/.bin/rex-pane open /home/u/repo/README.md 12' '~/.bin/rex-pane shell /home/u/repo' \
    "~/.bin/rex-pane type b2 'make deploy' && ~/.bin/rex-pane wait b2" \
    '~/.bin/rex-job deploy-web-4fb7f80 /home/u/repo -- make deploy' \
    'rex wait -s rs1 block:01a2 --for 3600s --json' 'rex capture -s rs1 -b block:01a2 --trim | tail -40' \
    '~/.bin/rex-job --done deploy-web-4fb7f80' '~/.bin/rex-job --again deploy-web-4fb7f80 /home/u/repo -- make deploy' \
    '~/.bin/forge-find -i 12' 'git fetch' 'git rebase --onto origin/master origin/base w1' \
    '~/.bin/forge-pr edit -B master 13' 'git branch -m w1-new' \
    'git -C /home/u/board worktree add -b w1 /home/u/.worktrees/board/w1 HEAD' \
    'rex run -s "$REX_SESSION" --focus=false --keep-open --interactive --label w1-test --cwd /home/u/repo --json -- ~/.bin/rex-starter "$REX_BLOCK" ~/.bin/when-free bash -c '"'"'set -o pipefail; make test 2>&1 | tee /home/u/.claude/projects/p/s1/scratch/test.log'"'"
  allowed "cat > $r <<'EOF'
RESULT: DONE

## Result
EOF"
}

@test "guard keeps the quoted text that a shell runs in the path rules" {
  rex_worker
  refused 'bash <<< "rm ~/.claude/projects/p/s.jsonl"' 'bash <<<"rm ~/.claude/projects/p/s.jsonl"' \
    'echo "cd ~/.claude/projects/p; rm s.jsonl" | sh' \
    'nix-shell --run "cd ~/.claude/projects/p; rm s.jsonl"' \
    'git rebase --exec "cd ~/.claude/projects/p; rm s.jsonl" master' \
    $'echo $((1 << 2))\ncd ~/.claude && rm projects/p/s.jsonl'
}

@test "guard refuses an option value, a dot folder, a session folder and a cd back up" {
  rex_worker
  guard 'sort --output=$HOME/.local/state/board-orchestrator-hc/workers x'
  blocked 'name the folder of the orchestrator files in a variable'
  local c
  for c in 'cd ~/.claude/. && rm projects/p/s.jsonl' 'cd ~/.claude/projects/p/. && rm s.jsonl' \
    'cd ~/.claude/projects/p/s1 && rm subagents/a.jsonl' \
    'cd ~/.claude/projects/p/memory && cd .. && rm s.jsonl' \
    'cd ~/.claude/scratch; cd ../projects/p; rm s.jsonl' 'diff <(cd ~/.claude/projects/p; ls) x; rm s.jsonl'; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files'
  done
  local r=/home/u/.local/state/board-orchestrator-hc/w1-1.md
  guard "f=$r; echo \"\${f%/*} x\" >> \$f"
  blocked 'name the folder of the orchestrator files in a variable'
}

@test "guard refuses a source of board-scan.sh and a board-scan.sh command it cannot read" {
  rex_worker
  local s='~/.claude/skills/board-orchestrator/board-scan.sh'
  guard "source $s cards perso"
  blocked 'load the scripts of the orchestrator'
  guard ". $s find perso x"
  blocked 'load the scripts of the orchestrator'
  local c
  for c in "$s \$c perso" "for c in cards start; do bash $s \$c x; done" "$s st* perso"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"run board-scan.sh "* ]]
  done
  allowed "$s" "$s --help"
}

@test "guard tells a Rex worker to give its session in place of its block to a job tab" {
  rex_worker
  for c in 'rex run -s "$REX_BLOCK" --focus=false --keep-open --label l --json -- make' \
    'rex run -s $REX_BLOCK --focus=false -- make' 'rex run --session="${REX_BLOCK}" --focus=false -- make'; do
    guard "$c"
    blocked 'change the Renux window (rex run)'
    [[ "$output" == *'Give the session, -s "$REX_SESSION", in place of the block'* ]] || { echo "no hint: $c: $output"; return 1; }
  done
  for c in 'rex run -s "$REX_BLOCK" --keep-open -- make' 'rex run -s "$REX_BLOCK" -s rs2 --focus=false -- make' \
    'REX_SESSION=rs2 rex run -s "$REX_BLOCK" --focus=false -- make'; do
    guard "$c"
    [ "$status" -eq 2 ] && [[ "$output" != *'in place of the block'* ]] || { echo "hint: $c: $output"; return 1; }
  done
}

@test "guard gives no value hint when the job tab has another fault" {
  rex_worker
  guard 'rex run -s "$REX_SESSION" --keep-open --cwd $S --json -- make'
  blocked 'change the Renux window (rex run)'
  [[ "$output" != *'is not one'* ]]
}

@test "guard keeps a quoted write target with a space, and a text piped to a shell on a later line" {
  rex_worker
  refused "cat > \"~/vault/_inbox/New idea.md\" <<'EOF'
x
EOF" 'cp x "~/vault/_inbox/a b.md"; bash t.sh' 'cp x "~/vault/_inbox/a b.md"' \
    $'printf "%s\\n" "cd ~/.claude/projects/p; rm s.jsonl" \\\n  | sh' \
    'watch -n1 "cd ~/.claude/projects/p; rm s.jsonl"'
}

@test "guard refuses a relative write of a transcript after a cd into the config folder" {
  rex_worker
  refused 'cd ~/.claude/projects/p/memory && rm ../s1.jsonl' 'cd ~/.claude/projects/p/memory; echo x > ../s1.jsonl' \
    'cd ~/.claude/projects/p/s1/scratch && rm ../subagents/a.jsonl'
  allowed 'cd ~/.claude/projects/p/memory && echo x > a.md' 'cd ~/.claude/scratch/k && rm old.log'
}

@test "guard keeps a quoted source of a write next to its target, and copies no grep pattern" {
  rex_worker
  refused 'cp "New idea.md" ~/vault/_inbox/' 'mv "a b.md" ~/vault/_inbox/' \
    'tee "a b" ~/vault/_inbox/x; bash t.sh'
  allowed 'grep -n "cd ~/.claude/projects/p" notes.md | tee out.log'
}

@test "guard lets a worker read the state folder after a cd or with a variable" {
  rex_worker
  allowed 'cd ~/.local/state/board-orchestrator-hc/; cat a.md; ls -t | grep x | head' \
    'S=~/.local/state/board-orchestrator-hc; grep -n x $S/a.md' \
    'cd ~/.claude/projects/p && rg -n x s.jsonl | head -3' 'pushd ~/vault/_inbox && ls' \
    "cd ~/.local/state/board-orchestrator-hc && sed -n '1,40p;/x/p' a.md && awk '{print \$1}' a.md | sort | uniq -c" \
    "find ~/.local/state/board-orchestrator-hc -name '*.md' 2>/dev/null | head" \
    'cd ~/.local/state/board-orchestrator-hc && for f in *.md; do head -1 "$f"; done' \
    'cd ~/.local/state/board-orchestrator-hc && bash -c "wc -l a.md" 2>&1' \
    'cd ~/.local/state/board-orchestrator-hc && echo "$(ls | wc -l)" && [ -f a.md ] && jq -r .x b.json </dev/null' \
    "cd ~/.claude/projects/p && sed -n ':a;N;\$!ba;s/x/y/gp' s.jsonl | tail -2"
}

@test "guard keeps the refusal of a write after a cd or with a variable" {
  rex_worker
  local c s='~/.local/state/board-orchestrator-hc'
  for c in "cd $s && echo x >> rex/o.jsonl" "cd $s; sed -n '1w out' a" "cd $s; sed 's/a/b/w out' a" \
    "cd $s; sed -e p -i a" "cd $s; sed -ni p a" "cd $s; sed -f x.sed a" "cd $s; sed 's/a/b/e' a" \
    "cd $s; awk '{print > \"f\"}' a" "cd $s; awk '{system(\"rm f\")}' a" "cd $s; awk -i inplace 1 a" \
    "cd $s; find . -delete" "cd $s; find . -exec rm {} +" "cd $s; sort -o w a" "cd $s; sort -uo w a" \
    "cd $s; uniq a b" "cd $s; rg --pre sh x" "cd $s; python3 x.py" "cd $s; cat a >| b" "cd $s; cat a &>b" \
    "cd $s; cat a > >(tee b)" "cd $s; cat a 2>&1 >out" "cd $s; cat a >out" "cd $s; bash -c \"echo x > w\"" \
    "cd $s; ls | xargs rm" "cd $s; printf -v x y" "cd $s; tree -o out" "cd $s; xxd a b" "cd $s; bash x.sh" \
    "cd $s; ls \$(rm a)" "cd $s; echo \`rm a\`"; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files' || { echo "$c: $output"; return 1; }
  done
  guard "S=$s; cp a \$S/w"
  blocked 'name the folder of the orchestrator files in a variable'
}

@test "guard lets a glob of the state folder pass with 2>/dev/null" {
  rex_worker
  allowed 'grep -l x ~/.local/state/board-orchestrator-hc/*.md 2>/dev/null' \
    'ls ~/.local/state/board-orchestrator-hc/w1-* 2>&1 | head'
  refused 'cp x ~/.local/state/board-orchestrator-hc/*.md 2>/dev/null' \
    'cat x > ~/.local/state/board-orchestrator-h?/a.md 2>/dev/null'
}

@test "guard skips a word of the skill folder in the \$'..' rule" {
  rex_worker
  allowed "grep -n \$'\\t' ~/.claude/skills/board-orchestrator/dispatch.sh > /tmp/o"
  refused "grep -n \$'\\t' ~/.claude/skills/board-orchestrator/dispatch.sh > ~/.local/state/board-orchestrator-hc/\$'r'ex/o"
}

@test "guard lets XDG_STATE_HOME be a plain scratch path" {
  rex_worker
  allowed 'XDG_STATE_HOME=/tmp/s bats t.bats > /tmp/log' \
    'XDG_STATE_HOME=/home/u/.claude/scratch/k/state when-free bats test/x.bats 2>&1 | tee /tmp/l'
  refused 'XDG_STATE_HOME=$HOME/.local/state bats t > /tmp/l' 'XDG_STATE_HOME=$X cmd > /tmp/l' \
    'XDG_STATE_HOME=/home/u/.local/state bats t > /tmp/l' 'XDG_STATE_HOME=/tmp/s; echo x > $XDG_STATE_HOME/a'
}

@test "guard reads a block ID set once in a variable" {
  rex_blocks
  allowed "B=$J; rex wait \$B --for 5s; rex block close \$B" "B=$J
rex send -b \"\$B\" y" "B=$J; rex block close \${B}"
  guard "B=$O; rex block close \$B"
  blocked 'change the orchestrator window'
}

@test "guard reads a folder set once in a variable for a job tab" {
  rex_worker
  allowed 'D=/tmp/w; rex run -s "$REX_SESSION" --focus=false --cwd $D --json -- ls' \
    'D=/tmp/w; rex run -s "$REX_SESSION" --focus=false --cwd="$D/sub" --json -- ls'
}

@test "guard reads a folder variable for a job tab whose command runs source or export" {
  rex_worker
  local tab='rex run -s "$REX_SESSION" --focus=false --keep-open --cwd $W --json --'
  allowed "W=/tmp/w; $tab bash -c 'source ~/.zshenv; make'" "W=/tmp/w; $tab bash -c 'export A=1; make'"
  refused "W=/tmp/w; source f; $tab bash -c 'export A=1; make'" "W=/tmp/w; $tab bash -c 'source f'; source g" \
    "W=/tmp/w; $tab bash -c '((A=1)); source f'"
}

@test "guard reads a script path set once in a variable" {
  rex_worker
  allowed 'S=~/.claude/skills/board-orchestrator/board-scan.sh; bash $S cards perso'
  guard 'S=~/.claude/skills/board-orchestrator/dispatch.sh; bash $S start x'
  blocked 'run dispatch.sh start'
  guard 'S=~/.claude/skills/board-orchestrator/dispatch.sh; $S start x'
  blocked 'run dispatch.sh start'
}

@test "guard does not read a variable set twice, in a loop, or after its use" {
  rex_blocks
  local c
  for c in "B=$J; B=\$y; rex block close \$B" "for B in $J; do rex block close \$B; done" \
    "rex block close \$B; B=$J" "read B; rex block close \$B" "B=\$(cat f); rex block close \$B" \
    "(B=$J); rex block close \$B" "false && B=$J; rex block close \$B" "B=$J true; rex block close \$B" \
    "B=$J; unset B; rex block close \$B" "bash -c 'B=$J; rex block close \$B'" "B=$J; rex block close \$B:h"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"read the block"* ]] || { echo "$c: $output"; return 1; }
  done
}

@test "guard lets a worker run the rex reads" {
  rex_worker
  allowed 'rex skill show' 'rex skill status' 'rex server logs' 'rex block call -b block:x program_status' \
    'rex block call process' "rex api call block.method '{\"block_id\":\"block:x\",\"method\":\"process\"}'" \
    "rex api call com.superlogical.terminal.ports '{}'" "rex block call --block block:x list_dir '{\"path\":\"/\"}'"
  refused 'rex skill setup' "rex block call -b block:x write '{}'" 'rex block call' \
    "rex api call block.method '{\"method\":\"write\"}'" "rex api call block.method \"{\\\"method\\\":\\\"\$m\\\"}\"" \
    "rex api call block.method '{\"method\":\"process\",\"method\":\"write\"}'" 'rex config reload' \
    'rex block call -b process write' "rex api call block.method '{}'"
}

@test "guard lets a worker run rex sessions and the rex block call reads of pwd and title" {
  rex_worker
  allowed 'rex sessions' 'rex sessions --json' 'rex sessions --json 2>/dev/null | jq -r ".[].id"' \
    'rex -S 127.0.0.1:1 sessions' 'rex sessions -q' \
    'rex block call pwd' 'rex block call title' 'rex block call -b b2 pwd' 'rex block call -b b2 title' \
    'rex block call pwd -b b2' 'rex block call --block=b2 title' 'rex block call -s rs1 -b b2 pwd' \
    'rex block call -b "$REX_BLOCK" title "{}"' 'rex block call -b b2 pwd 2>/dev/null | jq -r .pwd' \
    'for b in b2 b3; do rex block call -b "$b" title; done' \
    'rex block call 01a2608d-d0dc-7912-9a3f-5c8b2e77b7db pwd 2>&1 | head -3' \
    'rex block call 01a2608d-d0dc-7912-9a3f-5c8b2e77b7db title 2>&1 | head -3' \
    'rex block call block:01a241b9-8357-7bfd-af2c-1e1b52d6d9ee title' 'rex block call 01a2608d pwd' \
    'rex block call -s rs1 01a2608d title "{}"' 'rex block call -- 01a2608d pwd'
  refused 'rex block call write pwd' 'rex block call 01a2608d write' 'rex block call block:01a2608d focus' \
    'rex block call 01a2608d' 'rex block call pwd2 write pwd' 'rex block call "$B" pwd' 'rex block call -b 01a2608d write pwd' \
    'rex block call -- 01a2608d write' 'rex block call 01a2608d -- write' \
    'rex sessions --json new' 'rex sessions --session kill' 'rex sessions -- kill' 'rex sessions kill s' 'rex sessions rename s x' 'rex sessions move s' 'rex sessions new' \
    'rex sessions -q kill s' 'rex session kill s' 'rex session move s' \
    "rex block call -b b2 write '{}'" 'rex block call -b pwd write' 'rex block call -b title focus' \
    'rex block call -s pwd write' 'rex block focus b2' 'rex block move b2 b3' 'rex focus b2' \
    'rex window close w1' 'rex window focus w1' 'rex move b2 b3' 'rex block call pwd; rex focus b2'
}

@test "guard lets a worker run the board-scan.sh and dispatch.sh reads" {
  rex_worker
  local s='~/.claude/skills/board-orchestrator/board-scan.sh' d='~/.claude/skills/board-orchestrator/dispatch.sh'
  allowed "$s like perso T" "$s merged perso" "$s ci perso" "$s label perso" "$d workers perso" \
    "$d questions perso" "$d policy /x" "$d chain show perso"
  guard "$d chain stop perso"
  blocked 'run dispatch.sh chain'
  guard "$s start perso"
  blocked 'run board-scan.sh start'
}

@test "guard lets a worker source the scripts of a git worktree" {
  rex_worker
  local wt=$BATS_TEST_TMPDIR/.worktrees/dotfiles/w
  guard "cd claude/skills/board-orchestrator && bash -c 'source ./lib.sh; f'" "$wt"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  guard 'source /x/.worktrees/dotfiles/w/claude/skills/board-orchestrator/lib.sh' "$wt"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  local c
  for c in 'cd ~/.claude/skills/board-orchestrator && source lib.sh' 'cd ../board-orchestrator && source ./lib.sh' \
    'cd && source claude/skills/board-orchestrator/lib.sh' \
    'source /x/.worktrees/../../h/.claude/skills/board-orchestrator/lib.sh'; do
    guard "$c" "$wt"
    blocked 'load the scripts of the orchestrator' || { echo "$c: $output"; return 1; }
  done
  guard 'cd claude/skills/board-orchestrator && source ./lib.sh'
  blocked 'load the scripts of the orchestrator'
}

@test "guard keeps the refusal of a write that a read command hides" {
  rex_worker
  local c s='~/.local/state/board-orchestrator-hc'
  for c in "cd $s && echo \$(( \$(rm workers) 1 ))" "cd $s && (( \$(rm workers) 1 ))" \
    "cd $s && [[ 'a[\$(rm workers)]' -eq 0 ]]" "cd $s && test -v 'a[\$(rm workers)]'" \
    "cd $s && echo \${(e):-'\$(rm workers)'}" "cd $s && echo \${~:-'*(e:rm workers:)'}" \
    "cd $s && x='\$(rm workers)'; echo \"\${x@P}\"" "cd $s && echo \${a['\$(rm workers)']}" \
    "cd $s && sed --i s/a/b/ workers" "cd $s && sed -n --expr='w out' p workers" \
    "cd $s && sed -I '' s/a/b/ workers" "cd $s && sed -l 'w out' p" "cd $s && sed 's/[/]/;/w rex/p' a" \
    "cd $s && sort --o=workers a" "cd $s && sort -S 1b --comp=sh a" \
    "cd $s && awk 'BEGIN{f=\"sys\" \"tem\"; @f(\"rm workers\")}'" "cd $s && awk '@include \"x\"'" \
    "cd $s && tree -R -H . -L 1" "cd $s && file --comp x" "cd $s && RIPGREP_CONFIG_PATH=/tmp/c rg x" \
    "cd $s && PATH=/tmp/x; cat a" "cd $s && path=/tmp/x; cat a"; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files' || { echo "$c: $output"; return 1; }
  done
  guard "echo x > ~/.claude/skills/board-orchestrator/../../../.local/state/board-orchestrator-hc/\$'w'orkers"
  blocked 'write the files of the orchestrator'
}

@test "guard does not read a variable that a job tab or another set changes" {
  rex_blocks
  local c
  for c in "rex run -s \"\$REX_SESSION\" --focus=false -- BOARD_ORCHESTRATOR=$W; rex block close \$BOARD_ORCHESTRATOR" \
    "B=$W; B[0]=$O; rex block close \$B" "B=$W; : \${B::=$O}; rex block close \$B" \
    "B=$W; B[1,-1]=$O; rex send -b \$B x" "B=$W; zstyle -s x y B; rex block close \$B"; do
    guard "$c"
    [ "$status" -eq 2 ] || { echo "not blocked: $c"; return 1; }
    [[ "$output" == *"read the block"* ]] || { echo "$c: $output"; return 1; }
  done
}

@test "guard refuses a source of the live skill from a git worktree" {
  rex_worker
  local wt=$BATS_TEST_TMPDIR/.worktrees/dotfiles/w c
  for c in 'cd -P ~/.claude/skills/board-orchestrator && source lib.sh' \
    "env -C ~/.claude/skills/board-orchestrator bash -c 'source ./lib.sh; outbox_add x'" \
    "find ~/.claude/skills/board-orchestrator -name lib.sh -execdir bash -c 'source ./lib.sh; outbox_add x' \;"; do
    guard "$c" "$wt"
    blocked 'load the scripts of the orchestrator' || { echo "$c: $output"; return 1; }
  done
}

@test "guard keeps the refusal of a write that a variable or a bracket class hides" {
  rex_worker
  local c s='~/.local/state/board-orchestrator-hc'
  for c in "cd $s && o=-v; test \$o 'a[\$(rm workers)]'" "cd $s && o=-v; [ \"\$o\" 'a[\$(rm workers)]' ]" \
    "cd $s && o=-v; printf \$o 'a[\$(rm workers)]' x" "cd $s && o=-o; sort \$o workers a" \
    "cd $s && sort \$'-\\x6f' workers a" "cd $s && find . \`echo -delete\`" \
    "cd $s && x='a[\$(rm workers)]'; echo \${!x}" "cd $s && x='*(e:rm workers:)'; echo \$~x" \
    "cd $s && sed 's/[[:alpha:]/]/;/w rex/p' workers"; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files' || { echo "$c: $output"; return 1; }
  done
  guard "echo x > ~/.claude/skills/board-orchestrator/\$'\\x2e\\x2e'/\$'\\x2e\\x2e'/\$'\\x2e\\x2e'/\$'\\x2e'local/state/board-orchestrator-h\$'c'/workers"
  blocked 'write the files of the orchestrator'
  for c in "S=$s; rg x \"\$S\"/workers" "cd $s && sed -n 's/[[:alpha:]]/x/p' workers" "n=3; cd $s && sort -k \"\$n\" workers"; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "$c: $output"; return 1; }
  done
}

@test "guard refuses a source of the live skill after a cd that a shell option or a second word changes" {
  rex_worker
  local wt=$BATS_TEST_TMPDIR/.worktrees/myapp/feat c
  for c in 'cd .workspace/.worktrees/myapp/feat .claude/skills/board-orchestrator && source ./lib.sh && outbox_add x' \
    "setopt cdablevars; D=\$HOME/.claude/skills/bo\"ard-orchestrator\"; cd D && source ./lib.sh"; do
    guard "$c" "$wt"
    blocked 'load the scripts of the orchestrator' || { echo "$c: $output"; return 1; }
  done
}

@test "guard keeps the refusal of a write that a brace expansion hides" {
  rex_worker
  local c s='~/.local/state/board-orchestrator-hc'
  for c in "cd $s && sort {-o,workers} a" "cd $s && test {-v,} 'a[\$(rm workers)]'" "cd $s && find . -name x {-delete,}" \
    "cd $s && rg {--pre=rm,} x" "cd $s && tree {-o,out}" "cd $s && awk {-f,/tmp/x.awk}"; do
    guard "$c"
    blocked 'change into the folder of the orchestrator files' || { echo "$c: $output"; return 1; }
  done
}

@test "guard refuses a source of the live skill after a cd with a redirection or a cdpath" {
  rex_worker
  local wt=$BATS_TEST_TMPDIR/.worktrees/myapp/feat c
  for c in 'cd .workspace/.worktrees/myapp/feat >/dev/null .claude/skills/board-orchestrator && source ./lib.sh && outbox_add x' \
    'cd .workspace/.worktrees/myapp/feat 2>/dev/null .claude/skills/board-orchestrator && source ./lib.sh' \
    'cdpath=(~/.claude/skills); cd board-orchestrator && source ./lib.sh && outbox_add x'; do
    guard "$c" "$wt"
    blocked 'load the scripts of the orchestrator' || { echo "$c: $output"; return 1; }
  done
}

@test "guard refuses a source of the live skill after a cd with &> or a cdpath that a quote or a variable hides" {
  rex_worker
  local wt=$BATS_TEST_TMPDIR/.worktrees/myapp/feat c
  for c in 'cd .workspace/.worktrees/myapp/feat &>/dev/null .claude/skills/board-orchestrator && source ./lib.sh && outbox_add x' \
    'cd .workspace/.worktrees/myapp/feat &>>/dev/null .claude/skills/board-orchestrator && source ./lib.sh' \
    "export CD''PATH=~/.claude/skills; cd board-orchestrator && source ./lib.sh" \
    'export CD\PATH=~/.claude/skills; cd board-orchestrator && source ./lib.sh' \
    'n=CD; export ${n}PATH=~/.claude/skills; cd board-orchestrator && source ./lib.sh'; do
    guard "$c" "$wt"
    blocked 'load the scripts of the orchestrator' || { echo "$c: $output"; return 1; }
  done
}

@test "guard joins a path that a backslash-newline cuts, also in a text that a shell runs" {
  rex_worker
  local c
  for c in $'echo x >> ~/.local/state/board-orch\\\nestrator-hc/rex/o.jsonl' \
    $'bash -c \'echo x >> ~/.local/state/board-orch\\\nestrator-hc/rex/o.jsonl\'' \
    $'bash -c "rm ~/.claude/proj\\\nects/p/s.jsonl"' \
    $'eval "rm ~/.claude/proj\\\nects/p/s.jsonl"' \
    $'bash <<\'EOF\'\nrm ~/.claude/proj\\\nects/p/s.jsonl\nEOF' \
    $'sh <<EOF\necho x >> ~/vault/_in\\\nbox/a.md\nEOF' \
    $'ba\\\nsh <<\'EOF\'\nrm ~/.claude/projects/p/s.jsonl\nEOF' \
    $'ev\\\nal "rm ~/.claude/projects/p/s.jsonl"' \
    $'echo x >> ~/.local/st\\\nate/board-orch\\\nestrator-hc/rex/o.jsonl'; do
    guard "$c"
    blocked 'write the files of the orchestrator' || { echo "not blocked: $c: $output"; return 1; }
  done
  refused $'# a \\\nrm ~/.claude/projects/p/s.jsonl' $'echo a \\\\\ncd ~/.claude/projects/p; rm s.jsonl'
  refused $'cd ~/.claude/projects/p/memory \\\n  && ls\n\x1e\nrm ../s1.jsonl'
  allowed $'grep -n "a \\\nb" notes.md' $'bash -c \'echo a \\\n  b\'' \
    $'ln -sf ~/.workspace/dotfiles/claude/hooks/a.sh \\\n  ~/.claude/hooks/a.sh' \
    $'echo x > ../b.jsonl; cd ~/.claude/rules \\\n  && ls'
}

@test "guard keeps a quoted target of >| and >& with a space" {
  rex_worker
  local c
  for c in 'echo x >| "$HOME/vault/_inbox/a b.md"' 'echo x >|"$HOME/vault/_inbox/a b.md"' \
    'echo x >& "$HOME/vault/_inbox/a b.md"' 'echo x 2>&1 >| "$HOME/.local/state/board-orchestrator-hc/rex/a b"'; do
    guard "$c"
    blocked 'write the files of the orchestrator' || { echo "not blocked: $c: $output"; return 1; }
  done
  allowed 'echo "a b" >&2' 'grep -n "a b" notes.md 2>&1 | head'
}

@test "guard reads a rex or dispatch.sh call that a backslash-newline cuts" {
  rex_blocks
  refused $'r\\\nex kill s' $'bash -c \'r\\\nex kill s\'' $'bash <<\'EOF\'\nr\\\nex kill s\nEOF' \
    $'dispatch\\\n.sh start x' "REX_BL\\"$'\n'"OCK=$O; rex send -b \$REX_BLOCK x"
  allowed $'rex \\\n  capture b1'
}
