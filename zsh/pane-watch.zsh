# Pane watch: report the end of a watched command of a Rex pane.
#
# The eye in the title of a Renux pane makes the flag file
# ${XDG_STATE_HOME:-~/.local/state}/renux/watch/$REX_BLOCK (watch-pane patch of renux/patches).
# Renux makes it over ssh for a pane of another computer. When a command starts and that file
# exists, preexec writes the OSC 7501 record "watch" with state working to the terminal
# (https://www.superlogical.com/rex/docs/build/program-status): each Renux that shows the
# pane, on each computer, then shows 👀. When the command ends and the file exists, precmd
# writes state done for exit 0, else error, with the command line and the exit code as msg,
# then removes the file. The Renux sidebar shows ✅ or ❌. The next command clears the
# record. When the file goes while the command runs, precmd clears the record.
#
# A watch that starts at an idle prompt waits for the next command: an empty Enter reports
# nothing. With no REX_BLOCK, or with no flag file, the hooks only set two variables.
# PANE_WATCH_TTY is the file to write to (for the tests, default /dev/tty).

# _pane_watch_app LINE: the first word of LINE as the app of a record, "app=WORD:", or "".
_pane_watch_app() {
  emulate -L zsh
  # An array: a split to one word gives a scalar, and [1] then takes its first char.
  local -a words=(${=1})
  local word=${words[1]-}
  word=${${word:t}//[^A-Za-z0-9_.+-]/}
  word=${word[1,32]}
  [[ -n $word ]] && print -rn -- "app=$word:"
  return 0
}

_pane_watch_preexec() {
  # The zsh defaults: KSH_ARRAYS would shift [1,80].
  emulate -L zsh
  _pane_watch_ran=1
  _pane_watch_line=$1
  if [[ -n ${REX_BLOCK-} && -e ${XDG_STATE_HOME:-$HOME/.local/state}/renux/watch/$REX_BLOCK ]]; then
    # One line: each control char becomes a space. At most 80 chars of the command.
    local line=${1//[[:cntrl:]]/ }
    local app
    app=$(_pane_watch_app "${line[1,80]}")
    unset _pane_watch_reported
    _pane_watch_started=1
    print -rn -- $'\e]7501;'"id=watch:state=working${app:+:${app%:}}"$'\e\\' >>${PANE_WATCH_TTY:-/dev/tty} 2>/dev/null
  elif [[ -n ${_pane_watch_reported-} ]]; then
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
  local started=${_pane_watch_started-}
  unset _pane_watch_started
  if [[ ! -e $flag ]]; then
    # The watch stopped while the command ran: its record "working" goes.
    [[ -z $started ]] || print -rn -- $'\e]7501;id=watch:state=clear\e\\' >>${PANE_WATCH_TTY:-/dev/tty} 2>/dev/null
    return 0
  fi

  # One line: each control char becomes a space. At most 80 chars of the command.
  local line=${_pane_watch_line//[[:cntrl:]]/ }
  line=${line[1,80]}
  local state=done
  (( code == 0 )) || state=error
  local app msg
  app=$(_pane_watch_app "$line")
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
