#!/bin/zsh

set -o errexit
set -o nounset
set -o pipefail

# Give Renux the look of herdr-app: the graphite theme, Fira Code at the herdr-app size,
# no ligatures, the padding of the main-quiet layout. And no system notification, as the
# quiet-toast mod of main-quiet.
# The tabs go in the sidebar, under their session, and not in a strip above the panes:
# the strip took 52 px of height. Switch tabs with a sidebar click, ctrl+1..9 or ctrl+tab.
# A tab row shows the tab label (upstream Renux), else the title of its focused pane.
# tab-processes=false acts only on the strip: with tab-position=above, a tab shows its
# label or its focused pane, not the programs of all its panes.
# A ctrl+click on a path opens the file in a new pane with bin.symlink/renux-open: a
# markdown file rendered in Leaf, a picture or a .mmd diagram in picture-view, another
# file in Fresh. config/nix/home.nix installs them. The peek button, seen only for a slow
# file, reads "Open in renux-open". A PDF keeps the peek.
# settings.ini also keeps the state of Renux (hosts, recent folders), so this script sets
# only its own keys and keeps the other lines. A running Renux reads the file again when
# it changes.
#
# herdr-app draws Fira Code at 14 px with zoom 1.2: 16.8 px. Pango sizes are points, and
# 12.6 pt is 16.8 px at 96 dpi. herdr-app draws heavier strokes than Renux: the Medium
# face of Fira Code in Renux has about the same ink as the Regular face in herdr-app.
# On macOS, GTK takes a point as one logical pixel, and macOS draws heavier strokes: the
# Mac uses the Regular face at 16.8, as Rex.app does.
# On macOS, the Rex server of Rex.app listens in ~/Library/Application Support/rex, and a
# Renux started with no REX_RUNTIME_DIR wrote ~/.cache/rex for This Computer: point it at
# the Rex.app socket, and keep the other hosts.
font="Fira Code Medium 12.6"
local_url=""
if [[ "$(uname)" == Darwin ]]; then
  font="Fira Code 16.8"
  local_url="unix://$HOME/Library/Application Support/rex/server.sock"
fi
settings="${XDG_CONFIG_HOME:-$HOME/.config}/renux/settings.ini"
theme="${XDG_CONFIG_HOME:-$HOME/.config}/renux/themes/herdr-graphite"

mkdir -p "${settings:h}"
touch "$settings"

python3 -I - "$settings" "$local_url" \
  "theme=file:$theme" \
  "theme-follow-system=false" \
  "font=$font" \
  "ligatures=false" \
  "improve-contrast=false" \
  "selection-bg=$((16#394454))" \
  "selection-fg=$((16#d2d4d9))" \
  "padding-x=14" \
  "padding-y=12" \
  "tab-position=left" \
  "tab-processes=false" \
  "alerts=false" \
  "editor-command=renux-open view {line} {path}" <<'EOF'
import sys

path, local_url, pairs = sys.argv[1], sys.argv[2], [a.split("=", 1) for a in sys.argv[3:]]
lines = open(path).read().splitlines()
if "[renux]" not in lines:
    lines = ["[renux]"] + lines
start = lines.index("[renux]") + 1
end = next((i for i in range(start, len(lines)) if lines[i].startswith("[")), len(lines))
group = [l for l in lines[start:end] if l.split("=", 1)[0] not in dict(pairs)]
while group and group[-1] == "":
    group.pop()
group += [f"{k}={v}" for k, v in pairs]
lines[start:end] = group + ([""] if end < len(lines) else [])
if local_url:
    if "[hosts]" not in lines:
        lines += ["", "[hosts]"]
    start = lines.index("[hosts]") + 1
    after = range(start, len(lines))
    end = next((i for i in after if lines[i].startswith("[")), len(lines))
    keys = {l.split("=", 1)[0]: l.split("=", 1)[1] for l in lines[start:end] if "=" in l}
    # A list ends in ";": drop only the item after the last one, as an empty label in the
    # list is a host with no name and keeps its place.
    def items(key):
        values = keys.get(key, "").split(";")
        if values[-1] == "":
            values.pop()
        return values
    # A host with no label gets the name of its address, as Renux names it.
    def name(url):
        if url.startswith("unix://"):
            return "This Computer"
        return url.split("://")[-1].split("/")[0].split("@")[-1]
    urls = items("urls")
    labels = items("labels")[: len(urls)]
    labels += [name(u) for u in urls[len(labels):]]
    # Renux names a unix:// host This Computer: find it by its address, not its label.
    local = next((i for i, u in enumerate(urls) if u.startswith("unix://")), None)
    if local is None:
        labels, urls = ["This Computer"] + labels, [local_url] + urls
    else:
        urls[local] = local_url
    group = [l for l in lines[start:end] if l.split("=", 1)[0] not in ("labels", "urls")]
    group[:0] = [
        "labels=" + "".join(f"{l};" for l in labels),
        "urls=" + "".join(f"{u};" for u in urls),
    ]
    lines[start:end] = group
open(path, "w").write("\n".join(lines) + "\n")
EOF

echo "Set the Renux look in $settings"
