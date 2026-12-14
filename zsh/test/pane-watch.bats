#!/usr/bin/env bats
# Tests of the pane watch hook. PANE_WATCH_TTY sends the report to a file in place of the
# terminal, so that no test writes to the real pane.
# Run: ASDF_BATS_VERSION=1.8.2 bats zsh/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  HOOK="$BATS_TEST_DIRNAME/../pane-watch.zsh"
  export OUT="$BATS_TEST_TMPDIR/tty"
  export REX_BLOCK=block:t1 XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" PANE_WATCH_TTY="$OUT"
  export FLAG="$XDG_STATE_HOME/renux/watch/$REX_BLOCK"
  mkdir -p "${FLAG%/*}"
}

# shell SCRIPT: run SCRIPT in a zsh that sourced the hook.
shell() {
  zsh -f -c "source ${HOOK@Q}; $1"
}

# msg_of FILE: the decoded msg of the report in FILE.
msg_of() {
  sed -n 's/.*:msg=\([A-Za-z0-9+\/=]*\).*/\1/p' "$1" | base64 -d
}

@test "exit 0 with a flag reports done and removes the flag" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "./deploy.sh prod"; (exit 0); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ "$(head -c 9 "$OUT" | od -An -c | tr -d ' ')" = '033]7501;id' ]
  grep -qF ']7501;id=watch:state=done:app=deploy.sh:msg=' "$OUT"
  [ "$(tail -c 2 "$OUT" | od -An -c | tr -d ' ')" = '033\' ]
  [ "$(msg_of "$OUT")" = "./deploy.sh prod · exit 0" ]
  [ ! -e "$FLAG" ]
}

@test "exit 1 reports error" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "make deploy"; (exit 1); _pane_watch_precmd'
  grep -qF ']7501;id=watch:state=error:app=make:msg=' "$OUT"
  [ "$(msg_of "$OUT")" = "make deploy · exit 1" ]
}

@test "ctrl+c exit 130 reports error with exit 130" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "sleep 100"; (exit 130); _pane_watch_precmd'
  grep -qF 'state=error' "$OUT"
  [ "$(msg_of "$OUT")" = "sleep 100 · exit 130" ]
}

@test "no flag reports nothing" {
  run shell '_pane_watch_preexec "./deploy.sh"; (exit 0); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ ! -s "$OUT" ]
}

@test "no REX_BLOCK reports nothing, also with a flag" {
  touch "$FLAG"
  REX_BLOCK="" run shell '_pane_watch_preexec "./deploy.sh"; (exit 0); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ ! -s "$OUT" ]
}

@test "Enter on an empty line reports nothing and keeps the flag" {
  touch "$FLAG"
  run shell '(exit 1); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ ! -s "$OUT" ]
  [ -e "$FLAG" ]
}

@test "a command after an empty Enter still reports" {
  run shell '_pane_watch_preexec ls; (exit 0); _pane_watch_precmd; touch $FLAG; (exit 0); _pane_watch_precmd; _pane_watch_preexec false; (exit 1); _pane_watch_precmd'
  [ "$(grep -o 'state=[a-z]*' "$OUT" | tr '\n' ' ')" = "state=working state=error " ]
  [ "$(msg_of "$OUT")" = "false · exit 1" ]
}

@test "the next command clears the record" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "./deploy.sh"; (exit 0); _pane_watch_precmd; : >$OUT; _pane_watch_preexec ls; _pane_watch_precmd; _pane_watch_preexec pwd'
  [ "$(cat "$OUT")" = $'\e]7501;id=watch:state=clear\e\\' ]
}

@test "a watched command reports working when it starts, and keeps the flag" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "make deploy"'
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT")" = $'\e]7501;id=watch:state=working:app=make\e\\' ]
  [ -e "$FLAG" ]
}

@test "a watched next command reports working in place of the clear" {
  touch "$FLAG"
  run shell '_pane_watch_preexec ls; (exit 0); _pane_watch_precmd; touch $FLAG; : >$OUT; _pane_watch_preexec pwd'
  [ "$(cat "$OUT")" = $'\e]7501;id=watch:state=working:app=pwd\e\\' ]
}

@test "a watch stopped while its command runs clears the record at the end" {
  touch "$FLAG"
  run shell '_pane_watch_preexec make; rm $FLAG; : >$OUT; (exit 0); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT")" = $'\e]7501;id=watch:state=clear\e\\' ]
  # The next command has no record to clear.
  run shell '_pane_watch_preexec make; rm $FLAG; (exit 0); _pane_watch_precmd; : >$OUT; _pane_watch_preexec ls; (exit 0); _pane_watch_precmd'
  [ ! -s "$OUT" ]
}

@test "a command line with a newline and a quote gives one base64 msg" {
  touch "$FLAG"
  CMDLINE="echo \"it's\""$'\n'$(printf 'x%.0s' {1..100}) run shell '_pane_watch_preexec "$CMDLINE"; (exit 0); _pane_watch_precmd'
  msg=$(msg_of "$OUT")
  [ "$(printf %s "$msg" | wc -l)" -eq 0 ]
  [[ "$msg" == "echo \"it's\" xxx"*" · exit 0" ]]
  [ "${#msg}" -le $((80 + 9)) ]
}

@test "the app drops the chars outside the allowed set" {
  touch "$FLAG"
  run shell '_pane_watch_preexec "(cd /tmp && make)"; (exit 0); _pane_watch_precmd'
  grep -qF ']7501;id=watch:state=done:app=cd:msg=' "$OUT"
}

@test "a command of one word gives the full word as the app" {
  touch "$FLAG"
  run shell '_pane_watch_preexec ls; (exit 0); _pane_watch_precmd'
  grep -qF ']7501;id=watch:state=done:app=ls:msg=' "$OUT"
}

@test "the app ignores the GLOB_SUBST and KSH_ARRAYS options of the shell" {
  touch "$FLAG"
  run shell 'setopt globsubst ksharrays; _pane_watch_preexec "rm foo*bar"; (exit 0); _pane_watch_precmd'
  grep -qF ']7501;id=watch:state=working:app=rm' "$OUT"
  grep -qF ']7501;id=watch:state=done:app=rm:msg=' "$OUT"
}

@test "the precmd hook runs first so it reads the real exit code" {
  run zsh -f -c "precmd_functions=(other); other() { true; }; source ${HOOK@Q}; print -r -- \${precmd_functions[1]}"
  [ "$output" = _pane_watch_precmd ]
}

@test "a watch that starts while the command runs reports its end" {
  run shell '_pane_watch_preexec "sleep 5"; touch $FLAG; (exit 0); _pane_watch_precmd'
  grep -qF ']7501;id=watch:state=done:app=sleep:msg=' "$OUT"
  [ ! -e "$FLAG" ]
}

@test "the flag goes after the record, so rex-pane wait finds the record" {
  touch "$FLAG"
  run shell 'rm() { [[ -s $OUT ]] && : >"$OUT.before-rm"; command rm "$@"; }
    _pane_watch_preexec "make"; : >"$OUT"; (exit 0); _pane_watch_precmd'
  [ "$status" -eq 0 ]
  [ -e "$OUT.before-rm" ]
  [ ! -e "$FLAG" ]
}

@test "the hook loads under NO_UNSET when no precmd hook is set" {
  run zsh -f -c "setopt nounset; source ${HOOK@Q}; print -r -- \${precmd_functions[1]}"
  [ "$status" -eq 0 ]
  [ "$output" = _pane_watch_precmd ]
}
