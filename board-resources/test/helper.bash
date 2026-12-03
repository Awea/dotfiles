# shellcheck shell=bash
# Common setup for the board-resources tests.

# shellcheck disable=SC2034 # Used by the test files.
BR_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
WRAP="$BR_DIR/bin"
FAKES="$BATS_TEST_DIRNAME/fakes"
# The real jq, found before a test sets a fake HOME: there an asdf jq shim finds no tool
# version (exit 126), and a login zsh, as in a Rex tab, puts the shims before /usr/bin.
REAL_JQ=$(asdf which jq 2>/dev/null || command -v jq)

# shellcheck disable=SC2088 # The configs hold a literal ~.
br_setup() {
  # On macOS, TMPDIR is under /var, a link to /private/var: use the real path.
  BATS_TEST_TMPDIR="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  mkdir -p "$BATS_TEST_TMPDIR/real-bin"
  ln -sf "$REAL_JQ" "$BATS_TEST_TMPDIR/real-bin/jq"
  export PATH="$BATS_TEST_TMPDIR/real-bin:$PATH"
  export HOME="$BATS_TEST_TMPDIR/home"
  export BOARD_RESOURCES_HOME="$BATS_TEST_TMPDIR/config"
  export FAKE_LOG="$BATS_TEST_TMPDIR/calls.log"
  mkdir -p "$HOME/ws/alpha/db1" "$HOME/ws/beta" "$BOARD_RESOURCES_HOME/alpha" "$BOARD_RESOURCES_HOME/beta"
  : >"$FAKE_LOG"
  unset BOARD_RESOURCES_OFF BOARD_RESOURCES_BOARD FAKE_PSQL_FAIL FAKE_PASS_FAIL FAKE_MCP_LIST FAKE_CLAUDE_SLEEP BOARD_CHECK_TIMEOUT
  unset FAKE_PSQL_DOWN FAKE_NOMAD_FAIL FAKE_NOMAD_AT NOMAD_ADDR NOMAD_NAMESPACE NOMAD_TOKEN XDG_STATE_HOME MCP_KEEP_DIRECT
  unset FAKE_TZKT_DOWN FAKE_TZKT_STATUS FAKE_TZKT_ENTRY FAKE_TZKT_SLEEP TZKT_TIMEOUT
  printf '~/ws/alpha\n' >"$BOARD_RESOURCES_HOME/alpha/roots"
  printf '# name pass-entry\ndb1 alpha/db-readonly/db1\n' >"$BOARD_RESOURCES_HOME/alpha/databases"
  printf '~/ws/alpha/notebooks\n' >"$BOARD_RESOURCES_HOME/alpha/notebooks"
  printf '{"mcpServers":{}}\n' >"$BOARD_RESOURCES_HOME/alpha/mcp.json"
  printf '# network source\nmainnet alpha/tzkt/mainnet\n\nmainnet https://api.tzkt.test\nshadownet https://api.shadownet.tzkt.test\n' \
    >"$BOARD_RESOURCES_HOME/alpha/tzkt"
  printf '{"permissions":{"allow":["Bash(board-ro *)"]}}\n' >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  printf '~/ws/beta\n~/ws/beta-*\n' >"$BOARD_RESOURCES_HOME/beta/roots"
  printf '{"permissions":{"deny":["Bash(board-ro *)"]}}\n' >"$BOARD_RESOURCES_HOME/beta/settings.json"
}

setup() { br_setup; }
