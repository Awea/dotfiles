# The forge parts that forge-find and forge-pr share: the private settings, the repo and
# the host of the origin remote, the Forgejo host check, the token and the API errors.
# The caller defines say() and sets repo and host (empty for the origin remote).
# shellcheck shell=bash

# The private settings: KEY=value lines, read as text. The script trims the spaces, a CR, an
# `export ` and one pair of quotes. The last line of a key wins, and an env var wins over all.
# Sets config to the path of the file, for the messages.
forge_config() {
  local config_home env_hosts env_addr env_path line key value
  config_home=${XDG_CONFIG_HOME:-${HOME:+$HOME/.config}}
  config=${config_home:+$config_home/forge-find/config}
  env_hosts=${FORGE_FIND_FORGEJO_HOSTS:-} env_addr=${BAO_ADDR:-} env_path=${FORGE_FIND_BAO_PATH:-}
  if [ -n "$config" ] && [ -f "$config" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      case $line in *=*) ;; *) continue ;; esac
      key=$(forge_trim "${line%%=*}")
      key=$(forge_trim "${key#export }")
      value=$(forge_trim "${line#*=}")
      case $value in \"*\" | \'*\') value=${value:1:${#value}-2} ;; esac
      case $key in
        FORGE_FIND_FORGEJO_HOSTS) [ -n "$env_hosts" ] || FORGE_FIND_FORGEJO_HOSTS=$value ;;
        BAO_ADDR) [ -n "$env_addr" ] || BAO_ADDR=$value ;;
        FORGE_FIND_BAO_PATH) [ -n "$env_path" ] || FORGE_FIND_BAO_PATH=$value ;;
      esac
    done <"$config"
  fi
  config=${config:-~/.config/forge-find/config}
}

forge_trim() {
  local v=$1
  v=${v#"${v%%[![:space:]]*}"}
  printf '%s' "${v%"${v##*[![:space:]]}"}"
}

# The host and the repo of the origin remote, in the three URL forms:
# ssh://user@host:port/owner/repo.git, user@host:owner/repo.git and https://host/owner/repo.
# An -R or -H value (repo, host) wins. Exit 2 when one stays empty.
forge_origin() {
  local url rest origin_host origin_repo
  if [ -z "$repo" ] || [ -z "$host" ]; then
    url=$(git remote get-url origin 2>/dev/null || true)
    url=${url%/}
    url=${url%.git}
    case $url in
      *://*)
        rest=${url#*://}
        rest=${rest#*@}
        origin_host=${rest%%/*}
        origin_host=${origin_host%%:*}
        origin_repo=${rest#*/}
        ;;
      *:*)
        rest=${url#*@}
        origin_host=${rest%%:*}
        origin_repo=${rest#*:}
        ;;
      *) origin_host='' origin_repo='' ;;
    esac
    repo=${repo:-$origin_repo}
    host=${host:-$origin_host}
  fi
  if [ -z "$repo" ] || [ -z "$host" ]; then
    say "no origin remote here: give -R owner/repo and -H host"
    exit 2
  fi
}

# The token goes only to a known Forgejo host: an origin on another forge (GitLab, a plain
# ssh host) must not get it. Exit 2 for another host.
forge_check_host() {
  case " ${FORGE_FIND_FORGEJO_HOSTS:-} " in
    *" $host "*) ;;
    *)
      say "$host is not a known Forgejo host: add it to FORGE_FIND_FORGEJO_HOSTS, in the env or in $config"
      exit 2
      ;;
  esac
}

# Sets token: FORGEJO_ACCESS_TOKEN, else the field "token" of the bao secret
# FORGE_FIND_BAO_PATH at BAO_ADDR. With no bao on PATH, bao runs with nix. Exit 1 with no token.
forge_token() {
  local -a bao_args
  token=${FORGEJO_ACCESS_TOKEN:-}
  if [ -z "$token" ] && [ -n "${BAO_ADDR:-}" ]; then
    export BAO_ADDR
    bao_args=(kv get -field=token "${FORGE_FIND_BAO_PATH:-secret/forgejo/api-tokens/claude}")
    if command -v bao >/dev/null; then
      token=$(bao "${bao_args[@]}" </dev/null) || true
    elif command -v nix >/dev/null; then
      token=$(nix run nixpkgs#openbao -- "${bao_args[@]}" </dev/null) || true
    fi
  fi
  if [ -z "$token" ]; then
    if [ -n "${BAO_ADDR:-}" ]; then
      say "no Forgejo token: set FORGEJO_ACCESS_TOKEN, or log in to bao at $BAO_ADDR"
    else
      say "no Forgejo token: set FORGEJO_ACCESS_TOKEN, or set BAO_ADDR (in the env or in $config) and log in to bao"
    fi
    exit 1
  fi
}

# forge_curl URL [CURL ARGS...]: call the Forgejo API and set body to the reply. The token
# goes on stdin, so that ps does not show it. On an error, print the message of the forge
# and exit 1.
forge_curl() {
  local api=$1 message
  shift
  if ! body=$(printf 'Authorization: token %s\n' "$token" |
    curl -sS --fail-with-body -H @- -H 'Accept: application/json' "$@" "$api"); then
    message=$(jq -r '.message // empty' <<<"$body" 2>/dev/null || true)
    # An HTML error page of a proxy can be large: keep its first 300 bytes.
    say "${message:-${body:0:300}}"
    [ -n "$message$body" ] || say "the request to $host failed"
    exit 1
  fi
}
