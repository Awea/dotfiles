#!/usr/bin/env python3
"""PreToolUse hook (Bash): refuse a git add or commit of a superpowers spec or plan.

Specs and plans stay local files under docs/superpowers/. On 2026-11-23 two
specs and plans reached main from a docs/superpowers/ folder below the root:
the .gitignore line `docs/superpowers/` matches only at the root (retro
2026-11-24 #10).

The hook reads each git call of the Bash command, in the folder of that call: the
cwd of the hook, then each `cd DIR` before the call, then the global options of git
such as -C. A path with a docs/superpowers/ folder at any depth is a spec or plan.
Exit 2 refuses the call when:

- `git add` or `git stage` adds a spec or plan: `git add --dry-run` with the same
  arguments tells the files it adds.
- `git commit` commits a spec or plan: a staged file, a tracked file that changed
  with -a, or a named path. A staged delete goes through: it removes a spec from the
  repo.

The hook also reads the shell line of `bash -c '...'`. A command that the hook
cannot parse goes through, and so does any error: the hook only stops the usual
mistake. The hook drops comments, heredoc bodies and redirects, and skips VAR=value
and prefix words such as env, when-free and then. Known gaps: `git commit --amend` of
a commit that holds a spec, an alias, a path in a shell variable, xargs, a git call
in `$(...)`, a prefix option with a value (`env -u FOO git add`), and a `<<WORD` in a
quoted string with no WORD line: the hook drops the lines after it. Python 3.8 or later, no packages: it runs on Linux and
macOS.
"""

import json
import os
import re
import shlex
import subprocess
import sys

PUNCTUATION = "();<>|&\n"
SHELLS = {"bash", "sh", "zsh", "dash"}
SPEC = re.compile(r"(^|/)docs/superpowers/")
# Global options of git with a value in the next word.
GIT_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"}
# Options of git commit with a value in the next word.
COMMIT_VALUE = {
    "-m", "--message", "-F", "--file", "-C", "--reuse-message", "-c",
    "--reedit-message", "--author", "--date", "-t", "--template", "--fixup",
    "--squash", "--cleanup", "--trailer", "--pathspec-from-file",
}
COMMIT_SHORT_VALUE = "mFCct"
INTERACTIVE = {"-p", "--patch", "-i", "--interactive", "-e", "--edit"}
# Words before a command that run the words after them, with their options.
PREFIXES = {
    "env", "time", "nohup", "exec", "command", "nice", "timeout", "when-free",
    "do", "then", "else", "!", "{",
}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
NUMBER = re.compile(r"^[0-9]+(\.[0-9]+)?[smhd]?$")
REDIRECT = re.compile(r"^&?[<>]+&?$")
HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?")


def base(word):
    return word.rsplit("/", 1)[-1]


def drop_heredocs(command):
    """Remove the body and the end line of each heredoc: the body is text, not shell."""
    lines, out, ends = command.split("\n"), [], []
    for line in lines:
        if ends:
            strip = line.lstrip("\t") if ends[0][1] else line
            if strip == ends[0][0]:
                ends.pop(0)
            continue
        out.append(line)
        for dash, word in HEREDOC.findall(line):
            ends.append((word, bool(dash)))
    return "\n".join(out)


def drop_comments(command):
    """Remove each unquoted # comment that starts a word, up to its newline."""
    out, quote, i = [], None, 0
    while i < len(command):
        c = command[i]
        if quote:
            if c == "\\" and quote == '"' and i + 1 < len(command):
                out.append(command[i:i + 2])
                i += 2
                continue
            if c == quote:
                quote = None
        elif c == "\\" and i + 1 < len(command):
            out.append(command[i:i + 2])
            i += 2
            continue
        elif c in "'\"":
            quote = c
        elif c == "#" and (i == 0 or command[i - 1] in " \t\n;&|()"):
            end = command.find("\n", i)
            if end < 0:
                break
            i = end
            continue
        out.append(c)
        i += 1
    return "".join(out)


def tokens(command):
    command = drop_comments(drop_heredocs(command.replace("\\\n", " ")))
    lexer = shlex.shlex(command, posix=True, punctuation_chars=PUNCTUATION)
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    words = []
    for word in lexer:
        # A redirect is not a word of the command: drop it, its target and its
        # file descriptor (2>&1, 2>/dev/null, >log, &>log).
        if REDIRECT.match(word):
            if words and words[-1].isdigit():
                words.pop()
            lexer.get_token()
            continue
        words.append(word)
    return words


def segments(words):
    """Split the words at the control operators: ; && || | ( ) and newlines."""
    segment = []
    for word in words:
        if word and all(c in PUNCTUATION for c in word):
            if segment:
                yield segment
            segment = []
        else:
            segment.append(word)
    if segment:
        yield segment


def git(cwd, globals_, *args):
    """Run git in CWD with the global options GLOBALS_. Return its output, or None."""
    try:
        done = subprocess.run(
            ["git", "-c", "core.quotePath=false", *globals_, *args],
            cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout if done.returncode == 0 else None


def specs(paths):
    return [p for p in paths if SPEC.search(p)]


def names(output):
    return [p for p in (output or "").split("\0") if p]


def added(cwd, globals_, args):
    """The specs and plans that `git add ARGS` adds."""
    if any(a in INTERACTIVE for a in args):
        return []
    out = git(cwd, globals_, "add", "--dry-run", *args)
    paths = []
    for line in (out or "").splitlines():
        if line.startswith("add '") and line.endswith("'"):
            paths.append(line[5:-1])
    return specs(paths)


def committed(cwd, globals_, args):
    """The specs and plans that `git commit ARGS` commits."""
    every, include, paths, i = False, False, [], 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            paths += args[i + 1:]
            break
        if arg in ("-a", "--all"):
            every = True
        elif arg in ("-i", "--include"):
            include = True
        elif arg in COMMIT_VALUE:
            i += 1
        elif arg.startswith("--"):
            pass
        elif arg.startswith("-") and len(arg) > 1:
            for j, c in enumerate(arg[1:], start=1):
                if c == "a":
                    every = True
                elif c == "i":
                    include = True
                if c in COMMIT_SHORT_VALUE:
                    if j == len(arg) - 1:
                        i += 1
                    break
        else:
            paths.append(arg)
        i += 1
    found = []
    if not paths or include:
        found += names(git(cwd, globals_, "diff", "--cached", "--name-only", "-z",
                           "--diff-filter=ACMRT"))
    if every:
        found += names(git(cwd, globals_, "diff", "--name-only", "-z", "--diff-filter=MT"))
    if paths:
        # The first commit has no HEAD: compare with the empty tree.
        head = "HEAD" if git(cwd, globals_, "rev-parse", "--verify", "-q", "HEAD") \
            else (git(cwd, globals_, "hash-object", "-t", "tree", "--stdin") or "").strip()
        found += names(git(cwd, globals_, "diff", "--cached", head, "--name-only", "-z",
                           "--diff-filter=ACMRT", "--", *paths))
        found += names(git(cwd, globals_, "diff", head, "--name-only", "-z",
                           "--diff-filter=ACMRT", "--", *paths))
    return specs(sorted(set(found)))


def git_call(segment, cwd):
    """For a git add or commit SEGMENT, return its folder, globals, subcommand, args."""
    if not segment or base(segment[0]) != "git":
        return None
    i, globals_ = 1, []
    while i < len(segment) and segment[i].startswith("-"):
        globals_.append(segment[i])
        if segment[i] in GIT_VALUE and i + 1 < len(segment):
            globals_.append(segment[i + 1])
            i += 1
        i += 1
    if i >= len(segment) or segment[i] not in ("add", "stage", "commit"):
        return None
    return cwd, globals_, segment[i], segment[i + 1:]


def program(segment):
    """Drop the VAR=value words and the prefix words with their options."""
    i = 0
    while i < len(segment):
        if ASSIGNMENT.match(segment[i]):
            i += 1
        elif base(segment[i]) in PREFIXES:
            i += 1
            while i < len(segment) and (
                segment[i].startswith("-") or NUMBER.match(segment[i])
                or ASSIGNMENT.match(segment[i])
            ):
                i += 1
        else:
            break
    return segment[i:]


def find_specs(command, cwd):
    """Return the specs and plans that COMMAND adds or commits."""
    found = []
    for segment in segments(tokens(command)):
        segment = program(segment)
        if not segment:
            continue
        if segment[0] == "cd":
            target = segment[1] if len(segment) > 1 else os.path.expanduser("~")
            cwd = os.path.normpath(os.path.join(cwd, os.path.expanduser(target)))
            continue
        if base(segment[0]) in SHELLS:
            args = segment[1:]
            for k, arg in enumerate(args):
                if arg.startswith("-") and not arg.startswith("--") and "c" in arg:
                    if k + 1 < len(args):
                        found += find_specs(args[k + 1], cwd)
                    break
            continue
        call = git_call(segment, cwd)
        if not call:
            continue
        where, globals_, sub, args = call
        if sub == "commit":
            found += committed(where, globals_, args)
        else:
            found += added(where, globals_, args)
    return found


def main():
    try:
        data = json.load(sys.stdin)
        command = data.get("tool_input", {}).get("command")
        if not isinstance(command, str) or "git" not in command:
            return 0
        if not re.search(r"\b(add|stage|commit)\b", command):
            return 0
        cwd = data.get("cwd") or os.getcwd()
        found = list(dict.fromkeys(find_specs(command, cwd)))
    except Exception:
        return 0
    if not found:
        return 0
    sys.stderr.write(
        "superpowers-commit-guard: this command adds or commits a superpowers spec "
        "or plan: {}. Specs and plans stay local files. Unstage them with "
        "`git restore --staged <path>`. When the repo does not ignore them, add "
        "`**/docs/superpowers/` to .gitignore in a separate commit: "
        "`docs/superpowers/` matches only at the root.\n".format(", ".join(found))
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
