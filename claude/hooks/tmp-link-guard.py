#!/usr/bin/env python3
"""Stop hook: block a reply that links a file in a temporary folder.

A reboot clears /tmp on Linux and macOS, and macOS clears $TMPDIR after 3 days.
On 2026-11-17 a worker linked an example image in /tmp, the host rebooted during
the review, and the image was gone. A file shown to the user goes in
~/.cache/claude-shown/<task>/.

The hook looks only at link targets: the target of a markdown link and a bare
file:// URL. A path in a sentence or in backticks passes, so a reply can talk
about /tmp. The hook blocks one time: with stop_hook_active set, it passes.
Any error passes too: this hook must never stop a reply on its own fault.
"""
import json
import os
import re
import sys
from urllib.parse import unquote

ROOTS = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"]

LINK = re.compile(r"\]\(\s*(?:<([^>]+)>|([^)\s]+))")
FILE_URL = re.compile(r"file://[^\s)\]>`'\"]+")


def last_reply(path):
    """Return the last assistant text of the transcript at PATH."""
    text = None
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            if not isinstance(rec, dict) or rec.get("type") != "assistant":
                continue
            message = rec.get("message")
            content = message.get("content") if isinstance(message, dict) else None
            if not isinstance(content, list):
                continue
            parts = [b.get("text", "") for b in content
                     if isinstance(b, dict) and b.get("type") == "text"]
            joined = "\n".join(p for p in parts if p.strip())
            if joined.strip():
                text = joined
    return text


def roots():
    tmpdir = os.environ.get("TMPDIR", "").strip()
    extra = [tmpdir.rstrip("/") + "/"] if tmpdir.rstrip("/") else []
    return ROOTS + extra


def temp_paths(text):
    """Return each link target of TEXT in a temporary folder, one time each."""
    targets = [a or b for a, b in LINK.findall(text)] + FILE_URL.findall(text)
    found = []
    for target in targets:
        target = re.sub(r"^file://(localhost)?", "", target)
        path = unquote(re.split(r"[#?]", target, maxsplit=1)[0])
        in_temp = any(path == root.rstrip("/") or path.startswith(root) for root in roots())
        if in_temp and path not in found:
            found.append(path)
    return found


def main():
    payload = json.load(sys.stdin)
    if not isinstance(payload, dict) or payload.get("stop_hook_active"):
        return
    if "last_assistant_message" in payload:
        text = payload["last_assistant_message"]
    elif payload.get("transcript_path"):
        text = last_reply(payload["transcript_path"])
    else:
        text = None
    if not isinstance(text, str) or not text:
        return
    paths = temp_paths(text)
    if not paths:
        return
    reason = (
        "The reply links a file in a temporary folder. A reboot or the OS "
        "cleanup deletes the files in it, and the user can lose a file during the "
        "review: {}. Copy each file to "
        "~/.cache/claude-shown/<task>/, then send the reply again with the new "
        "links.".format(", ".join(paths))
    )
    print(json.dumps({"decision": "block", "reason": reason}))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
    sys.exit(0)
