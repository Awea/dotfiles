# shellcheck shell=bash
# Board resources: map a folder to its board, and find the files of a board.
# Config: $BOARD_RESOURCES_HOME/<board>/{roots,databases,nomad,tzkt,notebooks,mcp.json,settings.json},
# and settings.read.json: the read rules of a triage or read worker (board-orchestrator).
# private-words: the private names of a board, besides its folder name, that a push of the
# dotfiles must not add (git/hooks/pre-push).
# The config names private projects, so it stays out of the dotfiles. It is in the vault,
# which syncs it to each machine: $OBSIDIAN_VAULT_PATH/_board-resources. With no
# OBSIDIAN_VAULT_PATH (a Claude or a key that Rex started), or one that is not a folder
# (the vault moved after the start of the Claude), the vault is the vault folder
# of this OS from claude/vault-path.sh, when it exists. With no vault, the config is in
# ~/.config/board-resources.

# default_home: the config folder when BOARD_RESOURCES_HOME is not set.
default_home() {
  local vault=${OBSIDIAN_VAULT_PATH:-} dir
  # A Claude keeps the env of its start: after a move of the vault, its OBSIDIAN_VAULT_PATH
  # names a folder that is gone.
  [ -d "$vault" ] || vault=""
  if [ -z "$vault" ]; then
    dir=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    # shellcheck source=../claude/vault-path.sh source-path=SCRIPTDIR
    vault=$(OBSIDIAN_VAULT_PATH="" && . "$dir/../claude/vault-path.sh" && printf '%s' "$OBSIDIAN_VAULT_PATH")
    [ -d "$vault" ] || vault=""
  fi
  if [ -n "$vault" ]; then
    printf '%s\n' "$vault/_board-resources"
  else
    printf '%s\n' "$HOME/.config/board-resources"
  fi
}

BOARD_RESOURCES_HOME="${BOARD_RESOURCES_HOME:-$(default_home)}"

# expand_path PATH: PATH with a leading ~ replaced by $HOME.
expand_path() {
  # shellcheck disable=SC2088 # A literal ~ in the config.
  case $1 in
    '~') printf '%s\n' "$HOME" ;;
    '~/'*) printf '%s\n' "$HOME/${1#'~/'}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# real_dir DIR: the real path of the folder DIR. Exit 1 when it is not a folder.
real_dir() {
  (cd -- "$1" 2>/dev/null && pwd -P)
}

# board_of DIR: print the board of DIR. Exit 1 when no board holds DIR. A root that holds
# DIR wins. Else, in a git worktree outside the roots, the board of its main repo: the
# folder of the git common dir (its parent for a .git folder). The claude wrapper runs
# it at each start: it runs git only when no root holds DIR.
board_of() {
  local dir common
  dir=$(real_dir "$1") || return 1
  board_of_real "$dir" && return 0
  common=$(cd -- "$dir" && git rev-parse --git-common-dir 2>/dev/null) || return 1
  common=$(cd -- "$dir" && real_dir "$common") || return 1
  [ "${common##*/}" != .git ] || common=${common%/.git}
  [ "$common" != "$dir" ] || return 1
  board_of_real "$common"
}

# board_of_real DIR: print the board whose root holds the real path DIR (the longest root
# wins). Exit 1 when no root holds DIR. It resolves each root line once (a glob root: only
# its parent folder), not each folder that the glob matches.
board_of_real() {
  local dir=$1 roots board line root parent pattern real rest part match best="" best_len=0
  for roots in "$BOARD_RESOURCES_HOME"/*/roots; do
    [ -f "$roots" ] || continue
    board=${roots%/roots}
    board=${board##*/}
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in '' | '#'*) continue ;; esac
      # shellcheck disable=SC2088 # A literal ~ in the config.
      case $line in '~') root=$HOME ;; '~/'*) root="$HOME/${line#'~/'}" ;; *) root=$line ;; esac
      pattern=${root##*/}
      case $pattern in
        *[*?[]*)
          # A glob on the last part: DIR must be under the real parent, in a folder whose
          # name matches the glob.
          parent=${root%/*}
          real=$(real_dir "${parent:-/}") || continue
          rest=${dir#"$real"/}
          [ "$rest" != "$dir" ] || continue
          part=${rest%%/*}
          # shellcheck disable=SC2053 # The glob of the config.
          [[ $part == $pattern ]] || continue
          match="$real/$part"
          ;;
        *)
          match=$(real_dir "$root") || continue
          [ "$dir" = "$match" ] || [ "${dir#"$match"/}" != "$dir" ] || continue
          ;;
      esac
      if [ "${#match}" -gt "$best_len" ]; then
        best=$board best_len=${#match}
      fi
    done <"$roots"
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

# board_file BOARD NAME: print the path of the file NAME of BOARD. Exit 1 when it does not
# exist.
board_file() {
  local f="$BOARD_RESOURCES_HOME/$1/$2"
  [ -f "$f" ] || return 1
  printf '%s\n' "$f"
}

# board_notebooks BOARD: print the notebooks folder of BOARD. Exit 1 when it has none.
board_notebooks() {
  local f line
  f=$(board_file "$1" notebooks) || return 1
  line=$(grep -vE '^[[:space:]]*(#|$)' "$f" | head -n 1) || return 1
  [ -n "$line" ] || return 1
  expand_path "$line"
}

# with_timeout SECS CMD...: run CMD, stop it and its children with TERM after SECS
# seconds, and with KILL WITH_TIMEOUT_KILL_AFTER whole seconds later (5, as mcp-keep) when
# CMD ignores the TERM. Exit 124 on a time-out, else the exit of CMD. Pure bash: macOS
# has no timeout command. The caller must not ignore TERM: the watcher then can miss the
# TERM of a fast CMD and give 124 after SECS.
with_timeout() {
  local secs=$1 pid watcher status=0 w=0 m=${-//[^m]/}
  shift
  # Job control puts CMD in its own process group: the TERM also stops its children, so
  # no child keeps an output pipe open.
  set -m
  "$@" &
  pid=$!
  [ -n "$m" ] || set +m
  # The watcher kills its sleep when it gets TERM, so no sleep keeps an output open. Once
  # the time is up, it ignores TERM and exits 1: CMD can end from the TERM of the watcher
  # before the watcher exits, and a child of CMD can ignore the TERM and live on.
  (
    fired=0
    trap '[ "$fired" -eq 1 ] || { kill "$s" 2>/dev/null; exit 0; }' TERM
    sleep "$secs" &
    s=$!
    wait "$s"
    fired=1
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
    n=$((${WITH_TIMEOUT_KILL_AFTER:-5} * 20))
    while [ "$n" -gt 0 ] && { kill -0 -- "-$pid" || kill -0 "$pid"; } 2>/dev/null; do
      sleep 0.05
      n=$((n - 1))
    done
    [ "$n" -gt 0 ] || kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
    exit 1
  ) >/dev/null 2>&1 &
  watcher=$!
  wait "$pid" || status=$?
  kill -TERM "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || w=$?
  if [ "$w" -eq 1 ]; then return 124; fi
  return "$status"
}
