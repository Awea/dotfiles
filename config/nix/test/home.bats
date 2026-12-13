#!/usr/bin/env bats
# Tests of the home-manager configuration of config/nix, on the home path that it builds.
# The home path is the content of ~/.nix-profile after a switch.

setup() {
  command -v nix >/dev/null || skip "nix is not installed"
  REPO="$BATS_TEST_DIRNAME/../../.."
  if [ "$(uname)" = Darwin ]; then config="awea@mac"; else config=awea; fi
}

@test "the home path has the nix-direnv file that config/direnv/direnvrc sources" {
  # direnv from apt or brew has no use flake: nix-direnv gives it.
  # shellcheck disable=SC2016 # $HOME is text of the direnvrc line.
  rel=$(sed -n 's|^source \$HOME/\.nix-profile/||p' "$REPO/config/direnv/direnvrc")
  [ "$rel" = share/nix-direnv/direnvrc ]
  out=$(nix build "$REPO/config/nix#homeConfigurations.\"$config\".config.home.path" \
    --no-link --print-out-paths)
  [ -f "$out/$rel" ]
}
