# Pane watch: report the end of a watched command of a Rex pane.
#
# The eye in the title of a Renux pane makes the flag file
# ${XDG_STATE_HOME:-~/.local/state}/renux/watch/$REX_BLOCK (watch-pane patch of renux/patches).
# When a command ends and that file exists, precmd writes the OSC 7501 record "watch" to the
# terminal: state done for exit 0, else error, with the command line and the exit code as msg
# (https://www.superlogical.com/rex/docs/build/program-status). It then removes the file. The
# Renux sidebar shows ✅ or ❌. The next command clears the record.
#
# A watch that starts at an idle prompt waits for the next command: an empty Enter reports
# nothing. With no REX_BLOCK, or with no flag file, the hooks only set two variables.
# PANE_WATCH_TTY is the file to write to (for the tests, default /dev/tty).

_pane_watch_preexec() {
  _pane_watch_ran=1
  _pane_watch_line=$1
  if [[ -n ${_pane_watch_reported-} ]]; then
    unset _pane_watch_reported
    print -rn -- $'\e]7501;id=watch:state=clear\e\\' >>${PANE_WATCH_TTY:-/dev/tty} 2>/dev/null
  fi
}

_pane_watch_precmd() {
  local code=$?
  # The zsh defaults: GLOB_SUBST would glob each word of the line, KSH_ARRAYS would shift [1].
  emulate -L zsh
  [[ -n ${_pane_watch_ran-} ]] || return 0
  unset _pane_watch_ran
  [[ -n ${REX_BLOCK-} ]] || return 0
  local flag=${XDG_STATE_HOME:-$HOME/.local/state}/renux/watch/$REX_BLOCK
  [[ -e $flag ]] || return 0

  # One line: each control char becomes a space. At most 80 chars of the command.
  local line=${_pane_watch_line//[[:cntrl:]]/ }
  line=${line[1,80]}
  local state=done
  (( code == 0 )) || state=error
  # An array: a split to one word gives a scalar, and [1] then takes its first char.
  local -a words=(${=line})
  local word=${words[1]-}
  word=${${word:t}//[^A-Za-z0-9_.+-]/}
  word=${word[1,32]}
  local app=""
  [[ -n $word ]] && app="app=$word:"
  local msg
  msg=$(print -rn -- "$line · exit $code" | base64 | tr -d '\n')
  print -rn -- $'\e]7501;'"id=watch:state=$state:${app}msg=$msg"$'\e\\' >>${PANE_WATCH_TTY:-/dev/tty} 2>/dev/null
  # The flag goes after the record: rex-pane wait reads the record when the flag is gone.
  rm -f -- $flag
  _pane_watch_reported=1
  return 0
}

autoload -Uz add-zsh-hook
add-zsh-hook preexec _pane_watch_preexec
# First, so that it reads the exit code of the command and not the one of another hook.
# typeset -ga sets an empty array when no hook set it, so the line also loads under NO_UNSET.
typeset -ga precmd_functions
precmd_functions=(_pane_watch_precmd ${precmd_functions:#_pane_watch_precmd})
