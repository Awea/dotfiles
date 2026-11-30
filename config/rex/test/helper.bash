# shellcheck shell=bash
# The tests of config/rex/bin reuse the helper and the fakes of the board orchestrator.
FAKES="$(cd "$BATS_TEST_DIRNAME/../../../claude/skills/board-orchestrator/test" && pwd)"
# shellcheck source=SCRIPTDIR/../../../claude/skills/board-orchestrator/test/helper.bash
source "$FAKES/helper.bash"
# shellcheck disable=SC2034 # Used by the test files.
BIN="$BATS_TEST_DIRNAME/../bin"
# The helper above finds the skill folder from the test folder: point it at the skill.
# shellcheck disable=SC2034 # Used by fake_block.
SKILL_DIR="$(cd "$FAKES/.." && pwd)"

# fake_rex BLOCKS: a rex in ~/.local/bin that logs its arguments to FAKE_LOG and gives the
# JSON BLOCKS to session.list_blocks. The scripts put ~/.local/bin first in PATH.
fake_rex() {
  mkdir -p "$HOME/.local/bin"
  printf '%s\n' "$1" >"$FAKE_DIR/blocks.json"
  cat >"$HOME/.local/bin/rex" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG"
case "$*" in *session.list_blocks*) cat "$FAKE_DIR/blocks.json" ;; *) echo '{}' ;; esac
SH
  chmod +x "$HOME/.local/bin/rex"
}
