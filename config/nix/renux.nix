# Renux, the Rex client of both hosts (https://github.com/zenodea/renux), with our patches
# of renux/patches, applied in name order. flake.nix pins the source (the renux input) and
# the Ghostty that its build reads (the renux-ghostty input). This follows the renux
# package of the upstream flake.nix, which builds only for Linux, and adds the Mac.
#
# Our changes to Renux, in renux/patches: a ctrl+click on a text file or a picture link
# opens the editor-command (renux-open) at once, a ctrl+click on a folder link opens a
# shell in that folder in a new pane below, the pane title has the size of the tab label
# and does not repeat the tab name, and the sidebar shows the sentence of an agent
# (rex-summary) and its state as an emoji: ✅ for a finished agent until you look at its
# pane, then 💤. A long sentence ends in an ellipsis: else the sidebar gets wider and the
# panes change size. A click on a pane title copies the pane ID, for an agent that reads
# the pane with rex capture. A ctrl+click on a renux://block/ID link shows the pane of
# that block. A ctrl+click on a web link opens it at once, also in a Claude Code pane,
# which waits 500 ms for a double-click before it opens a link itself. The wheel over a
# program on the whole screen that does not take the mouse, such as less, sends arrow
# keys: Rex drops the wheel there. A drag tells Rex that its button is held, as a terminal
# tells a program that takes the mouse. The eye lists a pane when its program or its
# status is an agent: Leaf reports a status for the command palette but is not an agent.
# The current sidebar row has an accent tint, a left accent bar and a bold title, as the
# faint grey tint did not stand out. The subtext of an agent row, such as Done, is 0.9em:
# at 0.86em the GTK renderer cut the top of its letters. An OSC 52 copy goes on the
# clipboard again when GTK loses it: Claude Code also copies with xclip, and when xclip
# and Renux take the clipboard in the same millisecond, GTK 4.22 answers no paste. A
# sidebar tab row shows the state emoji, the sentence and the time of the agent of the
# tab, as the eye shows them: the most urgent state wins when the tab has more than one
# agent. A tab that an agent started (rex-starter: rex-job, rex-resource or the rex run of
# the agent) shows indented under the tab of that agent, also from another session. It
# goes back to its own session when that tab is gone or its session is folded. An agent
# that ended its turn shows Done, also while a background shell or subagent of it runs:
# the record "turn" of claude/hooks/turn-status.sh counts over the working records. The
# eye of a pane title watches the command of the pane: the sidebar shows 👀 while it runs,
# then ✅ or ❌ until you look at the pane, from the record "watch" of zsh/pane-watch.zsh,
# with no desktop notification. The eye of a pane of an SSH host puts the flag file on that
# host over ssh, and the hook tells each Renux when the watched command starts. On a tab
# row, a worker in its turn shows over 👀, and 👀 shows over a worker at rest. An ssh://
# host on a Mac gets online: Rex there gives its socket path as Application%20Support.
# Upstream Renux refuses a path with a %, so the host stays offline with no log line. Only
# the focused pane of the active window puts an OSC 52 copy on the clipboard: a worker in a
# tab at the back or a pane on the Mac no longer replaces the copy of the user.
#
# Linux: Nix programs find the GPU drivers in /run/opengl-driver (targets.genericLinux.gpu
# in home.nix), as the old build in ~/.local did.
#
# macOS (tested on 2026-12-03): build.zig links no fontconfig, poppler or wayland there.
# Zig takes its search paths from the NIX_ variables and does not look for the Apple SDK,
# so preBuild gives it the frameworks and libobjc of the SDK. Renux looks for the local
# Rex server in REX_RUNTIME_DIR, else in the GLib runtime folder (~/.cache/rex), but the
# Rex.app server listens in ~/Library/Application Support/rex. Renux.app opens it from
# Spotlight and the Dock: an app from launchd gets only /usr/bin:/bin:/usr/sbin:/sbin, so
# its launch script puts the folder of rex first in PATH. Renux runs rex itself. The
# shell of a pane, where renux-open runs, has the PATH of the zsh startup files. GTK 4.22
# on macOS left holes in the window after a partial redraw, so renux redraws the whole
# window on each frame (GSK_DEBUG=full-redraw), for more CPU. GSK_DEBUG= turns it off.
{
  lib,
  stdenv,
  callPackage,
  zig_0_17,
  pkg-config,
  wrapGAppsHook4,
  makeShellWrapper,
  libicns,
  gtk4,
  libadwaita,
  librsvg,
  poppler,
  libepoxy,
  fontconfig,
  src,
  ghostty,
  patchesDir,
}:
let
  # attrNames gives the names in name order.
  patchFiles = lib.filter (lib.hasSuffix ".patch") (builtins.attrNames (builtins.readDir patchesDir));
  # The version of build.zig.zon, as the upstream flake.nix reads it.
  zonVersion = builtins.head (
    builtins.match ".*\n    \\.version = \"([^\"]+)\".*" (builtins.readFile (src + "/build.zig.zon"))
  );
in
stdenv.mkDerivation {
  pname = "renux";
  version = "${zonVersion}-${builtins.substring 0 7 src.rev}";
  inherit src;

  patches = map (f: patchesDir + "/${f}") patchFiles;

  postPatch = ''
    mkdir -p third_party
    rm -rf third_party/ghostty
    ln -s ${ghostty} third_party/ghostty
  '';

  nativeBuildInputs = [
    zig_0_17
    pkg-config
    # The shell wrapper: the binary one has no --run, and REX_RUNTIME_DIR needs the
    # HOME of the user who starts Renux.
    (wrapGAppsHook4.override { makeWrapper = makeShellWrapper; })
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ libicns ];
  buildInputs = [
    gtk4
    libadwaita
    librsvg
    libepoxy
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    poppler
    fontconfig
  ];

  # Ghostty's package set also has the gobject bindings that build.zig.zon names.
  zigBuildFlags = [
    "--system"
    "${callPackage (ghostty + "/deps/packages.nix") { }}"
    "-Doptimize=ReleaseFast"
  ];

  preBuild = lib.optionalString stdenv.hostPlatform.isDarwin ''
    export NIX_CFLAGS_COMPILE="$NIX_CFLAGS_COMPILE -iframework $SDKROOT/System/Library/Frameworks"
    export NIX_LDFLAGS="$NIX_LDFLAGS -L$SDKROOT/usr/lib"
  '';

  preFixup = lib.optionalString stdenv.hostPlatform.isDarwin ''
    gappsWrapperArgs+=(--run 'export REX_RUNTIME_DIR="''${REX_RUNTIME_DIR:-$HOME/Library/Application Support/rex}"')
    gappsWrapperArgs+=(--run 'export GSK_DEBUG="''${GSK_DEBUG-full-redraw}"')
  '';

  postInstall = lib.optionalString stdenv.hostPlatform.isDarwin ''
    app=$out/Applications/Renux.app/Contents
    mkdir -p $app/MacOS $app/Resources
    png2icns $app/Resources/renux.icns $out/share/icons/hicolor/512x512/apps/dev.renux.png
    cat > $app/Info.plist <<EOF
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleName</key><string>Renux</string>
      <key>CFBundleDisplayName</key><string>Renux</string>
      <key>CFBundleIdentifier</key><string>dev.renux</string>
      <key>CFBundleExecutable</key><string>Renux</string>
      <key>CFBundleIconFile</key><string>renux</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>${zonVersion}</string>
      <key>NSHighResolutionCapable</key><true/>
    </dict>
    </plist>
    EOF
    cat > $app/Resources/launch <<EOF
    #!/bin/sh
    export PATH="\$HOME/.local/bin:\$HOME/.bin:\$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:\$PATH"
    exec $out/bin/renux "\$@"
    EOF
    chmod +x $app/Resources/launch
    # Spotlight does not list an app whose program is a script (it gets no CPU type), so
    # the program of the app is a small Mach-O that runs the launch script.
    cat > launch.c <<EOF
    #include <unistd.h>
    int main(int argc, char **argv) {
      (void)argc;
      argv[0] = "$app/Resources/launch";
      execv(argv[0], argv);
      return 127;
    }
    EOF
    $CC -O2 -o $app/MacOS/Renux launch.c
  '';

  meta = {
    description = "Native client for Rex, with our patches";
    homepage = "https://github.com/zenodea/renux";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
    mainProgram = "renux";
  };
}
