#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helper

setup() {
  br_setup
  export PATH="$WRAP:$FAKES:$PATH"
}

@test "sql runs psql in a read-only transaction with a timeout" {
  cd "$HOME/ws/alpha/db1"
  run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  [ "$output" = $'a,b\n1,2' ]
  grep -q 'default_transaction_read_only=on' "$FAKE_LOG"
  grep -q 'statement_timeout=30s' "$FAKE_LOG"
  grep -q -- '--csv' "$FAKE_LOG"
  grep -q -- '-c select 1' "$FAKE_LOG"
}

@test "sql reads the connection URL from the first line of the pass entry" {
  cd "$HOME/ws/alpha/db1"
  run board-ro sql db1 "select 1"
  grep -qx 'pass show alpha/db-readonly/db1' "$FAKE_LOG"
  grep -q -- '-d postgres://ro:secret@db.test/x -c' "$FAKE_LOG"
  ! grep -q 'second line' "$FAKE_LOG"
}

@test "sql reads the URL of a pass entry that writes its other lines later" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_LATE=1 run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  [ "$output" = $'a,b\n1,2' ]
}

@test "sql with an empty pass entry exits and says so" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_EMPTY=1 run board-ro sql db1 "select 1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"the pass entry of db1 is empty"* ]]
  ! grep -q '^psql' "$FAKE_LOG"
}

@test "sql refuses a database of another board" {
  cd "$HOME/ws/beta"
  run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no database db1"* ]]
  ! grep -q '^pass' "$FAKE_LOG"
}

@test "sql refuses a name that is only a prefix" {
  cd "$HOME/ws/alpha"
  run board-ro sql tok "select 1"
  [ "$status" -eq 2 ]
  ! grep -q '^pass' "$FAKE_LOG"
}

@test "sql ignores a comment line in the databases file" {
  cd "$HOME/ws/alpha"
  run board-ro sql '#' "select 1"
  [ "$status" -eq 2 ]
}

@test "sql outside a board exits 2 and says so" {
  cd "$HOME"
  run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no board"* ]]
}

@test "BOARD_RESOURCES_BOARD gives the board outside its roots" {
  cd "$HOME"
  BOARD_RESOURCES_BOARD=alpha run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == "board: alpha"* ]]
}

@test "BOARD_RESOURCES_BOARD wins over the board of the folder" {
  cd "$HOME/ws/beta"
  BOARD_RESOURCES_BOARD=alpha run board-ro list
  [[ "$output" == "board: alpha"* ]]
}

@test "an unknown BOARD_RESOURCES_BOARD or one with a slash exits 2" {
  cd "$HOME/ws/alpha"
  BOARD_RESOURCES_BOARD=gamma run board-ro list
  [ "$status" -eq 2 ]
  [[ "$output" == *"no board gamma"* ]]
  BOARD_RESOURCES_BOARD=../config/alpha run board-ro list
  [ "$status" -eq 2 ]
  [[ "$output" == *"not a board name"* ]]
}

@test "sql with a missing query exits 2" {
  cd "$HOME/ws/alpha"
  run board-ro sql db1
  [ "$status" -eq 2 ]
}

@test "a psql error keeps its exit code and does not show the URL" {
  cd "$HOME/ws/alpha"
  FAKE_PSQL_FAIL=1 run board-ro sql db1 "delete from x"
  [ "$status" -eq 1 ]
  [[ "$output" == *"read-only transaction"* ]]
  [[ "$output" != *"postgres://"* ]]
}

@test "list shows the databases and the notebooks folder, not the pass entries" {
  cd "$HOME/ws/alpha/db1"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"board: alpha"* ]]
  [[ "$output" == *"databases: db1"* ]]
  [[ "$output" == *"notebooks: $HOME/ws/alpha/notebooks"* ]]
  [[ "$output" != *"db-readonly"* ]]
}

@test "list in a git worktree outside the roots shows the board of its main repo" {
  git init -q "$HOME/ws/alpha/repo"
  git -C "$HOME/ws/alpha/repo" -c user.name=t -c user.email=t@t.test -c commit.gpgsign=false \
    commit -q --allow-empty -m first
  git -C "$HOME/ws/alpha/repo" worktree add -q -b wt "$HOME/worktrees/repo/wt"
  cd "$HOME/worktrees/repo/wt"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == "board: alpha"* ]]
}

@test "list in a board with no database says none" {
  cd "$HOME/ws/beta"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"databases: none"* ]]
}

@test "list shows the MCP servers of the board in the order of its mcp.json" {
  printf '{"mcpServers":{"zeta":{"type":"http","url":"https://z.test/mcp"},"aiven":{"type":"http","url":"https://a.test/mcp"}}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/mcp.json"
  cd "$HOME/ws/alpha"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nmcp: zeta aiven\n'* ]]
  [[ "$output" != *"z.test"* ]]
}

@test "list with an mcp.json that is not valid JSON points to board-ro check" {
  printf '{"mcpServers":' >"$BOARD_RESOURCES_HOME/alpha/mcp.json"
  cd "$HOME/ws/alpha"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"mcp: ? (mcp.json is not valid JSON: run board-ro check)"* ]]
}

@test "list in a board with no MCP server or no mcp.json says none" {
  cd "$HOME/ws/alpha"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"mcp: none"* ]]
  cd "$HOME/ws/beta"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"mcp: none"* ]]
}

@test "list shows the TzKT networks, not the pass entries" {
  cd "$HOME/ws/alpha/db1"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"tzkt: mainnet shadownet"* ]]
  [[ "$output" != *"alpha/tzkt"* ]]
}

@test "list in a board with no tzkt file says none" {
  cd "$HOME/ws/beta"
  run board-ro list
  [ "$status" -eq 0 ]
  [[ "$output" == *"tzkt: none"* ]]
}

@test "notebook makes a dated file from the template in a git repo" {
  cd "$HOME/ws/alpha/db1"
  run board-ro notebook "Count the rows!"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/ws/alpha/notebooks/$(date +%F)-count-the-rows.livemd" ]
  [ -d "$HOME/ws/alpha/notebooks/.git" ]
  grep -qx '# Count the rows!' "$output"
  grep -q 'board-ro' "$output"
}

@test "notebook does not overwrite an existing file" {
  cd "$HOME/ws/alpha"
  f=$(board-ro notebook topic)
  echo mine >"$f"
  run board-ro notebook topic
  [ "$output" = "$f" ]
  [ "$(cat "$f")" = mine ]
}

@test "notebook in a board with no notebooks folder exits 2" {
  cd "$HOME/ws/beta"
  run board-ro notebook topic
  [ "$status" -eq 2 ]
}

@test "-h or --help anywhere prints the help and exits 0" {
  cd "$HOME/ws/alpha"
  for args in -h --help 'notebook --help' 'sql db1 -h'; do
    run --separate-stderr board-ro $args
    [ "$status" -eq 0 ]
    [[ "$output" == "Read the live data of the board of the current folder"* ]]
    [[ "$output" == *"Exit 2: no board, an unknown database or a wrong use." ]]
  done
  [ -z "$(ls "$HOME/ws/alpha/notebooks" 2>/dev/null)" ]
}

@test "notebook refuses a topic that starts with a dash" {
  cd "$HOME/ws/alpha"
  run --separate-stderr board-ro notebook -x
  [ "$status" -eq 2 ]
  [[ "$stderr" == "usage: "* ]]
  [ -z "$(ls "$HOME/ws/alpha/notebooks" 2>/dev/null)" ]
}

@test "an unknown command exits 2 with the usage" {
  cd "$HOME/ws/alpha"
  run board-ro nope
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage"* ]]
}

# board_mcp JSON: the mcpServers object of the board alpha.
board_mcp() { printf '{"mcpServers":%s}\n' "$1" >"$BOARD_RESOURCES_HOME/alpha/mcp.json"; }

# mcp_list LINE...: the output of the fake "claude mcp list".
mcp_list() {
  export FAKE_MCP_LIST="$BATS_TEST_TMPDIR/mcp-list"
  printf 'Checking MCP server health…\n\n' >"$FAKE_MCP_LIST"
  printf '%s\n' "$@" >>"$FAKE_MCP_LIST"
}

HTTP_A='{"aiven":{"type":"http","url":"https://a.test/mcp"}}'

@test "check passes when each MCP server connects and each database answers" {
  cd "$HOME/ws/alpha/db1"
  board_mcp "$HTTP_A"
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ✔ Connected'
  run board-ro check
  [ "$status" -eq 0 ]
  [ "$output" = "board-ro check: all logins work (1 MCP servers, 1 databases, 1 TzKT logins)" ]
  grep -q '^curl-config .*tzkt.login.test/v1/head"' "$FAKE_LOG"
  ! grep -q 'api\.tzkt\.test' "$FAKE_LOG"
}

@test "check reports an MCP server that needs authentication" {
  cd "$HOME/ws/alpha/db1"
  board_mcp "$HTTP_A"
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ! Needs authentication'
  run board-ro check
  [ "$status" -eq 1 ]
  [ "$output" = "mcp aiven: Needs authentication. Fix: run /mcp in this pane, pick aiven, and log in." ]
}

@test "check merges the board mcp.json and the repo .mcp.json" {
  cd "$HOME/ws/alpha/db1"
  git init -q .
  mkdir sub && cd sub
  board_mcp "$HTTP_A"
  printf '{"mcpServers":{"forgejo":{"command":"forgejo-mcp"}}}\n' >"$HOME/ws/alpha/db1/.mcp.json"
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ✔ Connected' 'forgejo: forgejo-mcp - ✔ Connected'
  run board-ro check
  [ "$status" -eq 0 ]
  grep '^mcp.json ' "$FAKE_LOG" | sed 's/^mcp.json //' | jq -e '.mcpServers | keys == ["aiven","forgejo"]'
}

@test "check approves the scratch servers and runs the real claude" {
  cd "$HOME/ws/alpha/db1"
  board_mcp "$HTTP_A"
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ✔ Connected'
  run board-ro check
  [ "$status" -eq 0 ]
  [ "$(grep -A1 -x -- --settings "$FAKE_LOG" | tail -1)" = '{"enableAllProjectMcpServers":true}' ]
  grep -qx mcp "$FAKE_LOG"
  grep -qx list "$FAKE_LOG"
  ! grep -q -- '--mcp-config' "$FAKE_LOG"
}

@test "check starts the servers with no mcp-keep in front" {
  cd "$HOME/ws/alpha/db1"
  board_mcp '{"forgejo":{"command":"mcp-keep","args":["--","f"]}}'
  mcp_list 'forgejo: mcp-keep -- f - ✔ Connected'
  run board-ro check
  [ "$status" -eq 0 ]
  grep -qx 'env MCP_KEEP_DIRECT=1' "$FAKE_LOG"
}

@test "check ignores the servers of other scopes" {
  cd "$HOME/ws/alpha/db1"
  board_mcp "$HTTP_A"
  mcp_list 'superlogical: https://s.test (HTTP) - ✘ Failed to connect' \
    'aiven: https://a.test/mcp (HTTP) - ✔ Connected'
  run board-ro check
  [ "$status" -eq 0 ]
  [[ "$output" != *superlogical* ]]
}

@test "check reports a merged server that is not in the list" {
  cd "$HOME/ws/alpha/db1"
  board_mcp '{"aiven":{"type":"http","url":"https://a.test/mcp"},"forgejo":{"command":"f"}}'
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ✔ Connected'
  run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "mcp forgejo: not in the list. Fix: "* ]]
}

@test "check matches the server name exactly" {
  cd "$HOME/ws/alpha/db1"
  board_mcp '{"a.b":{"command":"x"},"axb":{"command":"y"}}'
  mcp_list 'axb: y - ✘ Failed to connect' 'a.b: x - ✔ Connected'
  run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "mcp axb: Failed to connect. Fix: "* ]]
  [[ "$output" != *"mcp a.b"* ]]
}

@test "check gives the bao hint for a failed server that reads bao" {
  cd "$HOME/ws/alpha/db1"
  board_mcp '{"forgejo":{"command":"sh","args":["-c","T=$(bao kv get -field=token x) && exec f"]}}'
  mcp_list 'forgejo: sh -c T=... - ✘ Failed to connect'
  run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "mcp forgejo: Failed to connect. Fix: "* ]]
  [[ "$output" == *"bao login"* ]]
  [[ "$output" == *"/mcp"* ]]
}

@test "check reports an MCP check that does not end" {
  cd "$HOME/ws/alpha/db1"
  board_mcp "$HTTP_A"
  mcp_list 'aiven: https://a.test/mcp (HTTP) - ✔ Connected'
  start=$SECONDS
  FAKE_CLAUDE_SLEEP=5 BOARD_CHECK_TIMEOUT=1 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "mcp: the check did not end in 1 s."* ]]
  [ $((SECONDS - start)) -lt 4 ]
}

@test "check with no MCP servers runs no claude" {
  cd "$HOME/ws/alpha/db1"
  mcp_list
  run board-ro check
  [ "$status" -eq 0 ]
  [ "$output" = "board-ro check: all logins work (0 MCP servers, 1 databases, 1 TzKT logins)" ]
  ! grep -qx mcp "$FAKE_LOG"
}

@test "check reports a database whose login fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PSQL_FAIL=1 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "db db1: ERROR:  cannot execute"* ]]
  [[ "$output" == *"alpha/db-readonly/db1"* ]]
  [[ "$output" != *"postgres://"* ]]
  grep -q -- '-c select 1' "$FAKE_LOG"
}

@test "check runs pass with no pinentry" {
  cd "$HOME/ws/alpha/db1"
  run board-ro check
  grep -qx 'PASSWORD_STORE_GPG_OPTS=--pinentry-mode error' "$FAKE_LOG"
}

@test "check reports a pass entry that fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_FAIL=1 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "db db1: gpg: decryption failed: No secret key. Fix: "* ]]
  [[ "$output" == *gpg-unlock* ]]
  [[ "$output" == *"alpha/db-readonly/db1"* ]]
  ! grep -q '^psql' "$FAKE_LOG"
}

@test "check reads the URL of a pass entry that writes its other lines later" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_LATE=1 run board-ro check
  [ "$status" -eq 0 ]
  [ "$output" = "board-ro check: all logins work (0 MCP servers, 1 databases, 1 TzKT logins)" ]
}

@test "check reports an empty pass entry" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_EMPTY=1 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "db db1: the pass entry is empty. Fix: "* ]]
  ! grep -q '^psql' "$FAKE_LOG"
}

@test "check exits 2 outside a board" {
  cd "$HOME"
  run board-ro check
  [ "$status" -eq 2 ]
}

# A database of a Nomad job: its host port changes when Nomad moves the job.
nomad_db() {
  printf 'db1 alpha/db-readonly/db1 db1-job pg\n' >"$BOARD_RESOURCES_HOME/alpha/databases"
  printf '# Nomad of the databases\naddr https://nomad.test/\nnamespace ns1\n' >"$BOARD_RESOURCES_HOME/alpha/nomad"
}

@test "sql gets the new address from Nomad when the connection fails, and runs the query again" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'a,b\n1,2'* ]]
  [[ "$output" == *"db1 moved to 10.0.0.2:6000"* ]]
  [[ "$output" != *"Connection refused"* ]]
  grep -qx 'curl .* https://nomad.test/v1/job/db1-job/allocations?namespace=ns1' "$FAKE_LOG"
  grep -qx 'curl .* https://nomad.test/v1/allocation/a2?namespace=ns1' "$FAKE_LOG"
  grep -q -- '-d postgres://ro:secret@10.0.0.2:6000/x -c select 1' "$FAKE_LOG"
}

@test "sql does not ask Nomad when the connection works" {
  nomad_db
  cd "$HOME/ws/alpha"
  run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "sql does not ask Nomad for a database line with no job" {
  printf 'addr https://nomad.test\n' >"$BOARD_RESOURCES_HOME/alpha/nomad"
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Connection refused"* ]]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "sql does not ask Nomad for an error that is not a connection error" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_FAIL=1 run board-ro sql db1 "delete from x"
  [ "$status" -eq 1 ]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "sql keeps the address from Nomad for the next query" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  : >"$FAKE_LOG"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 2"
  [ "$status" -eq 0 ]
  [ "$output" = $'a,b\n1,2' ]
  ! grep -q '^curl' "$FAKE_LOG"
  [ "$(grep -c '^psql' "$FAKE_LOG")" -eq 1 ]
  grep -q -- '-d postgres://ro:secret@10.0.0.2:6000/x -c select 2' "$FAKE_LOG"
  [ "$(cat "$HOME/.local/state/board-ro/alpha/db1.addr")" = 10.0.0.2:6000 ]
}

@test "sql keeps the psql error when Nomad gives the same address" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  : >"$FAKE_LOG"
  FAKE_PSQL_DOWN=10.0.0.2 run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Connection refused"* ]]
  grep -q '^curl' "$FAKE_LOG"
  [ "$(grep -c '^psql' "$FAKE_LOG")" -eq 1 ]
}

@test "sql keeps the psql error and tells the Nomad error when Nomad fails" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test FAKE_NOMAD_FAIL=1 run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Connection refused"* ]]
  [[ "$output" == *"Failed to connect to nomad.test"* ]]
  [[ "$output" != *"postgres://"* ]]
  [ ! -e "$HOME/.local/state/board-ro/alpha/db1.addr" ]
}

@test "sql tells a job with no port of that label" {
  nomad_db
  printf 'db1 alpha/db-readonly/db1 db1-job nope\n' >"$BOARD_RESOURCES_HOME/alpha/databases"
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no port nope"* ]]
}

@test "sql reads the Nomad address and namespace from the env when the board has no nomad file" {
  nomad_db
  rm "$BOARD_RESOURCES_HOME/alpha/nomad"
  cd "$HOME/ws/alpha"
  NOMAD_ADDR=https://env.test NOMAD_NAMESPACE=ns2 FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  grep -qx 'curl .* https://env.test/v1/job/db1-job/allocations?namespace=ns2' "$FAKE_LOG"
}

@test "sql tells how to give the Nomad address when it has none" {
  nomad_db
  rm "$BOARD_RESOURCES_HOME/alpha/nomad"
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"board-ro: Nomad: no address"* ]]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "sql sends NOMAD_TOKEN in a header, not in the arguments" {
  nomad_db
  cd "$HOME/ws/alpha"
  NOMAD_ADDR=https://nomad.test NOMAD_TOKEN=tok123 FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  grep -qx 'header X-Nomad-Token: tok123' "$FAKE_LOG"
  ! grep -q '^curl .*tok123' "$FAKE_LOG"
}

@test "sql puts the Nomad address in place of the host and port only" {
  nomad_db
  printf '%s\n' '#!/usr/bin/env bash' \
    'echo "postgresql://ro:s%40c@old.test:5432/x?sslmode=disable"' >"$BATS_TEST_TMPDIR/pass"
  chmod +x "$BATS_TEST_TMPDIR/pass"
  cd "$HOME/ws/alpha"
  PATH="$BATS_TEST_TMPDIR:$PATH" FAKE_PSQL_DOWN=old.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  grep -q -- '-d postgresql://ro:s%40c@10.0.0.2:6000/x?sslmode=disable -c' "$FAKE_LOG"
}

@test "check gets the new address from Nomad when the connection fails" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro check
  [ "$status" -eq 0 ]
  [ "$output" = "board-ro check: all logins work (0 MCP servers, 1 databases, 1 TzKT logins)" ]
  [ "$(cat "$HOME/.local/state/board-ro/alpha/db1.addr")" = 10.0.0.2:6000 ]
}

@test "check reports the connection error when Nomad fails" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test FAKE_NOMAD_FAIL=1 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "db db1: psql: error: connection to server"* ]]
}

@test "sql reads a nomad file with no newline at the end" {
  nomad_db
  printf 'addr https://nomad.test' >"$BOARD_RESOURCES_HOME/alpha/nomad"
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  grep -qx 'curl .* https://nomad.test/v1/job/db1-job/allocations?namespace=default' "$FAKE_LOG"
}

@test "sql gets a newer address from Nomad when the kept address fails" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  : >"$FAKE_LOG"
  FAKE_PSQL_DOWN=10.0.0.2 FAKE_NOMAD_AT=10.0.0.3:7000 run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  grep -q -- '-d postgres://ro:secret@10.0.0.3:7000/x -c' "$FAKE_LOG"
  [ "$(cat "$HOME/.local/state/board-ro/alpha/db1.addr")" = 10.0.0.3:7000 ]
}

@test "sql sends NOMAD_TOKEN only to the address of NOMAD_ADDR" {
  nomad_db
  cd "$HOME/ws/alpha"
  NOMAD_ADDR=https://other.test NOMAD_TOKEN=tok123 FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  ! grep -q 'tok123' "$FAKE_LOG"
}

@test "sql gives a time limit to the Nomad read" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  grep -qx 'curl .*-m 10 .*' "$FAKE_LOG"
}

@test "sql tells that a pass entry with no postgres URL has no Nomad fallback" {
  nomad_db
  printf '%s\n' '#!/usr/bin/env bash' 'echo "host=db.test dbname=x"' >"$BATS_TEST_TMPDIR/pass"
  chmod +x "$BATS_TEST_TMPDIR/pass"
  cd "$HOME/ws/alpha"
  PATH="$BATS_TEST_TMPDIR:$PATH" FAKE_PSQL_FAIL=1 run board-ro sql db1 "select 1"
  [[ "$output" == *"not a postgres:// URL"* ]]
}

@test "check gives the Nomad cause and fix when Nomad gives no new address" {
  nomad_db
  printf 'db1 alpha/db-readonly/db1 db1-job nope\n' >"$BOARD_RESOURCES_HOME/alpha/databases"
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == "db db1: psql: error: connection to server"* ]]
  [[ "$output" == *"Nomad: the job db1-job has no port nope"* ]]
  [[ "$output" == *"Fix: check the Nomad job db1-job and the board file nomad"* ]]
  [[ "$output" != *"renew the read-only login"* ]]
}

@test "check gives the Nomad read a shorter time limit" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_PSQL_DOWN=db.test run board-ro check
  grep -qx 'curl .*-m 5 .*' "$FAKE_LOG"
}

@test "sql with NOMAD_TOKEN and no NOMAD_ADDR reads the board Nomad with no token" {
  nomad_db
  cd "$HOME/ws/alpha"
  NOMAD_TOKEN=tok123 FAKE_PSQL_DOWN=db.test run board-ro sql db1 "select 1"
  [ "$status" -eq 0 ]
  ! grep -q 'tok123' "$FAKE_LOG"
}

@test "tzkt GETs the path on the first source and prints the body" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [ "$output" = '{"host":"tzkt.login.test","path":"/v1/head"}' ]
  grep -qF 'tzkt.login.test/v1/head"' "$FAKE_LOG"
}

@test "tzkt sends the login on stdin, not in the arguments" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet /v1/head
  line=$(grep '^curl ' "$FAKE_LOG")
  [[ "$line" == *" -K -"* ]]
  [[ "$line" == *"--proto =https"* ]]
  [[ "$line" == *"--globoff"* ]]
  [[ "$line" == *"-m 30"* ]]
  [[ "$line" != *"u:p"* ]]
  [[ "$line" != *" -L"* ]]
  [[ "$line" != *" -X"* ]]
  [[ "$line" != *" -d"* ]]
  grep -q '^curl-config .*u:p%40ss@tzkt.login.test/v1/head' "$FAKE_LOG"
}

@test "tzkt runs pass with no pinentry" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet /v1/head
  grep -qx 'pass show alpha/tzkt/mainnet' "$FAKE_LOG"
  grep -qx 'PASSWORD_STORE_GPG_OPTS=--pinentry-mode error' "$FAKE_LOG"
}

@test "tzkt goes to the next source on a skip status and tells it" {
  cd "$HOME/ws/alpha/db1"
  for code in 401 403 429 500 503; do
    FAKE_TZKT_STATUS="tzkt.login.test=$code" run board-ro tzkt mainnet /v1/head
    [ "$status" -eq 0 ]
    [[ "$output" == *"board-ro: tzkt mainnet alpha/tzkt/mainnet: HTTP $code, next source"* ]]
    [[ "$output" == *'{"host":"api.tzkt.test","path":"/v1/head"}' ]]
    [[ "$output" != *"u:p"* ]]
  done
}

@test "tzkt prints only the body of the source that answers" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_STATUS=tzkt.login.test=403 run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" != *'"error"'* ]]
}

@test "tzkt goes to the next source when the connection fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_DOWN=tzkt.login.test run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" == *"alpha/tzkt/mainnet: curl: (7)"* ]]
  [[ "$output" == *'{"host":"api.tzkt.test","path":"/v1/head"}' ]]
}

@test "tzkt goes to the next source when the pass entry fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_FAIL=1 run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" == *"alpha/tzkt/mainnet: gpg: decryption failed"* ]]
  [[ "$output" == *'{"host":"api.tzkt.test","path":"/v1/head"}' ]]
}

@test "tzkt reads the URL of a pass entry that writes its other lines later" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_LATE=1 run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [ "$output" = '{"host":"tzkt.login.test","path":"/v1/head"}' ]
}

@test "tzkt skips an empty pass entry" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_EMPTY=1 run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" == *"alpha/tzkt/mainnet: the pass entry is empty, next source"* ]]
  [[ "$output" == *'{"host":"api.tzkt.test","path":"/v1/head"}' ]]
}

@test "tzkt skips a pass entry that is not an https URL" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_ENTRY=http://u:p@x.test run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" == *"the pass entry is not an https URL"* ]]
  [[ "$output" != *"x.test"* ]]
  ! grep -q 'x\.test' "$FAKE_LOG"
}

@test "tzkt escapes a quote and a backslash in the login" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_ENTRY='https://u:p"q\r@tzkt.login.test' run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  grep -qF 'url = "https://u:p\"q\\r@tzkt.login.test/v1/head"' "$FAKE_LOG"
}

@test "tzkt stops on HTTP 404 and prints the body on stderr" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_STATUS=tzkt.login.test=404 run board-ro tzkt mainnet /v1/nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"HTTP 404"* ]]
  [[ "$output" == *'{"error":404}'* ]]
  [ "$(grep -c '^curl-config' "$FAKE_LOG")" -eq 1 ]
}

@test "tzkt exits 1 when each source fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_STATUS="tzkt.login.test=503 api.tzkt.test=503" run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 1 ]
  [[ "$output" == *"board-ro: tzkt mainnet: each source failed"* ]]
}

@test "tzkt uses only the sources of the network" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt shadownet /v1/head
  [ "$status" -eq 0 ]
  [ "$output" = '{"host":"api.shadownet.tzkt.test","path":"/v1/head"}' ]
  ! grep -q '^pass show' "$FAKE_LOG"
}

@test "tzkt gives curl the time limit of TZKT_TIMEOUT" {
  cd "$HOME/ws/alpha/db1"
  TZKT_TIMEOUT=5 run board-ro tzkt mainnet /v1/head
  grep -q '^curl .*-m 5 ' "$FAKE_LOG"
}

@test "tzkt refuses a path with no leading slash" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet @evil.test/x
  [ "$status" -eq 2 ]
  [[ "$output" == *"the path does not start with /: @evil.test/x"* ]]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "tzkt refuses a path with a space" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet '/v1/x y'
  [ "$status" -eq 2 ]
  [[ "$output" == *"the path holds a space or a control character"* ]]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "tzkt refuses a path with a control character" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet $'/v1/x\001'
  [ "$status" -eq 2 ]
  [[ "$output" == *"the path holds a space or a control character"* ]]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "tzkt goes to the next source after a line with no source" {
  printf 'mainnet\nmainnet https://api.tzkt.test\n' >"$BOARD_RESOURCES_HOME/alpha/tzkt"
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 0 ]
  [[ "$output" == *"board-ro: tzkt mainnet: a line has no source, next source"* ]]
  [[ "$output" == *'{"host":"api.tzkt.test","path":"/v1/head"}' ]]
  ! grep -q '^pass' "$FAKE_LOG"
}

@test "tzkt with an unknown network exits 2" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt ghostnet /v1/head
  [ "$status" -eq 2 ]
  [[ "$output" == *"no TzKT network ghostnet in the board alpha"* ]]
}

@test "tzkt in a board with no tzkt file exits 2" {
  cd "$HOME/ws/beta"
  run board-ro tzkt mainnet /v1/head
  [ "$status" -eq 2 ]
  [[ "$output" == *"the board beta has no tzkt file"* ]]
}

@test "tzkt with a missing path exits 2" {
  cd "$HOME/ws/alpha/db1"
  run board-ro tzkt mainnet
  [ "$status" -eq 2 ]
  [[ "$output" == *"board-ro tzkt NETWORK PATH"* ]]
}

@test "check reports a TzKT login that gets HTTP 401" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_STATUS=tzkt.login.test=401 run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == *"tzkt mainnet alpha/tzkt/mainnet: HTTP 401. Fix: renew the login in the pass entry alpha/tzkt/mainnet."* ]]
  [[ "$output" != *"u:p"* ]]
}

@test "check reports a TzKT pass entry that fails" {
  cd "$HOME/ws/alpha/db1"
  FAKE_PASS_FAIL=1 run board-ro check
  [ "$status" -eq 1 ]
  line=$(printf '%s\n' "$output" | grep '^tzkt ')
  [[ "$line" == "tzkt mainnet alpha/tzkt/mainnet: gpg: decryption failed"* ]]
  [[ "$line" == *"gpg-unlock"* ]]
}

@test "check reports a TzKT host that does not answer" {
  cd "$HOME/ws/alpha/db1"
  FAKE_TZKT_DOWN=tzkt.login.test run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == *"tzkt mainnet alpha/tzkt/mainnet: curl: (7) "*"Fix: check the host in the pass entry alpha/tzkt/mainnet."* ]]
}

@test "check gives the TzKT read a time limit of 10 s" {
  cd "$HOME/ws/alpha/db1"
  run board-ro check
  grep -q '^curl .*-m 10 .*-K -' "$FAKE_LOG"
}

@test "check reports a TzKT line with no source" {
  printf 'mainnet\nmainnet alpha/tzkt/mainnet\n' >"$BOARD_RESOURCES_HOME/alpha/tzkt"
  cd "$HOME/ws/alpha/db1"
  run board-ro check
  [ "$status" -eq 1 ]
  [[ "$output" == *"tzkt mainnet: a line has no source. Fix: add a source to the line mainnet of the board file tzkt."* ]]
  [[ "$output" != *"pass entry ."* ]]
}

@test "check reads the TzKT pass sources at the same time and reports them in file order" {
  printf 'mainnet alpha/tzkt/one\nmainnet alpha/tzkt/two\nshadownet alpha/tzkt/three\n' \
    >"$BOARD_RESOURCES_HOME/alpha/tzkt"
  cd "$HOME/ws/alpha/db1"
  SECONDS=0
  FAKE_TZKT_SLEEP=2 FAKE_TZKT_STATUS=tzkt.login.test=401 run board-ro check
  [ "$SECONDS" -lt 5 ]
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$output" | grep '^tzkt ' | cut -d: -f1)" = $'tzkt mainnet alpha/tzkt/one\ntzkt mainnet alpha/tzkt/two\ntzkt shadownet alpha/tzkt/three' ]
}

@test "nomad GETs the path on the Nomad of the board and prints the JSON" {
  nomad_db
  cd "$HOME/ws/alpha"
  run board-ro nomad /v1/job/web
  [ "$status" -eq 0 ]
  [ "$output" = '{"ID":"/v1/job/web"}' ]
  grep -qx 'curl -fsS -m 10 https://nomad.test/v1/job/web?namespace=ns1' "$FAKE_LOG"
}

@test "nomad reads the jobs, allocations, deployments, evaluations and services" {
  nomad_db
  cd "$HOME/ws/alpha"
  local p
  for p in /v1/jobs /v1/job/web/allocations /v1/job/web/deployment /v1/job/web/deployments \
    /v1/job/web/evaluations /v1/job/web/summary /v1/job/web/versions /v1/allocations \
    /v1/allocation/a2 /v1/deployments /v1/deployment/d-1 /v1/evaluations /v1/evaluation/e.1 \
    /v1/services /v1/service/web-http; do
    run board-ro nomad "$p"
    [ "$status" -ne 2 ] || { echo "refused: $p"; return 1; }
    grep -qF "https://nomad.test$p?namespace=ns1" "$FAKE_LOG" || { echo "not read: $p"; return 1; }
  done
}

@test "nomad refuses the variables, ACL, client, operator and agent paths, and a path that can change" {
  nomad_db
  cd "$HOME/ws/alpha"
  local p
  for p in /v1/vars /v1/var/web/db/postgres /v1/acl/tokens /v1/client/fs/logs/a2 \
    /v1/operator/raft/configuration /v1/agent/self /v1/job/web/../../var/x /v1/job/.. \
    /v1/job/%2e%2e/x /v1/job/web?prefix=x /v1/job/web/ /v1/job//web v1/job/web \
    '/v1/job/we b' /v1/job/web/scale /v1/job/web/plan; do
    run board-ro nomad "$p"
    [ "$status" -eq 2 ] || { echo "not refused: $p"; return 1; }
    [[ "$output" == *"board-ro: the path is not a read of"* ]] || { echo "no reason: $p"; return 1; }
  done
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "nomad sends NOMAD_TOKEN in a header, only to NOMAD_ADDR" {
  nomad_db
  cd "$HOME/ws/alpha"
  NOMAD_ADDR=https://nomad.test NOMAD_TOKEN=tok123 run board-ro nomad /v1/job/web
  [ "$status" -eq 0 ]
  grep -qx 'header X-Nomad-Token: tok123' "$FAKE_LOG"
  ! grep -q '^curl .*tok123' "$FAKE_LOG"
  : >"$FAKE_LOG"
  NOMAD_ADDR=https://other.test NOMAD_TOKEN=tok123 run board-ro nomad /v1/job/web
  ! grep -q 'tok123' "$FAKE_LOG"
}

@test "nomad exits 1 and tells the error when the read fails" {
  nomad_db
  cd "$HOME/ws/alpha"
  FAKE_NOMAD_FAIL=1 run board-ro nomad /v1/job/web
  [ "$status" -eq 1 ]
  [[ "$output" == *"Failed to connect to nomad.test"* ]]
}

@test "nomad with no Nomad address tells the fix" {
  cd "$HOME/ws/alpha"
  run board-ro nomad /v1/jobs
  [ "$status" -eq 1 ]
  [[ "$output" == *'no address: add a line "addr URL"'* ]]
}

@test "nomad outside a board exits 2" {
  cd "$HOME"
  run board-ro nomad /v1/jobs
  [ "$status" -eq 2 ]
  [[ "$output" == *"no board holds"* ]]
}

@test "nomad refuses an ID with a letter outside ASCII in a UTF-8 locale" {
  nomad_db
  cd "$HOME/ws/alpha"
  loc=$(locale -a 2>/dev/null | grep -iE '^(en_US|fr_FR)\.utf-?8$' | head -n 1) || true
  [ -n "$loc" ] || skip "no UTF-8 locale"
  LC_ALL=$loc run board-ro nomad /v1/job/wéb
  [ "$status" -eq 2 ]
  ! grep -q '^curl' "$FAKE_LOG"
}

@test "list shows the Nomad address of the board, or none" {
  cd "$HOME/ws/alpha"
  run env -u NOMAD_ADDR board-ro list
  [[ "$output" == *$'\nnomad: none'* ]]
  nomad_db
  run board-ro list
  [[ "$output" == *$'\nnomad: https://nomad.test/'* ]]
}
