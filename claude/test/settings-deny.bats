#!/usr/bin/env bats
# Tests for the deny rules of claude/settings.json: the generic secret rules and the
# rules against a search of the whole disk. The repo is public: no private path.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SETTINGS="$REPO/claude/settings.json"

# has RULE: the deny list holds RULE.
has() { jq -e --arg r "$1" '.permissions.deny | index($r) != null' "$SETTINGS" >/dev/null; }

@test "the deny list refuses a search of the whole disk" {
  has 'Bash(find / *)'
  has 'Bash(find /)'
}

@test "the deny list refuses to read a secret file at any path" {
  for f in .env '*.env' 'env.*.sh' '*.secret' '*.secret.*' 'secret/**' 'secrets/**' \
    'docker-compose.secrets.*' gcp-credentials.json imgproxy-pro.json appsignal-log-config.conf; do
    has "Read(//**/$f)" || { echo "no Read rule for $f"; return 1; }
  done
}

# claude also applies a Read rule to a file that a Bash command reads (cat, grep, sed).
@test "the deny list refuses to read the login file of a CLI" {
  for f in doctl/config.yaml gh/hosts.yml .aws/credentials; do
    has "Read(//**/$f)" || { echo "no Read rule for $f"; return 1; }
  done
}

@test "the deny list refuses cat and git secret on a secret file" {
  for f in '*.env' '*env.*.sh' '*.secret' '*.secret.*' '*docker-compose.secrets.*' \
    '*gcp-credentials.json' '*imgproxy-pro.json' '*appsignal-log-config.conf'; do
    has "Bash(cat $f)" || { echo "no cat rule for $f"; return 1; }
  done
  for r in 'git secret cat*' 'git secret reveal*' 'git-secret cat*' 'git-secret reveal*'; do
    has "Bash($r)" || { echo "no rule $r"; return 1; }
  done
}

@test "the settings hold no private path or host" {
  run grep -Eic 'anarcho|/home/|/Users/|\.workspace' "$SETTINGS"
  [ "$output" = 0 ]
}

# A list of autoMode with no "$defaults" replaces the default rules of claude.
@test "the autoMode lists keep the default rules" {
  run jq -e '.autoMode | to_entries | length > 0 and all(.value[0] == "$defaults")' "$SETTINGS"
  [ "$status" -eq 0 ]
}
