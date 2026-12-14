#!/usr/bin/env bats
# Tests for claude/otel-env.sh: the Claude Code telemetry env of a host with a push password.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO/claude/otel-env.sh"

VARS="CLAUDE_CODE_ENABLE_TELEMETRY OTEL_METRICS_EXPORTER OTEL_EXPORTER_OTLP_PROTOCOL
  OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_METRICS_PROTOCOL
  OTEL_EXPORTER_OTLP_METRICS_ENDPOINT OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE
  OTEL_METRICS_INCLUDE_REPOSITORY OTEL_METRICS_INCLUDE_ACCOUNT_UUID OTEL_LOGS_EXPORTER
  OTEL_TRACES_EXPORTER"

setup() {
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H/.config/claude-usage"
}

give_password() { echo secret >"$H/.config/claude-usage/push-password"; }

# env_after SHELL: the telemetry vars after the shell sources the script, one NAME=VALUE
# line each, sorted. The vars of the bats process are removed first.
env_after() {
  local unset_args=() v
  for v in $VARS; do unset_args+=(-u "$v"); done
  env "${unset_args[@]}" HOME="$H" "$1" -c ". \"$SCRIPT\"; env" |
    grep -E '^(CLAUDE_CODE_ENABLE_TELEMETRY|OTEL_)' | sort
}

@test "a host with a push password gets the telemetry env of Claude Code" {
  give_password
  run env_after sh
  [ "$status" -eq 0 ]
  [ "$output" = "CLAUDE_CODE_ENABLE_TELEMETRY=1
OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://127.0.0.1:14318/v1/metrics
OTEL_EXPORTER_OTLP_METRICS_PROTOCOL=http/protobuf
OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE=cumulative
OTEL_METRICS_EXPORTER=otlp
OTEL_METRICS_INCLUDE_ACCOUNT_UUID=false
OTEL_METRICS_INCLUDE_REPOSITORY=true" ]
}

@test "zsh gets the same env as sh" {
  give_password
  [ "$(env_after zsh)" = "$(env_after sh)" ]
  [ -n "$(env_after zsh)" ]
}

@test "a host with no push password gets no telemetry env, also as the vault leader" {
  mkdir -p "$H/second-brain"
  hostname -s >"$H/second-brain/.vault-leader"
  [ -z "$(env_after sh)" ]
  rm -r "$H/.config/claude-usage"
  [ -z "$(env_after sh)" ]
}

@test "the script prints nothing and leaves no helper var" {
  give_password
  run env HOME="$H" sh -c ". \"$SCRIPT\"; set | grep -c '^_claude_otel' || true"
  [ "$output" = 0 ]
}

@test "zshenv sources the script" {
  grep -q 'claude/otel-env.sh' "$REPO/zsh/zshenv.symlink"
}
