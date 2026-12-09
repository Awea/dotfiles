#!/usr/bin/env bats
# Tests for claude/otel-env.sh: the Claude Code telemetry env of the vault leader host.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO/claude/otel-env.sh"

VARS="CLAUDE_CODE_ENABLE_TELEMETRY OTEL_METRICS_EXPORTER OTEL_EXPORTER_OTLP_PROTOCOL
  OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_METRICS_PROTOCOL
  OTEL_EXPORTER_OTLP_METRICS_ENDPOINT OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE
  OTEL_METRICS_INCLUDE_REPOSITORY OTEL_METRICS_INCLUDE_ACCOUNT_UUID OTEL_LOGS_EXPORTER
  OTEL_TRACES_EXPORTER"

# A fake host name: hostname (Linux) and scutil (macOS) print "leaderhost".
setup() {
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H/second-brain" "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho leaderhost\n' >"$BATS_TEST_TMPDIR/bin/hostname"
  printf '#!/bin/sh\necho leaderhost\n' >"$BATS_TEST_TMPDIR/bin/scutil"
  chmod +x "$BATS_TEST_TMPDIR/bin/hostname" "$BATS_TEST_TMPDIR/bin/scutil"
}

# env_after SHELL: the telemetry vars after the shell sources the script, one NAME=VALUE
# line each, sorted. The vars of the bats process are removed first.
env_after() {
  local unset_args=() v
  for v in $VARS; do unset_args+=(-u "$v"); done
  env "${unset_args[@]}" HOME="$H" PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$1" -c ". \"$SCRIPT\"; env" |
    grep -E '^(CLAUDE_CODE_ENABLE_TELEMETRY|OTEL_)' | sort
}

@test "the leader host gets the telemetry env of Claude Code" {
  echo leaderhost >"$H/second-brain/.vault-leader"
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
  echo leaderhost >"$H/second-brain/.vault-leader"
  [ "$(env_after zsh)" = "$(env_after sh)" ]
  [ -n "$(env_after zsh)" ]
}

@test "another host, none or no vault gets no telemetry env" {
  echo otherhost >"$H/second-brain/.vault-leader"
  [ -z "$(env_after sh)" ]
  echo none >"$H/second-brain/.vault-leader"
  [ -z "$(env_after sh)" ]
  rm "$H/second-brain/.vault-leader"
  [ -z "$(env_after sh)" ]
  rm -r "$H/second-brain"
  [ -z "$(env_after sh)" ]
}

@test "the script prints nothing and leaves no helper var" {
  echo leaderhost >"$H/second-brain/.vault-leader"
  run env HOME="$H" PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh -c ". \"$SCRIPT\"; set | grep -c '^_claude_otel' || true"
  [ "$output" = 0 ]
}

@test "zshenv sources the script" {
  grep -q 'claude/otel-env.sh' "$REPO/zsh/zshenv.symlink"
}
