#!/usr/bin/env bats
# Tests of rex-summary. REX_SUMMARY_TTY sends the report to a file in place of the terminal,
# so that no test writes to the real pane.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  RS="$BATS_TEST_DIRNAME/../rex-summary"
  OUT="$BATS_TEST_TMPDIR/tty"
  : >"$OUT"
  export REX_BLOCK=block:fake REX_SUMMARY_TTY="$OUT"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  SAVED="$XDG_STATE_HOME/claude-turn/fake.summary"
}

# msg_of FILE: the decoded msg of the report in FILE.
msg_of() {
  sed -n 's/.*:msg=\([A-Za-z0-9+\/=]*\).*/\1/p' "$1" | base64 -d
}

@test "writes an OSC 7501 summary record" {
  run "$RS" "Patches the Renux sidebar"
  [ "$status" -eq 0 ]
  [ "$(head -c 9 "$OUT" | od -An -c | tr -d ' ')" = '033]7501;id' ]
  grep -qF ';id=summary:state=working:msg=' "$OUT"
  [ "$(tail -c 2 "$OUT" | od -An -c | tr -d ' ')" = '033\' ]
  [ "$(msg_of "$OUT")" = "Patches the Renux sidebar" ]
}

@test "keeps UTF-8 and joins the words" {
  run "$RS" Répare la "barre ✅"
  [ "$status" -eq 0 ]
  [ "$(msg_of "$OUT")" = "Répare la barre ✅" ]
}

@test "removes control characters" {
  run "$RS" "$(printf 'one\ttwo\nthree')"
  [ "$status" -eq 0 ]
  [ "$(msg_of "$OUT")" = "onetwothree" ]
}

@test "does nothing outside Rex" {
  unset REX_BLOCK
  run "$RS" "Patches the Renux sidebar"
  [ "$status" -eq 0 ]
  [ ! -s "$OUT" ]
  [ ! -e "$SAVED" ]
}

@test "keeps the sentence for the turn hook" {
  run "$RS" "Patches the sidebar"
  [ "$status" -eq 0 ]
  [ "$(base64 -d <"$SAVED")" = "Patches the sidebar" ]
}

@test "a new sentence replaces the kept one" {
  "$RS" "First sentence"
  run "$RS" "Second sentence"
  [ "$status" -eq 0 ]
  [ "$(base64 -d <"$SAVED")" = "Second sentence" ]
}

@test "a state folder that cannot be written does not fail the report" {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/ro"
  mkdir -p "$XDG_STATE_HOME" && chmod 500 "$XDG_STATE_HOME"
  run "$RS" "Patches the sidebar"
  chmod 700 "$XDG_STATE_HOME"
  [ "$status" -eq 0 ]
  [ "$(msg_of "$OUT")" = "Patches the sidebar" ]
}


@test "an empty sentence is a usage error" {
  run "$RS" ""
  [ "$status" -eq 2 ]
  [ ! -s "$OUT" ]
}

@test "a sentence over 2048 bytes is cut on a character" {
  long=$(printf 'é%.0s' $(seq 1 1500))
  run "$RS" "$long"
  [ "$status" -eq 0 ]
  m=$(msg_of "$OUT")
  [ "$(printf %s "$m" | wc -c)" -le 2048 ]
  printf %s "$m" | iconv -f UTF-8 -t UTF-8 >/dev/null
}

@test "a sentence of 100 KB is cut, not a failure" {
  long=$(printf 'abcdefghij%.0s' $(seq 1 10000))
  run "$RS" "$long"
  [ "$status" -eq 0 ]
  [ "$(msg_of "$OUT")" = "${long:0:2048}" ]
}

@test "no terminal is an error" {
  unset REX_SUMMARY_TTY
  export REX_SUMMARY_PID=1
  run "$RS" "Patches the Renux sidebar"
  [ "$status" -eq 1 ]
}
