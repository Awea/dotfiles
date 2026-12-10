#!/usr/bin/env bash
# PreToolUse hook (Bash) of the board orchestrator on Renux. A worker of a board must
# not change the Renux window: the user sees only what the orchestrator shows.
# A worker can start other agents (a subagent, or a claude in another terminal), for
# example for an independent review. Exit 2 blocks the call.
#
# In each repo, the hook checks each git push of a worker: a review in the session saw
# the changes of the branch. The check fails when no reviewer agent ran in the session,
# when the branch changed after the last review, or when the same call makes a commit
# before the push. A review is a reviewer agent call, or a SendMessage call to a reviewer
# agent. The check adds no question for the user: the push policy decides when the user
# answers. When the push asks the user (the ask policy), the question also tells the
# review reason, and the yes lets the push run. Else the hook refuses the push and tells
# the worker how to get the review. A branch delete has no review check.
set -uo pipefail
# Decide only on Renux (REX_BLOCK set): the role is in the env of the pane. The hook calls
# rex and reads the records only for a rex send, split or block close (target_ok), so that
# the other commands stay fast when Rex is slow.
if [ -z "${REX_BLOCK:-}" ] || [ -z "${BOARD:-}" ] || [ "${BOARD_ROLE:-}" != worker ]; then
  exit 0
fi
hooks=$(dirname "$(readlink -f "$0")")
# shellcheck source=SCRIPTDIR/../lib.sh
source "$hooks/../lib.sh"

input=$(cat)
command=$(jq -r '.tool_input.command // empty' 2>/dev/null <<<"$input") || exit 0
[ -n "$command" ] || exit 0
cwd=$(jq -r '.cwd // empty' <<<"$input")

# block REASON [HINT]: refuse the call. HINT is a line that tells the allowed way.
block() {
  printf 'board-orchestrator: a board worker cannot %s. Write it in the report: the orchestrator does it.\n' "$1" >&2
  [ -z "${2:-}" ] || printf 'board-orchestrator: %s\n' "$2" >&2
  exit 2
}

# refuse REASON SHOWN HINT: refuse the call for a path rule. SHOWN is the text that the rule
# found, HINT the shape that passes.
refuse() {
  printf 'board-orchestrator: a board worker cannot %s: %s\nboard-orchestrator: %s\n' "$1" "$2" "$3" >&2
  exit 2
}

# target_ok KIND BLOCK: refuse a rex send (KIND type), a rex split (KIND place) or a rex
# block close (KIND close) that acts on a block of the orchestrator window, on a block out
# of the session, on the focused block (BLOCK -), or, for type and close, on another
# agent. The call is free for the block of the worker and for its job tabs. Rex tells
# the blocks of the session once.
# blockfree: 1 when the command never sets REX_BLOCK, so the text $REX_BLOCK is the block
# of the worker.
blocks_json="" blockfree=""
target_ok() {
  local kind=$1 b=$2 id win owin o f
  if [ "$b" = "-" ]; then
    block "type or split in the focused block (give -b with a block ID)"
  fi
  # shellcheck disable=SC2016 # the text of the command, not expanded
  case "$b" in
    '$REX_BLOCK' | '${REX_BLOCK}')
      [ -n "$blockfree" ] || block "read the block $b (give the full block ID)"
      id=$REX_BLOCK
      ;;
    block:*) id=$b ;;
    *) block "read the block $b (give the full block ID)" ;;
  esac
  [ "$id" != "$REX_BLOCK" ] || return 0
  [ -n "${REX_SESSION:-}" ] || block "check the block $b: no Rex session"
  if [ -z "$blocks_json" ]; then
    # A time-out of 2 s (perl alarm: macOS has no timeout) counts as no answer.
    blocks_json=$(perl -e 'setpgrp(0, 0); $p = fork; if (!$p) { exec @ARGV or exit 127 }
      $SIG{ALRM} = sub { kill "TERM", -$$; exit 1 }; alarm 2; waitpid($p, 0); exit($? >> 8)' -- "${REX[@]}" api call session.list_blocks \
      "$(jq -cn --arg s "${REX_SESSION:-}" '{session_id: $s}')" 2>/dev/null) || blocks_json=""
    jq -e '.blocks | type == "array"' >/dev/null 2>&1 <<<"$blocks_json" || blocks_json=""
  fi
  [ -n "$blocks_json" ] || block "check the block $b: Rex does not answer"
  win=$(jq -r --arg b "$id" '[.blocks[] | select(.block_id == $b) | .window_id][0] // empty' <<<"$blocks_json")
  [ -n "$win" ] || block "act on a block out of its session"
  # The orchestrator block of the env can be old: the record has the live one.
  f=$(record_file "$BOARD")
  for o in "${BOARD_ORCHESTRATOR:-}" "$([ ! -f "$f" ] || cut -f1 "$f")"; do
    [ -n "$o" ] || continue
    owin=$(jq -r --arg b "$o" '[.blocks[] | select(.block_id == $b) | .window_id][0] // empty' <<<"$blocks_json")
    [ -z "$owin" ] || [ "$win" != "$owin" ] || block "change the orchestrator window"
  done
  if [ "$kind" != place ] && name_of "$id" >/dev/null; then
    if [ "$kind" = type ]; then block "type into another agent"; else block "close another agent"; fi
  fi
}

# review_reason: the reason of the review question, empty when the push needs no review.
# review_fix: the text for the worker when the hook refuses the push for the review.
# policy: the push policy of the repo, empty before the hook reads it.
review_reason="" review_fix="" policy=""
review_tail="When the user wants the push with no review, give the user the push command to run."

# decide ask|deny REASON: the permission decision for the call.
decide() {
  local d=$1 r=$2
  jq -cn --arg d "$d" --arg r "board-orchestrator: $r" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}

# delete_only WORD...: exit 0 when the words after "push" only delete branches: an
# option --delete or -d, or only :DST refspecs after the remote.
delete_only() {
  local w n=0 refs=0 dels=0
  for w in "$@"; do
    case "$w" in
      --delete | -d) return 0 ;;
      -*) ;;
      *)
        n=$((n + 1))
        [ "$n" -gt 1 ] || continue
        refs=$((refs + 1))
        [[ "$w" != :* ]] || dels=$((dels + 1))
        ;;
    esac
  done
  [ "$refs" -gt 0 ] && [ "$refs" -eq "$dels" ]
}

# The scan of the command in hooks/scan.awk (bash reads a big command too slowly). It
# follows the quotes of the shell, and blocks a rex call that changes the Renux window,
# and a dispatch.sh command other than tell, ask, peers, rules and left.
# A command with no rex and no dispatch.sh, after quote removal, needs no scan. An awk
# error lets the command run, as an unreadable call does.
# The shell joins the lines of a backslash-newline, also in a text that a shell runs:
# joined is the command with each one removed.
bsnl=$'\\\n'
joined=${command//"$bsnl"/}
plain=${joined//[\"\'\\]/}

# The state files of the orchestrator and the commands of dispatch.sh are not for a worker
# (level 1: a worker that writes its own program still gets past). A pure text check on
# each part of the command: no Rex call and no file read.
# claude_dir is ~/.claude or CLAUDE_CONFIG_DIR: its projects folder holds the transcripts.
cdir=$(claude_dir)
cdre_dir=${cdir//./\\.}
# The state folder and its subfolders also match with no trailing slash, as in rm -rf.
# A transcript path goes on over a space (the quotes are gone here), up to a word that starts
# a new path or an option.
wend='([[:space:])}`<>$]|$)'
protected="board-orchestrator-hc(/\\.?)?$wend|board-orchestrator-hc/((rex|queue|orchestrators|approved|prompts|skill|chain)(/|$wend)|questions-|workers)|(\\.claude|$cdre_dir)/projects/([^<>[:space:]]|[[:space:]]+[^-/~$<>[:space:]])*\\.jsonl|_inbox/"
# A redirection with a protected target, or a command word that writes, with a protected path.
redirect=">[[:space:]]*[^[:space:]]*($protected)"
# An absolute path can come before the name of the command (/bin/rm). rg --pre runs a
# command on each file.
prere='(^|[[:space:]/])rg[[:space:]]([^[:space:]]+[[:space:]]+)*--pre([[:space:]]|=)'
writeword='(^|[[:space:]<({`!])(/([^[:space:]]*/)?)?(tee|cp|mv|rm|ln|dd|truncate|install|sponge)[[:space:]]|(sed|perl)[[:space:]]([^[:space:]]+[[:space:]]+)*(-[a-zA-Z]*i|--in-place)|'"$prere"
# A cd or a pushd at the start of a command, also after ( { ! $( <( >( ` a keyword, a -c
# of a shell or eval. The last group is its folder.
cdre='^(.*(\$\(|[<>]\(|`|[[:space:]]-[A-Za-z]*c[[:space:]]|(^|[[:space:]])eval[[:space:]]))?[[:space:]]*([({!][[:space:]]*|(then|do|else|elif|if|while|until|builtin|command|time)[[:space:]]+)*(cd|pushd)[[:space:]]+((-[A-Za-z@]+|--)[[:space:]]+)*([^[:space:]]+)'
# A link command: ln, or cp that makes a link.
linkre='(^|[[:space:]])(/([^[:space:]]*/)?)?(ln[[:space:]]|cp[[:space:]]+([^[:space:]]+[[:space:]]+)*(-[a-zA-Z]*[sl][a-zA-Z]*|--symbolic-link|--link)([[:space:]]|$))'
# A value that names the state folder, set in a variable: the path is then no text.
varre='[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*board-orchestrator-hc'
readre='(^|[({]|(then|do|else|if|while|until|time|builtin|command)[[:space:]])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(read|printf[[:space:]]+-v)[[:space:]].*board-orchestrator-hc'
# A path word of the state folder with a glob, a brace or a command substitution.
statew='board-orch|\.local/state/board|XDG_STATE_HOME'
globw='[*?[{]|\$\('
# A redirection to, or a word of, a relative path with a .. or a .jsonl file.
relre='>[[:space:]]*([^[:space:]]*(\.\.|\.jsonl)[^[:space:]]*)'
relw='([^[:space:]]*(\.\.|\.jsonl)[^[:space:]]*)'
# A part that runs grep or rg, after the variables of its env.
grepre='^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(grep|egrep|fgrep|zgrep|rg)[[:space:]]'
# The hints of the refusals: the shape that passes.
cd_hint="Give the absolute path of the file to the command, with no cd. A cd into a memory folder, ~/.claude/scratch or the scratch folder of a session works."
var_hint="Write the path as text in the command. A variable can hold only your own report, board-orchestrator-hc/${BOARD_NAME:-SLUG}-….md, with no dirname, no \${VAR%…} and no \$VAR:h."
report_hint="Write it in the report: the orchestrator does it."

# cd_bad DIR: exit 0 when a cd into the folder text DIR is refused: the state folder (also
# a glob of its name), the vault inbox, the config folder, its projects folder, a folder
# of transcripts (projects/P), a session folder (projects/P/S) or a subagents folder. In
# the config folder, a folder with a glob, a variable, a . or a .. counts too: the hook
# cannot read it. The memory and scratch folders are free. A cd into the config folder
# sets cfgcd: a later cd with a .. can go back up.
cfgcd=""
cd_bad() {
  local t=${1%/} rest
  while [[ "$t" == */. ]]; do t=${t%/.}; done
  [[ ! "$t" =~ board-orchestrator-|\.local/state/board|XDG_STATE_HOME|(^|/)_inbox(/|$) ]] || return 0
  if [[ "$t" == *"$cdir" || "$t" == *"$cdir"/* ]]; then
    rest=${t#*"$cdir"}
  elif [[ "$t" =~ (^|/)\.claude(/|$) ]]; then
    rest=${t#*.claude}
  elif [[ "$t" == *CLAUDE_CONFIG_DIR* ]]; then
    rest=${t#*CLAUDE_CONFIG_DIR}
    rest=${rest#\}}
  else
    return 1
  fi
  rest=${rest#/}
  cfgcd=1
  [ -n "$rest" ] || return 0
  [[ "$rest" != *[\*\?\[\{\$\`]* && "/$rest/" != */../* && "/$rest/" != */./* ]] || return 0
  [[ ! "$rest" =~ ^projects/[^/]+/memory(/|$) ]] || return 1
  [[ "$rest" =~ ^projects(/[^/]+)?$|^projects/[^/]+/[^/]+$|^projects/.*/subagents(/|$) ]]
}

# above WORD: exit 0 when the path WORD is / or a folder above a protected folder. A
# relative path starts in the cwd of the call, when the call has no cd and no option that
# changes the folder of a command.
above() {
  local t=$1 r seg segs out=()
  # shellcheck disable=SC2016,SC2088 # the text of a word, not expanded
  case "$t" in
    "~" | '$HOME' | '${HOME}') t=$HOME ;;
    "~/"*) t=$HOME/${t#"~/"} ;;
    '$HOME/'*) t=$HOME/${t#'$HOME/'} ;;
    '${HOME}/'*) t=$HOME/${t#'${HOME}/'} ;;
  esac
  if [[ "$t" != /* ]]; then
    [[ -n "$cwd" && "$t" != *[\$\`~]* ]] || return 1
    [[ ! "$split" =~ (^|[^[:alnum:]_.-])(cd|pushd)([[:space:]]|$)|(^|[[:space:]])(-C|--chdir|-execdir)([[:space:]=]|$) ]] || return 1
    t=$cwd/$t
  fi
  IFS=/ read -ra segs <<<"$t"
  for seg in "${segs[@]}"; do
    case "$seg" in
      "" | .) ;;
      ..) [ ${#out[@]} -eq 0 ] || unset 'out[${#out[@]}-1]' ;;
      *) out+=("$seg") ;;
    esac
  done
  t=$(IFS=/ && printf '/%s' "${out[*]}")
  # shellcheck disable=SC2031 # the vault of the env
  for r in "$HOME/.local/state/board-orchestrator-hc" "${XDG_STATE_HOME:-$HOME/.local/state}/board-orchestrator-hc" \
    "$cdir/projects" ${OBSIDIAN_VAULT_PATH:+"$OBSIDIAN_VAULT_PATH/_inbox"}; do
    [[ "$t" != / && "$r/" != "${t%/}"/* ]] || return 0
  done
  return 1
}

# cfg_glob TEXT: exit 0 when a word of TEXT is a path with a glob that can name the config
# folder or a path in it: each folder of the config folder path matches the word at its
# place. A word with a brace or a ( of a zsh glob matches each name, but a ${ or a $(
# alone makes no glob. A relative path starts in the cwd of the call. A word that the
# hook cannot place (a relative word after a cd, a ~user, a ~+, a $, a ` or a **) counts
# when one of its folders matches the name of the config folder.
cfg_glob() {
  local w ws t seg segs out cs i
  IFS=/ read -ra cs <<<"${cdir#/}"
  read -ra ws -d '' <<<"$1" || true
  for w in "${ws[@]}"; do
    t=${w//\$[\{\(]/}
    [[ "$t" == *[\*\?\[\{\(]* ]] || continue
    # shellcheck disable=SC2016,SC2088 # the text of a word, not expanded
    case "$w" in
      "~/"*) t=$HOME/${w#"~/"} ;;
      '$HOME/'*) t=$HOME/${w#'$HOME/'} ;;
      '${HOME}/'*) t=$HOME/${w#'${HOME}/'} ;;
      *) t=$w ;;
    esac
    out=()
    if [[ "$t" != /* ]] && [[ -z "$cwd" || "$t" == \~* || "$split" =~ (^|[^[:alnum:]_.-])(cd|pushd)([[:space:]]|$)|(^|[[:space:]])(-C|--chdir|-execdir)([[:space:]=]|$) ]] ||
      [[ "$t" == *[\$\`]* || "$t" == *'**'* ]]; then
      IFS=/ read -ra segs <<<"$t"
      for seg in "${segs[@]}"; do
        [[ "$seg" != '**' ]] || continue
        [[ "${seg//\$[\{\(]/}" != *[\{\(]* ]] || return 0
        # shellcheck disable=SC2053 # the word is a pattern
        [[ "${cs[${#cs[@]} - 1]}" != $seg && .claude != $seg ]] || return 0
      done
      continue
    fi
    [[ "$t" == /* ]] || t=$cwd/$t
    IFS=/ read -ra segs <<<"$t"
    for seg in "${segs[@]}"; do
      case "$seg" in
        "" | .) ;;
        ..) [ ${#out[@]} -eq 0 ] || unset 'out[${#out[@]}-1]' ;;
        *) out+=("$seg") ;;
      esac
    done
    [ ${#out[@]} -ge ${#cs[@]} ] || continue
    for i in "${!cs[@]}"; do
      seg=${out[i]}
      [[ "$seg" != *[\{\(]* ]] || seg='*'
      # shellcheck disable=SC2053 # the word is a pattern
      [[ "${cs[i]}" == $seg ]] || continue 2
    done
    return 0
  done
  return 1
}

# folder_word TEXT [LINK]: exit 0 when a word of TEXT names a protected file or folder, or
# a folder above one, for a command that walks it, and set fw to it. A path of the skill
# folder names no state folder. With LINK, each word of the config folder counts.
fw=""
folder_word() {
  local w ws keep=$cfgcd
  read -ra ws -d '' <<<"$1" || true
  for w in "${ws[@]}"; do
    if [[ "$w" =~ $statew && ("$w" != *board-orchestrator/* || "$w" =~ board-orchestrator-hc|\.local/state|XDG_STATE_HOME) ]] ||
      [[ "$w" =~ _inbox|$protected ]] || cd_bad "$w" || above "$w" ||
      { [ -n "${2:-}" ] && { [[ "$w" =~ \.claude|$cdre_dir|CLAUDE_CONFIG_DIR ]] || cfg_glob "$w"; }; }; then
      fw=$w cfgcd=$keep
      return 0
    fi
  done
  cfgcd=$keep
  return 1
}

# is_file WORD: exit 0 when the path text WORD, with a ~ or a $HOME at its start, is a
# file.
is_file() {
  local f=$1
  # shellcheck disable=SC2088,SC2016 # the text of a word, not expanded
  case "$f" in
    "~/"*) f=$HOME/${f#"~/"} ;;
    '$HOME/'*) f=$HOME/${f#'$HOME/'} ;;
    '${HOME}/'*) f=$HOME/${f#'${HOME}/'} ;;
  esac
  [[ "$f" != *[\$\`\*\?\[]* ]] && [ -f "$f" ]
}

# own_vars PART: exit 0 when each variable of PART that names the state folder holds the
# report of this worker, a plain file name, and the command cannot cut the folder from it.
own_vars() {
  local w v name
  [ -n "${BOARD_NAME:-}" ] || return 1
  [[ ! "$1" =~ $readre ]] || return 1
  [[ "$plain" != *dirname* && "$plain" != *realpath* ]] || return 1
  [[ ! "$plain" =~ \$\{[A-Za-z_][A-Za-z0-9_]*[^A-Za-z0-9_}]|\$[A-Za-z_][A-Za-z0-9_]*:[A-Za-z] ]] || return 1
  read -ra words <<<"$1"
  for w in "${words[@]}"; do
    [[ "$w" =~ =(.*board-orchestrator-hc.*)$ ]] || continue
    v=${BASH_REMATCH[1]}
    # An option value (--output=PATH) is no variable of the report.
    [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || return 1
    name=${v##*/board-orchestrator-hc/}
    [[ "$v" == */board-orchestrator-hc/* && "$name" == "$BOARD_NAME"-*.md && "$name" != *[!A-Za-z0-9_.-]* ]] || return 1
  done
}

# quiet_part PART: exit 0 when the part of the command cannot set a variable of the shell:
# it is empty, a comment, or a command of the list with no $ (but $HOME/), `, ( ), { }
# or =. A comment has no $ and no ` either: the code view can take a quoted # for one.
quietre='^(mkdir|ls|cd|echo|test|\[|true|false|ln|cp|rm|mv|touch|chmod|readlink|realpath|stat|cat|head|tail|grep|diff|git|pwd)$'
quiet_part() {
  local p=$1 w
  p=${p//\$\{HOME\}\//}
  p=${p//\$HOME\//}
  read -r w _ <<<"$p"
  [ -n "$w" ] || return 0
  [[ "$p" != *[\$\`]* ]] || return 1
  [[ "$w" != "$cmark"* ]] || return 0
  [[ "$p" != *[\(\)\{\}=]* && "${w##*/}" =~ $quietre ]]
}

# read_only: exit 0 when each command of the call is on the read list of hooks/scan.awk
# and no redirection writes a file. A cd or a variable into a state folder is then free.
# The scan runs once, and only before a refusal of these rules.
ro_scan=""
read_only() {
  if [ -z "$ro_scan" ]; then
    ro_scan=$(LC_ALL=C awk -v ro=1 -f "$hooks/scan.awk" <<<"$command" 2>/dev/null) || ro_scan="write"
  fi
  [ "$ro_scan" = ro ]
}

# The code view of the command (hooks/code.awk): with no heredoc body that no shell reads
# and no quoted word with a space that no shell runs, such as a grep pattern. The path
# rules read it, so that a pattern or the text of a file does not count as a path.
# A shell that runs a '..' text or a heredoc body joins the lines of a backslash-newline
# in it: jcode is the code view of the joined command. A \\ before a newline ends the
# line, so the path rules read both views, apart: a line with only the mark vmark (a
# character that the views lose) starts the second view.
# The code view marks the start of a comment with cmark.
code=$command jcode="" vmark=$'\x1e' cmark=$'\x1f'
if [[ "$command" == *"<<"* || "$command" == *[\"\'#]* || "$command" == *"$bsnl"* ]] &&
  [[ "$plain" =~ board-orch|\.local/state|XDG_STATE_HOME|state_dir|\.claude|projects|_inbox|$cdre_dir ]]; then
  code=$(LC_ALL=C awk -f "$hooks/code.awk" <<<"$command" 2>/dev/null) || code=$command
  if [ "$joined" != "$command" ]; then
    jcode=$(LC_ALL=C awk -f "$hooks/code.awk" <<<"$joined" 2>/dev/null) || jcode=$joined
  fi
fi
cplain=${code//[\"\'\\$vmark]/}
[ -z "$jcode" ] || cplain+=$'\n'$vmark$'\n'${jcode//[\"\'\\$vmark]/}
# The text before the match: // and /./ in a path mean /.
norm=$cplain
while [[ "$norm" == *//* ]]; do norm=${norm//\/\//\/}; done
while [[ "$norm" == */./* ]]; do norm=${norm//\/.\//\/}; done
# The parts: >| and &> are redirections, not a pipe and a background mark.
split=${norm//>|/>}
split=${split//&>/>}
split=${split//>&/>}
# A plain absolute XDG_STATE_HOME out of ~/.local/state (a test folder) names no state
# folder.
xdgre='(^|[[:space:]])XDG_STATE_HOME=/[A-Za-z0-9_./-]*([[:space:]]|$)'
while [[ "$split" =~ $xdgre && "${BASH_REMATCH[0]}" != *.local/state* && "${BASH_REMATCH[0]}" != *..* ]]; do
  split=${split/"${BASH_REMATCH[0]}"/ }
done
# The words state_dir and XDG_STATE_HOME name the folder with no path text: refuse them
# only in a command that also writes. A redirection to /dev/null or of a file descriptor
# (2>/dev/null, 2>&1, >&2) writes no file. A grep pattern does not count.
nofd=$(sed -E 's#[0-9&]*>>?[[:space:]]*/dev/null([[:space:];&|)]|$)#\1#g; s#[0-9]*>&[0-9-]+([[:space:];&|)]|$)#\1#g' <<<"$norm")
while [[ "$nofd" =~ $xdgre && "${BASH_REMATCH[0]}" != *.local/state* && "${BASH_REMATCH[0]}" != *..* ]]; do
  nofd=${nofd/"${BASH_REMATCH[0]}"/ }
done
nogrep=""
if [[ "$nofd" == *state_dir* || "$nofd" == *XDG_STATE_HOME* ]]; then
  while IFS= read -r p; do
    [[ "$p" =~ $grepre && ! "$p" =~ \$\(|\`|[\<\>]\(|$prere ]] || nogrep="$nogrep $p"
  done < <(tr ';&|' '\n' <<<"$nofd")
fi
if [[ "$nogrep" == *state_dir* || "$nogrep" == *XDG_STATE_HOME* ]] &&
  [[ "$nofd" == *">"* || "$nofd" =~ $writeword ]]; then
  w=state_dir
  [[ "$nogrep" == *state_dir* ]] || w=XDG_STATE_HOME
  refuse "name the folder of the orchestrator files in a variable" "$w in a command that writes" \
    "Write the path of the file as text, with no $w."
fi
# A $'..' text (the quotes of $plain are gone) can build the path: refuse it with a path
# in a command that writes ($nofd: a write to /dev/null is no write). hooks/ansi.awk tells
# a $'..' text from a $ at the end of a '..' text, such as grep ':0$'. An awk error counts
# as a $'..' text. A path of the skill folder with no .., no state name and no $ is no
# state path.
# shellcheck disable=SC2016 # the text of the command, not expanded
if [[ "$code$jcode" == *\$\'* && "$split" =~ $statew ]] && [[ "$nofd" == *">"* || "$nofd" =~ $writeword ]]; then
  ansi=1
  for v in "$code" ${jcode:+"$jcode"}; do
    LC_ALL=C awk -f "$hooks/ansi.awk" <<<"${v//"$cmark"/}" 2>/dev/null
    [ $? -eq 1 ] || ansi=0
  done
  if [ "$ansi" -ne 1 ]; then
    read -ra words -d '' <<<"$split" || true
    for w in "${words[@]}"; do
      if [[ "$w" =~ $statew ]] && [[ "$w" != *board-orchestrator/* || "$w" == *..* || "$w" == *\$* || "$w" =~ board-orchestrator-hc|\.local/state ]]; then
        refuse "write the files of the orchestrator" "a \$'..' text with the path $w" "$report_hint"
      fi
    done
  fi
fi
# A call that runs in the config folder starts as after a cd into it. A call that runs in a
# folder that a cd cannot enter only reads.
if cd_bad "$cwd" && ! read_only; then
  refuse "change into the folder of the orchestrator files" "the call runs in $cwd" \
    "Give the absolute path of the file. A call of a cd alone into your worktree passes."
fi
cfg0=$cfgcd
# The loop over the parts is slow for a big command: it runs only when the text names a
# state path at all, in the config folder, for xargs and rg --pre, or for a link of a glob.
[ -n "$cfg0" ] || [[ "$split" =~ $prere|(^|[[:space:]/])xargs[[:space:]] ]] || [[ "$split" =~ board-orch|\.local/state|XDG_STATE_HOME|\.claude|projects|_inbox|$cdre_dir ]] ||
  { [[ "$split" =~ $linkre ]] && cfg_glob "$split"; } || split=""
# The code view drops a quoted word with a space, and in it a ${..} or a $[..] can set a
# variable: then no part is quiet.
t=${joined//\$\{HOME\}\//}
quiet0=1
[[ "$t" != *\$[\{\[]* ]] || quiet0=""
quiet=$quiet0 cdpre=""
while IFS= read -r part; do
  if [ "$part" = "$vmark" ]; then quiet=$quiet0 cdpre="" cfgcd=$cfg0; continue; fi
  pre=$quiet
  if [[ "$part" =~ $readre ]]; then
    refuse "name the folder of the orchestrator files in a variable" "${BASH_REMATCH[0]}" "$var_hint"
  fi
  if [[ "$part" =~ $varre ]]; then
    shown=${BASH_REMATCH[0]}
    own_vars "$part" || read_only || refuse "name the folder of the orchestrator files in a variable" "$shown" "$var_hint"
  fi
  if [[ "$part" =~ $cdre ]]; then
    shown=${BASH_REMATCH[${#BASH_REMATCH[@]} - 1]}
    if { cd_bad "$shown" || { [ -n "$cfgcd" ] && [[ "/$shown/" == */../* || "$shown" == - ]]; }; } && ! read_only; then
      refuse "change into the folder of the orchestrator files" "cd $shown" "$cd_hint"
    fi
  fi
  # After a cd into the config folder, a relative path with a .. or a .jsonl file can be a
  # transcript: refuse a write of it.
  if [ -n "$cfgcd" ] && { [[ "$part" =~ $relre ]] || { [[ "$part" =~ $writeword ]] && [[ "$part" =~ $relw ]]; }; }; then
    refuse "write the files of the orchestrator" "${BASH_REMATCH[1]} after a cd into the config folder" \
      "Give the absolute path of the file, with no cd and no .."
  fi
  # A link to the state folder, the transcripts or the inbox: a write through the link
  # names no protected path. A link to a folder of the config folder opens the config
  # folder with a .. that names no .claude. A link of a file, and the name of a link,
  # write no more than a cp. After a cd into the config folder, a relative path names it
  # with no .claude. Under xargs, the paths come from the input: each part of the command
  # counts, not only the parts of its pipe. rg --pre runs a command on each file of a
  # folder.
  xa=""
  if [[ "$part " =~ $linkre || "$part " =~ $writeword ]] && [[ "$part" =~ (^|[[:space:]/])xargs[[:space:]] ]]; then xa=1; fi
  if [ -n "$xa" ] && [[ "$part " =~ $linkre ]] && folder_word "$split" link; then
    refuse "link the folders of the orchestrator files" "$fw in the input of xargs" "$report_hint"
  fi
  if [ -n "$xa" ] && folder_word "$split"; then
    refuse "write the files of the orchestrator" "$fw in the input of xargs" "$report_hint"
  fi
  if [[ "$part" =~ $prere ]] && folder_word "$part"; then
    refuse "write the files of the orchestrator" "rg --pre on $fw" "$report_hint"
  fi
  if [[ "$part" =~ $linkre ]] && { [[ -n "$cfgcd" || "$part" =~ $statew|\.claude|_inbox|$cdre_dir|CLAUDE_CONFIG_DIR ]] || cfg_glob "$part"; }; then
    read -ra words <<<"$part"
    keep=$cfgcd
    # named: the part is ln or cp, with only the options below and 2 operands, so its
    # last word is the name of the link. Another option (a -t, a -S and their short
    # forms) or a redirection can make the last word a source.
    ops=0 cmdw="" named=1 dashes=""
    [[ "$part" != *[\<\>]* ]] || named=""
    # A command that runs before the link can set HOME, and so change each ~ and $HOME,
    # in more ways than a list can hold. A word with a ~ or a $HOME passes only when the
    # parts before it are quiet (quiet_part), and the part starts with ln or cp and has no
    # other $ or `.
    homeset=1
    t=${part//\$\{HOME\}\//}
    t=${t//\$HOME\//}
    if [ -n "$pre" ] && [[ "${words[0]##*/}" == ln || "${words[0]##*/}" == cp ]] && [[ "$t" != *[\$\`]* ]]; then
      homeset=""
    fi
    [ -z "$homeset" ] || named=""
    for w in "${words[@]}"; do
      if [ -z "$cmdw" ]; then [[ "${w##*/}" != ln && "${w##*/}" != cp ]] || cmdw=$w; continue; fi
      # The shell can expand a word into a -t, also a $HOME that the command sets.
      t=$w
      [ -n "$homeset" ] || t=${t#\$HOME/}
      [ -n "$homeset" ] || t=${t#\$\{HOME\}/}
      [[ "$t" != *[\$\`\{\*\?\[]* ]] || named=""
      if [ -n "$dashes" ]; then ops=$((ops + 1)); continue; fi
      case "$w" in
        --) dashes=1 ;;
        --symbolic | --symbolic-link | --force | --no-dereference | --verbose) ;;
        -*) [[ "$w" =~ ^-[sfnv]+$ ]] || named="" ;;
        *) ops=$((ops + 1)) ;;
      esac
    done
    # The source of a named link is a plain absolute path: a relative source starts in the
    # folder of the link, and a ~- or a ~+ reads a variable. Its name has no . or .. either.
    if [ -n "$named" ]; then
      for w in "${words[@]: -2}"; do
        [[ "/$w/" != */./* && "/$w/" != */../* ]] || named=""
      done
      [[ "${words[${#words[@]} - 2]}" =~ ^(/|~/|\$HOME/|\$\{HOME\}/) ]] || named=""
    fi
    [ "$ops" -eq 2 ] || named=""
    if [ -n "$cfgcd" ]; then
      cmdw="" dashes=""
      for w in "${words[@]}"; do
        if [ -z "$cmdw" ]; then [[ "${w##*/}" != ln && "${w##*/}" != cp ]] || cmdw=$w; continue; fi
        if [ -z "$dashes" ]; then
          [ "$w" != -- ] || { dashes=1; continue; }
          [[ "$w" != -* ]] || continue
        fi
        [[ "$w" != *[\<\>]* && ! "$w" =~ ^(/|~/|\$HOME/|\$\{HOME\}/) ]] || continue
        [[ -n "$named" && "$w" == "${words[${#words[@]} - 1]}" ]] ||
          refuse "link the folders of the orchestrator files" "$w after a cd into the config folder" \
            "Give the absolute path of the file, with no cd and no .."
      done
    fi
    for w in "${words[@]}"; do
      if [[ "$w" =~ $statew|_inbox|$protected ]] || cd_bad "$w" || cfg_glob "$w"; then
        refuse "link the folders of the orchestrator files" "$w" "$report_hint"
      fi
      if [[ "$w" =~ \.claude|$cdre_dir|CLAUDE_CONFIG_DIR ]] &&
        ! { [ -z "$homeset" ] && [[ -z "$cdpre" || "$w" =~ ^(/|~/|\$HOME/|\$\{HOME\}/) ]] && is_file "$w"; } &&
        ! [[ -n "$named" && "$w" == "${words[${#words[@]} - 1]}" ]]; then
        refuse "link the folders of the orchestrator files" "$w" "$report_hint"
      fi
    done
    cfgcd=$keep
  fi
  if [[ "$part" =~ $redirect ]] || { [[ "$part" =~ $protected ]] && [[ "$part" =~ $writeword ]]; }; then
    [[ "$part" =~ [^[:space:]]*($protected)[^[:space:]]* ]] || true
    refuse "write the files of the orchestrator" "${BASH_REMATCH[0]}" "$report_hint"
  fi
  # A redirection to /dev/null or of a file descriptor (>&2 is >2 here) writes no file.
  pw=$part
  while [[ "$pw" =~ [0-9]*\>\>?[[:space:]]*/dev/null|[0-9]*\>[0-9-]+([[:space:]]|$) ]]; do
    pw=${pw/"${BASH_REMATCH[0]}"/ }
  done
  if [[ "$pw" == *">"* || "$pw" =~ $writeword ]]; then
    read -ra words <<<"$pw"
    # A grep writes only to its redirection: its pattern and its files are no target.
    anyw=1
    [[ ! "$pw" =~ $grepre || "$pw" =~ $writeword || "$pw" =~ \$\(|\`|[\<\>]\( ]] || anyw=""
    prevw=""
    for w in "${words[@]}"; do
      if [[ "$w" =~ $statew && "$w" =~ $globw && "$w" != *board-orchestrator/* ]] &&
        [[ -n "$anyw" || "$w" == *">"* || "$prevw" == *">" ]]; then
        refuse "write the files of the orchestrator" "$w" "$report_hint"
      fi
      prevw=$w
    done
  fi
  if [ -n "$quiet" ]; then
    quiet_part "$part" || quiet=""
    [[ ! "$part" =~ ^[[:space:]]*(cd|pushd)([[:space:]]|$) ]] || cdpre=1
  fi
done < <(tr ';&|' '\n' <<<"$split")

if [[ "$plain" == *rex* || "$plain" == *dispatch.sh* || "$plain" == *board-orch* || "$plain" == *skills/* ]]; then
  sessfree=""
  rest=${plain//\$REX_BLOCK/}
  rest=${rest//\$\{REX_BLOCK\}/}
  [[ "$rest" == *REX_BLOCK* ]] || blockfree=1
  # The command text before the last use of $REX_BLOCK. When it sets a variable in a way
  # the hook cannot read, the worker gives the full ID: a declare, an env, a $'..' text,
  # or a variable in the name BLOCK.
  pre=${plain%\$REX_BLOCK*}
  pre2=${plain%\$\{REX_BLOCK\}*}
  [ ${#pre2} -ge ${#pre} ] || pre=$pre2
  cpre=${joined%\$REX_BLOCK*}
  cpre2=${joined%\$\{REX_BLOCK\}*}
  [ ${#cpre2} -ge ${#cpre} ] || cpre=$cpre2
  # shellcheck disable=SC2016 # the text of the command, not expanded
  if [[ "$pre" =~ (^|[^[:alnum:]_])(declare|typeset|export|local|readonly|read|eval|env)([^[:alnum:]_]|$) ]] ||
    [[ "$pre" == *'printf -v'* ]] || [[ "$cpre" == *\$\'* ]] ||
    [[ "$pre" =~ (\}|\$[A-Za-z_][A-Za-z0-9_]*)BLOCK ]]; then
    blockfree=""
  fi
  # shellcheck disable=SC2016 # the text of the command, not expanded
  rest=${joined//\$REX_SESSION/}
  [[ "$rest" == *REX_SESSION* ]] || sessfree=1
  # The Bash tool runs the command with the shell of the user.
  zsh=""
  [ "${SHELL##*/}" != zsh ] || zsh=1
  # The scan reads the joined command too, when the command has no fault.
  scan=""
  for v in "$command" "$joined"; do
    vscan=$(LC_ALL=C awk -v sess="${REX_SESSION:-}" -v sessfree="$sessfree" -v zsh="$zsh" -v cwd="$cwd" -f "$hooks/scan.awk" <<<"$v" 2>/dev/null) || vscan=""
    scan+=${scan:+$'\n'}$vscan
    if [ "$joined" = "$command" ] || grep -qv -e '^check ' -e '^$' <<<"$scan"; then break; fi
  done
  # The scan prints "check KIND BLOCK" lines for a send, a split and a close, a reason, and
  # a "hint TEXT" line after the reason when it knows the shape that passes.
  reason=$(grep -v '^check \|^hint ' <<<"$scan")
  if [ -n "$reason" ]; then
    # A rex run with --split wants a pane: rex-pane open shows a file in one.
    hint=$(sed -n 's/^hint //p' <<<"$scan")
    if [[ "$reason" == *"(rex run)" ]] && [[ "$command" == *--split* ]]; then
      hint="To show a file to the user in a pane on the right, run ~/.bin/rex-pane open PATH [LINE]."
    fi
    block "$reason" "$hint"
  fi
  while read -r _ kind b; do
    [ -z "$kind" ] || target_ok "$kind" "$b"
  done < <(grep '^check ' <<<"$scan")
fi

# pass: end the hook with no decision. With a review reason, the ask policy gets the
# review question, and another policy refuses the push with the text for the worker. The
# deny policy needs no review: its rule refuses the push.
pass() {
  local r=$review_reason
  [ -n "$r" ] || exit 0
  [ "$policy" != deny ] || exit 0
  [ "$policy" != ask ] || decide ask "$r"
  decide deny "$review_fix $review_tail"
}

# dir_of BASE TARGET: the folder TARGET of a cd or a -C, from the folder BASE. The hook
# removes the quotes around TARGET and reads ~ as HOME. Empty when BASE is empty, or when
# TARGET has a variable, a quote or another shell mark: the hook cannot read the folder.
dir_of() {
  local base=$1 t=$2
  if [[ "$t" =~ ^\"([^\"]*)\"$ ]] || [[ "$t" =~ ^\'([^\']*)\'$ ]]; then t=${BASH_REMATCH[1]}; fi
  # shellcheck disable=SC2088 # the text of the command: the hook expands the tilde
  case "$t" in
    "~") t=$HOME ;;
    "~/"*) t=$HOME/${t#"~/"} ;;
  esac
  if [ -z "$base" ] || [ -z "$t" ] || [[ "$t" == *[\$\`\"\'\\]* ]]; then
    printf '\n'
    return
  fi
  [[ "$t" == /* ]] || t="$base/$t"
  printf '%s\n' "$t"
}

# Each part of the command between ; & | and newlines. review: a push that needs a review.
# For the review check of the first push:
# - rdir: its folder, from the cwd, the cd parts before it and its -C options. Empty when
#   the hook cannot read it.
# - made: a part before it makes a commit, which no review saw.
# - pushargs: its words after "push".
rdir=$cwd
[ -n "$rdir" ] || rdir=$PWD
push="" review="" made="" pushargs=()
gitre='(^|[[:space:]])git(([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*)[[:space:]]+'
while IFS= read -r part; do
  # A git push, also after git options.
  if [[ "$part" =~ ${gitre}push([[:space:]]|$) ]]; then
    after=${part#*"${BASH_REMATCH[0]}"}
    read -ra args <<<"$after"
    if [ -z "$push" ]; then
      pushargs=(${args[@]+"${args[@]}"})
      read -ra opts <<<"${BASH_REMATCH[2]}"
      for ((j = 0; j < ${#opts[@]}; j++)); do
        case "${opts[$j]}" in
          -C)
            j=$((j + 1))
            rdir=$(dir_of "$rdir" "${opts[$j]:-}")
            ;;
          --git-dir* | --work-tree* | --namespace*) rdir="" ;;
        esac
      done
    fi
    push=1
    delete_only ${args[@]+"${args[@]}"} || review=1
  elif [ -z "$push" ]; then
    if [[ "$part" =~ ^[[:space:]]*cd[[:space:]]+([^[:space:]]+)[[:space:]]*$ ]]; then
      rdir=$(dir_of "$rdir" "${BASH_REMATCH[1]}")
    fi
    [[ ! "$part" =~ ${gitre}(commit|merge|cherry-pick|revert|am)([[:space:]]|$) ]] || made=1
  fi
done < <(tr ';&|' '\n' <<<"$command")
[ -n "$push" ] || exit 0

# changes REV: one ID of the changes of the branch at REV: a checksum of the diff from
# the default branch of origin, with no line numbers and no blob IDs, so that a squash or
# a clean rebase keeps the ID. The diff keeps the whitespace, the modes and the binary
# content. With no default branch, the tree of REV. Uses the git command in rg.
changes() {
  local base
  if [ -n "$default_ref" ] && base=$("${rg[@]}" merge-base "$1" "$default_ref" 2>/dev/null); then
    "${rg[@]}" diff --no-ext-diff --no-color --no-textconv --binary "$base" "$1" 2>/dev/null |
      sed -e '/^index /d' -e 's/^@@ [^@]* @@/@@/' | cksum
  else
    "${rg[@]}" rev-parse -q --verify "$1^{tree}"
  fi
}

# reviewed DIR EPOCH: exit 0 when the changes of the pushed branch in DIR are equal to its
# changes at EPOCH, the time of the last review, from its reflog, or when its new commits
# have the patch IDs of the commits at EPOCH (same_patches). The pushed branch is
# the local branch of the first refspec, else HEAD. A commit up to 30 s after the review
# call ran in the same batch of calls, so the review saw it. Exit 1 when the changes
# differ, or when the reflog has no entry at EPOCH. Exit 2 when DIR is not a repo.
reviewed() {
  local old new ref=HEAD src w n=0 at=$(($2 + 30))
  [ -n "$1" ] || return 2
  rg=(git -C "$1")
  "${rg[@]}" rev-parse -q --verify HEAD >/dev/null 2>&1 || return 2
  for w in ${pushargs[@]+"${pushargs[@]}"}; do
    case "$w" in -*) continue ;; esac
    n=$((n + 1))
    [ "$n" -eq 2 ] || continue
    src=${w#+}
    src=${src%%:*}
    if [ -n "$src" ] && "${rg[@]}" rev-parse -q --verify "refs/heads/$src" >/dev/null 2>&1; then
      ref=refs/heads/$src
    fi
    break
  done
  new=$("${rg[@]}" rev-parse -q --verify "$ref" 2>/dev/null) || return 1
  old=$("${rg[@]}" log -g --date=unix --format='%gd %H' "$ref" 2>/dev/null |
    awk -v t="$at" '{ s = $1; sub(/.*@\{/, "", s); gsub(/[^0-9]/, "", s); if (s != "" && s + 0 <= t) { print $2; exit } }')
  [ -n "$old" ] || return 1
  [ "$old" != "$new" ] || return 0
  default_ref=$("${rg[@]}" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || default_ref=""
  for w in refs/remotes/origin/main refs/remotes/origin/master; do
    [ -z "$default_ref" ] || break
    "${rg[@]}" rev-parse -q --verify "$w" >/dev/null 2>&1 && default_ref=$w
  done
  [ "$(changes "$old")" = "$(changes "$new")" ] || same_patches "$old" "$new"
}

# commit_ids RANGE...: one ID for each commit of the range with changes, as changes makes
# it: a checksum of its diff with no line numbers and no blob IDs. git patch-id would
# ignore the whitespace. An empty commit has no ID.
commit_ids() {
  local list c d
  list=$("${rg[@]}" rev-list --no-merges "$@" 2>/dev/null) || return 1
  for c in $list; do
    d=$("${rg[@]}" show --format= --no-color --no-ext-diff --no-textconv --binary "$c" 2>/dev/null) || return 1
    [ -n "$d" ] || continue
    sed -e '/^index /d' -e 's/^@@ [^@]* @@/@@/' <<<"$d" | cksum
  done | sort -u
}

# same_patches OLD NEW: exit 0 when each new commit of NEW has the diff of a commit of OLD,
# with its context lines: a clean rebase, as an equal git range-diff shows it, also onto
# a default branch that moved or that has local commits. A new commit is a commit of
# OLD..NEW that no remote branch and no local master or main has. A new merge commit
# fails: the hook cannot read its changes. With no new commit with changes, the check
# fails too. Uses the git command in rg.
same_patches() {
  local b ids gone merges
  local not=(--not --remotes)
  # A local master or main that holds NEW (a push of master, or of a branch that master
  # holds after a fast-forward) would hide the new commits: it does not count.
  for b in master main; do
    "${rg[@]}" rev-parse -q --verify "refs/heads/$b" >/dev/null 2>&1 || continue
    "${rg[@]}" merge-base --is-ancestor "$2" "refs/heads/$b" 2>/dev/null || not+=("refs/heads/$b")
  done
  merges=$("${rg[@]}" rev-list --merges "$1..$2" "${not[@]}" 2>/dev/null) || return 1
  [ -z "$merges" ] || return 1
  ids=$(commit_ids "$1..$2" "${not[@]}") || return 1
  [ -n "$ids" ] || return 1
  gone=$(commit_ids "$2..$1") || return 1
  [ -z "$(comm -23 <(printf '%s\n' "$ids") <(printf '%s\n' "$gone"))" ]
}

# The review: the time of the last review in the transcript of the session. A reviewer
# Agent call is a review. A SendMessage call to the agent ID (from the call result) or to
# the name of a reviewer is a review too: the review loop sends the new commits to the
# same reviewer. A line that is not JSON does not count. With no transcript, the hook
# does not check. The copy of an old session at the top of a fork (fork-compact.sh) does
# not count.
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
if [ -n "$review" ] && [ -n "$transcript" ]; then
  skip=$(fork_lines "$(basename "$transcript" .jsonl)")
  last=$( (tail -n +"$((skip + 1))" "$transcript" 2>/dev/null |
    grep -E '"subagent_type":"reviewer"|"agentId"|"name":"SendMessage"' || true) | jq -Rrn '
    def at: try ((.timestamp // null) | if . == null then "now" else sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | floor end) catch null;
    reduce (inputs | fromjson? | objects) as $l ({ids: {}, agents: {}, t: null};
      if $l.type == "assistant" then
        reduce ($l.message.content[]? | objects | select(.type == "tool_use")) as $u (.;
          if ($u.name == "Agent" or $u.name == "Task") and $u.input.subagent_type? == "reviewer" then
            .ids[$u.id // ""] = true | .t = (($l | at) // .t)
            | if ($u.input.name? | type) == "string" then .agents[$u.input.name] = true else . end
          elif $u.name == "SendMessage" and (.agents[($u.input.to? // "") | tostring] // false) then
            .t = (($l | at) // .t)
          else . end)
      elif $l.type == "user" and ($l.toolUseResult | type) == "object"
        and ($l.toolUseResult.agentId | type) == "string" then
        .ids as $ids
        | if any($l.message.content[]? | objects; .type == "tool_result" and ($ids[.tool_use_id // ""] // false))
          then .agents[$l.toolUseResult.agentId] = true else . end
      else . end)
    | .t // "none"' 2>/dev/null) || last=none
  [ "$last" != now ] || last=$(date +%s)
  if ! [[ "$last" =~ ^[0-9]+$ ]]; then
    review_reason="no reviewer agent ran in this session. Yes pushes with no agent review."
    review_fix="no reviewer agent ran in this session. Start the reviewer agent (subagent_type reviewer) on the commit range of the branch, with the goal. Wait for its answer, then run the push again in a call of its own."
  elif [ -n "$made" ]; then
    review_reason="the call makes a commit before the push, and no review saw it. Yes pushes it with no agent review."
    review_fix="the call makes a commit before the push, and no review saw it. Make the commit in a call of its own. Send the new commit range to the same reviewer with SendMessage, or start a new reviewer on it. Wait for its answer, then run the push again in a call of its own."
  else
    reviewed "$rdir" "$last"
    case $? in
      0) ;;
      2)
        review_reason="the hook cannot find the repo of the push, so it cannot check the review. Yes pushes with no check."
        review_fix="the hook cannot find the repo of the push, so it cannot check the review. Run the push from the folder of the repo, or with git -C and a plain folder: no variable, no quote, and no --git-dir or --work-tree."
        ;;
      *)
        review_reason="the branch changed after the last review in this session. Yes pushes the new commits with no agent review."
        review_fix="the branch changed after the last review in this session. Send the commit range that no review saw to the same reviewer with SendMessage, or start a new reviewer on it. Wait for its answer, then run the push again in a call of its own."
        ;;
    esac
  fi
fi

# A push that needs no review gets no decision.
[ -n "$review_reason" ] || exit 0

# The policy of the folder of the push, or of a parent folder up to the top of the repo:
# the card folder can be a sub-folder. With no folder of the push, the cwd of the call.
dir=$rdir
[ -n "$dir" ] || dir=$cwd
[ -n "$dir" ] || dir=$PWD
top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || pass

at=$(cd -- "$dir" 2>/dev/null && pwd -P) || at=$top
top=$(cd -- "$top" && pwd -P)
while :; do
  policy=$( (push_policy "$at") 2>/dev/null) || { policy=""; pass; }
  if [ "$policy" != missing ] || [ "$at" = "$top" ] || [ "$at" = / ]; then break; fi
  at=$(dirname "$at")
done
pass
