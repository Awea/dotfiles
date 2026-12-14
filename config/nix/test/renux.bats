#!/usr/bin/env bats
# Tests of the Renux package of config/nix/renux.nix, on its build result.
# Run: nix build ./config/nix#renux -o OUT && RENUX_OUT=OUT bats config/nix/test/

setup() {
  [ -n "${RENUX_OUT:-}" ] || skip "RENUX_OUT is not set: build ./config/nix#renux first"
}

@test "renux runs with REX_RUNTIME_DIR of the Rex.app server on macOS" {
  [ "$(uname)" = Darwin ] || skip "macOS only"
  grep -qF 'Library/Application Support/rex' "$RENUX_OUT/bin/renux"
  # $HOME is read when renux starts, not when it is built.
  grep -qF '$HOME/Library/Application Support/rex' "$RENUX_OUT/bin/renux"
}

@test "renux redraws the whole window on macOS, and the user can turn it off" {
  [ "$(uname)" = Darwin ] || skip "macOS only"
  # An empty GSK_DEBUG turns it off: the - keeps an empty value.
  grep -qF 'export GSK_DEBUG="${GSK_DEBUG-full-redraw}"' "$RENUX_OUT/bin/renux"
}

@test "Renux.app runs the wrapped renux, with a PATH that finds rex" {
  [ "$(uname)" = Darwin ] || skip "macOS only"
  app="$RENUX_OUT/Applications/Renux.app/Contents"
  [ -x "$app/MacOS/Renux" ]
  [ -f "$app/Resources/renux.icns" ]
  grep -qF '<string>dev.renux</string>' "$app/Info.plist"
  for d in .local/bin .bin .nix-profile/bin; do grep -qF "\$HOME/$d" "$app/Resources/launch"; done
  grep -qF "$(readlink -f "$RENUX_OUT")/bin/renux" "$app/Resources/launch"
}

@test "Renux.app has a native program, so Spotlight lists it" {
  [ "$(uname)" = Darwin ] || skip "macOS only"
  # Spotlight did not list the app while its program was a shell script: it gave the app
  # no CPU type. A small Mach-O program runs the launch script.
  app="$RENUX_OUT/Applications/Renux.app/Contents"
  file "$app/MacOS/Renux" | grep -qF 'Mach-O 64-bit executable'
  grep -qaF "$(readlink -f "$RENUX_OUT")/Applications/Renux.app/Contents/Resources/launch" "$app/MacOS/Renux"
}

@test "the Linux package has its desktop entry and its GSettings schemas" {
  [ "$(uname)" = Linux ] || skip "Linux only"
  [ -f "$RENUX_OUT/share/applications/dev.renux.desktop" ]
  grep -qF XDG_DATA_DIRS "$RENUX_OUT/bin/renux"
}

@test "the package applies each patch of renux/patches" {
  # block-link.patch adds the renux://block/ links: the binary has this text only when
  # the patches are in.
  grep -qaF 'renux://block/' "$RENUX_OUT/bin/.renux-wrapped"
}
