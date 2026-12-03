#!/usr/bin/env python3
"""PreToolUse hook (Bash, Grep, Glob): refuse a search of the whole disk.

A search from / is slow, and it can read secret files. The deny rule `Bash(find / *)`
misses `sudo find /`, `cd / && find .`, `fd . /` and `rg --files /`. This hook reads the
Bash command and finds each search program at a command position: the start of a
command, after VAR=value words, after a prefix word (sudo, env, timeout, xargs...) and
its options, after `--` (rex run), in `bash -c '...'`, `$(...)` and backticks. Text in
single quotes, comments and heredoc bodies are not commands. It refuses find, fd,
fdfind, rg, ag, tree, `grep -r` and `ls -R` when a search path is /, or when the
search has no path and the shell is in /. A `cd` or `env -C` earlier in the command
moves the shell, but not out of a subshell. The hook also refuses the Grep and Glob
tools on / and a Glob pattern that starts at /.

Exit 2 refuses the call. A command that the hook cannot parse goes through: the hook
only stops the usual mistake. Known gaps: a search in a script (`python -c`, `perl -e`),
a path in a variable other than $HOME, a `$(...)` in the body of a heredoc, and du,
which only counts sizes. Python 3.8 or later (shlex splits at punctuation_chars from
3.8), no packages: it runs on Linux and macOS.
"""

import json
import os
import posixpath
import re
import shlex
import sys

PUNCTUATION = "();<>|&\n`"
SHELLS = {"bash", "sh", "zsh", "dash"}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
NUMBER = re.compile(r"^[0-9]+(\.[0-9]+)?[smhd]?$")
ROOTS = {"/", "//", "/*", "/.*", "/**"}
GLOB = re.compile(r"[*?\[{]")

# A prefix word runs the words after its options. The set holds the options that
# take a value.
PREFIXES = {
    "env": {"-u", "-C", "--unset", "--chdir"},
    "sudo": {"-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U",
             "--user", "--group", "--chdir", "--host", "--prompt", "--role",
             "--type", "--other-user", "--close-from", "--command-timeout"},
    "doas": {"-u", "-C"},
    "nice": {"-n", "--adjustment"},
    "ionice": {"-c", "-n", "-p", "--class", "--classdata"},
    "xargs": {"-n", "-I", "-L", "-P", "-d", "-E", "-s", "-a", "--max-args",
              "--max-procs", "--delimiter", "--arg-file"},
    "timeout": {"-s", "-k", "--signal", "--kill-after"},
    "stdbuf": {"-i", "-o", "-e"},
    "when-free": set(),
    "time": set(), "nohup": set(), "exec": set(), "command": set(),
    "builtin": set(), "!": set(), "{": set(), "do": set(), "then": set(),
    "else": set(), "if": set(), "elif": set(), "while": set(), "until": set(),
}


def base(word):
    return word.rsplit("/", 1)[-1]


HEREDOC = re.compile(r"(?<!<)<<(-?)[ \t]*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
COMMENT_START = " \t\n;&|()<>"


def drop_heredocs(command):
    """Remove the body of each heredoc: bash does not run it as a command."""
    lines, pending = [], []
    for line in command.split("\n"):
        if pending:
            strip_tabs, delimiter = pending[0]
            if (line.lstrip("\t") if strip_tabs else line) == delimiter:
                pending.pop(0)
            continue
        lines.append(line)
        for match in HEREDOC.finditer(line):
            pending.append((match.group(1) == "-", match.group(3)))
    return "\n".join(lines)


def closing(text, start):
    """The index of the `)` that closes the `$(` before START, or len(text)."""
    depth, i = 1, start
    while i < len(text):
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c == "'":
            end = text.find("'", i + 1)
            i = len(text) if end < 0 else end + 1
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return len(text)


def scan(command):
    """Read the quotes of COMMAND. Return (command with no comments, substitutions).

    A substitution is the command line of a `$(...)` or a backtick pair outside single
    quotes: bash runs it, also in double quotes. Text in single quotes is not a command.
    """
    text, out, subs, i, quoted = command, [], [], 0, False
    while i < len(text):
        c = text[i]
        if c == "\\":
            out.append(text[i:i + 2])
            i += 2
        elif c == "'" and not quoted:
            end = text.find("'", i + 1)
            end = len(text) - 1 if end < 0 else end
            out.append(text[i:end + 1])
            i = end + 1
        elif c == "#" and not quoted and (i == 0 or text[i - 1] in COMMENT_START):
            end = text.find("\n", i)
            i = len(text) if end < 0 else end
        elif text.startswith("$(", i):
            end = closing(text, i + 2)
            subs.append(text[i + 2:end])
            out.append(text[i:end + 1])
            i = end + 1
        elif c == "`":
            end = i + 1
            while end < len(text) and text[end] != "`":
                end += 2 if text[end] == "\\" else 1
            subs.append(text[i + 1:end])
            out.append(text[i:end + 1])
            i = end + 1
        else:
            if c == '"':
                quoted = not quoted
            out.append(c)
            i += 1
    return "".join(out), subs


def tokens(command):
    # A backslash and a newline join two lines.
    command = command.replace("\\\n", " ")
    lexer = shlex.shlex(command, posix=True, punctuation_chars=PUNCTUATION)
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    return list(lexer)


def is_operator(word):
    return bool(word) and all(c in PUNCTUATION for c in word)


def is_redirection(word):
    return any(c in word for c in "<>") and all(c in "<>&" for c in word)


def resolve(path, cwd):
    """The absolute path of PATH in CWD, or None when CWD is not known."""
    if path.startswith("~"):
        path = os.path.expanduser(path)
    if "$" in path:
        home = os.environ.get("HOME", "")
        path = path.replace("${HOME}", home).replace("$HOME", home)
    if not path.startswith("/"):
        if not cwd:
            return None
        path = posixpath.join(cwd, path)
    return posixpath.normpath(path)


def is_root(path, cwd):
    return resolve(path, cwd) in ROOTS


def parse(args, values):
    """Split ARGS into options [(name, value)] and positional words.

    VALUES holds the options that take a value: `-x` for a short option, `--name` for a
    long one. A short cluster such as `-rnA3` gives -r, -n and -A with the value 3.
    """
    options, positional, i = [], [], 0
    while i < len(args):
        arg = args[i]
        i += 1
        if arg == "--":
            positional.extend(args[i:])
            break
        if arg.startswith("--"):
            name, eq, value = arg.partition("=")
            if not eq and name in values and i < len(args):
                value = args[i]
                i += 1
            options.append((name, value))
        elif arg.startswith("-") and len(arg) > 1:
            for k, letter in enumerate(arg[1:]):
                name = "-" + letter
                if name in values:
                    value = arg[k + 2:]
                    if not value and i < len(args):
                        value = args[i]
                        i += 1
                    options.append((name, value))
                    break
                options.append((name, ""))
        else:
            positional.append(arg)
    return options, positional


def names(options):
    return {name for name, _ in options}


def check_find(args, cwd, piped):
    i = 0
    while i < len(args) and args[i] in ("-H", "-L", "-P") or (
        i < len(args) and args[i].startswith(("-D", "-O"))
    ):
        i += 2 if args[i] == "-D" else 1
    paths = []
    for arg in args[i:]:
        if arg.startswith(("-", "(", "!", ")")):
            break
        paths.append(arg)
    return any(is_root(p, cwd) for p in paths or ["."])


FD_VALUES = {
    "-e", "-E", "-t", "-d", "-S", "-j", "-c", "-o",
    "--extension", "--exclude", "--type", "--max-depth", "--min-depth",
    "--exact-depth", "--size", "--threads", "--color", "--owner", "--format",
    "--ignore-file", "--max-results", "--batch-size", "--changed-within",
    "--changed-before", "--base-directory", "--search-path", "--and",
    "--path-separator",
}


def check_fd(args, cwd, piped):
    # -x and -X run a command on each result: the words after them are that command.
    for stop in ("-x", "-X", "--exec", "--exec-batch"):
        if stop in args:
            args = args[:args.index(stop)]
    options, positional = parse(args, FD_VALUES)
    paths = positional[1:]
    paths += [v for n, v in options if n == "--search-path"]
    for name, value in options:
        if name == "--base-directory":
            cwd = resolve(value, cwd)
    return any(is_root(p, cwd) for p in paths or ["."])


RG_VALUES = {
    "-e", "-f", "-g", "-t", "-T", "-m", "-A", "-B", "-C", "-j", "-M", "-E", "-r",
    "-d",
    "--regexp", "--file", "--glob", "--iglob", "--type", "--type-not",
    "--max-count", "--after-context", "--before-context", "--context", "--threads",
    "--max-columns", "--encoding", "--max-depth", "--maxdepth", "--sort", "--sortr",
    "--replace", "--colors", "--color", "--pre", "--pre-glob", "--type-add",
    "--type-clear", "--ignore-file", "--path-separator", "--max-filesize",
    "--engine", "--dfa-size-limit", "--regex-size-limit", "--context-separator",
    "--field-match-separator", "--field-context-separator", "--hyperlink-format",
}
AG_VALUES = {
    "-A", "-B", "-C", "-G", "-g", "-m", "-p",
    "--after", "--before", "--context", "--file-search-regex", "--ignore",
    "--ignore-dir", "--depth", "--max-count", "--path-to-ignore", "--pager",
}
GREP_VALUES = {
    "-e", "-f", "-m", "-A", "-B", "-C", "-d", "-D",
    "--regexp", "--file", "--max-count", "--after-context", "--before-context",
    "--context", "--directories", "--devices", "--include", "--exclude",
    "--exclude-dir", "--exclude-from", "--label", "--group-separator",
}


def search_paths(options, positional, given_pattern, piped, cwd):
    """The paths of a grep-like search, or [] when it reads a pipe."""
    paths = positional if given_pattern else positional[1:]
    if paths:
        return paths
    return [] if piped else ["."]


def check_rg(args, cwd, piped):
    options, positional = parse(args, RG_VALUES)
    found = names(options)
    given = bool(found & {"-e", "-f", "--regexp", "--file", "--files", "--type-list"})
    if "--files" in found:
        piped = False
    paths = search_paths(options, positional, given, piped, cwd)
    return any(is_root(p, cwd) for p in paths)


def check_ag(args, cwd, piped):
    options, positional = parse(args, AG_VALUES)
    # -g lists the files whose name matches: it takes the place of the pattern.
    given = "-g" in names(options)
    paths = search_paths(options, positional, given, piped, cwd)
    return any(is_root(p, cwd) for p in paths)


def check_grep(args, cwd, piped):
    options, positional = parse(args, GREP_VALUES)
    found = names(options)
    recursive = bool(found & {"-r", "-R", "--recursive", "--dereference-recursive"})
    recursive = recursive or any(
        n in ("-d", "--directories") and v == "recurse" for n, v in options
    )
    if not recursive:
        return False
    given = bool(found & {"-e", "-f", "--regexp", "--file"})
    # grep -r with no file searches the folder, also after a pipe.
    paths = search_paths(options, positional, given, False, cwd)
    return any(is_root(p, cwd) for p in paths)


def check_ls(args, cwd, piped):
    options, positional = parse(
        args, {"-I", "-w", "-T", "--ignore", "--hide", "--width", "--tabsize"}
    )
    if not names(options) & {"-R", "--recursive"}:
        return False
    return any(is_root(p, cwd) for p in positional or ["."])


def check_tree(args, cwd, piped):
    options, positional = parse(
        args, {"-L", "-P", "-I", "-o", "-H", "--charset", "--filelimit",
               "--timefmt", "--sort"}
    )
    return any(is_root(p, cwd) for p in positional or ["."])


CHECKS = {
    "find": check_find, "fd": check_fd, "fdfind": check_fd, "rg": check_rg,
    "ag": check_ag, "grep": check_grep, "egrep": check_grep, "fgrep": check_grep,
    "ls": check_ls, "tree": check_tree,
}


# The options of a prefix word that set the folder of the command.
CHDIR = {"env": {"-C", "--chdir"}, "sudo": {"-D", "--chdir"}}


def program(segment, cwd):
    """Return (index of the program of SEGMENT after its prefix words, cwd), or None."""
    i = 0
    while i < len(segment):
        word = segment[i]
        name = base(word)
        if ASSIGNMENT.match(word):
            i += 1
        elif name == "rex":
            if "--" not in segment[i:]:
                return None
            i = segment.index("--", i) + 1
        elif name == "rex-starter":
            # rex-starter [--name NAME] BLOCK CMD
            i += 4 if segment[i + 1:i + 2] == ["--name"] else 2
        elif name == "command" and any(w in ("-v", "-V") for w in segment[i + 1:i + 3]):
            return None
        elif name in PREFIXES:
            values = PREFIXES[name]
            i += 1
            while i < len(segment) and segment[i].startswith("-"):
                option, eq, value = segment[i].partition("=")
                i += 1
                if option == "--":
                    break
                if option in values and not eq and i < len(segment):
                    value = segment[i]
                    i += 1
                if option in CHDIR.get(name, ()):
                    cwd = resolve(value, cwd)
            if name == "timeout" and i < len(segment) and NUMBER.match(segment[i]):
                i += 1
        else:
            return i, cwd
    return None


def find_search(command, cwd):
    """Return the first search of the whole disk in COMMAND, or None."""
    command, subs = scan(drop_heredocs(command))
    for inner in subs:
        found = find_search(inner, cwd)
        if found:
            return found
    words = tokens(command)
    segment, before, saved, k = [], None, [], 0
    while k <= len(words):
        word = words[k] if k < len(words) else None
        k += 1
        if word is not None and not is_operator(word):
            segment.append(word)
            continue
        if word is not None and is_redirection(word):
            # 2>/dev/null: the digit and the target file are not arguments.
            if segment and segment[-1].isdigit():
                segment.pop()
            if k < len(words) and not is_operator(words[k]):
                k += 1
            continue
        if segment:
            found, cwd = check_command(segment, cwd, before == "|")
            if found:
                return found
        segment, before = [], word
        # A cd in a subshell does not move the shell around it.
        for c in word or "":
            if c == "(":
                saved.append(cwd)
            elif c == ")":
                cwd = saved.pop() if saved else None
    return None


def check_command(segment, cwd, piped):
    """Check one command. Return (search of the whole disk or None, cwd after it)."""
    found = program(segment, cwd)
    if found is None:
        return None, cwd
    i, here = found
    name, args = base(segment[i]), segment[i + 1:]
    if name in ("cd", "pushd"):
        targets = [a for a in args if a == "-" or not a.startswith("-")]
        if not targets:
            return None, os.environ.get("HOME")
        if targets[0] == "-":
            # cd - goes back to a folder that the hook does not know.
            return None, None
        return None, resolve(targets[0], cwd)
    if name == "popd":
        return None, None
    if name in SHELLS:
        return shell_line(args, here), cwd
    if name in CHECKS and CHECKS[name](args, here, piped):
        words = " ".join(segment[i:i + 3])
        return (words if here != "/" else "{} (in /)".format(words)), cwd
    return None, cwd


def shell_line(args, cwd):
    """Check the shell line of `bash -o pipefail -c '...'`: the first word after the
    options."""
    has_c, i = False, 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            i += 1
            break
        if arg.startswith("--"):
            i += 1
        elif arg[:1] in "-+" and len(arg) > 1:
            has_c = has_c or (arg[0] == "-" and "c" in arg[1:])
            # -o and -O take an option name: -o pipefail, -euo pipefail.
            i += 2 if arg[-1] in "oO" else 1
        else:
            break
    return find_search(args[i], cwd) if has_c and i < len(args) else None


def check_tool(name, tool_input, cwd):
    folder = tool_input.get("path") or cwd
    if not isinstance(folder, str):
        folder = None
    if folder and is_root(folder, cwd):
        return "{} {}".format(name, folder)
    pattern = tool_input.get("pattern")
    if name != "Glob" or not isinstance(pattern, str):
        return None
    # The part of the pattern before its first glob is a folder of the search.
    static = []
    for part in pattern.split("/"):
        if GLOB.search(part):
            break
        static.append(part)
    else:
        return None
    prefix = "/".join(static)
    if pattern.startswith("/"):
        target = prefix or "/"
    elif folder:
        target = posixpath.join(folder, prefix)
    else:
        return None
    return "Glob {}".format(pattern) if is_root(target, cwd) else None


def main():
    try:
        data = json.load(sys.stdin)
        tool_name = data.get("tool_name")
        tool_input = data.get("tool_input") or {}
        cwd = data.get("cwd")
        cwd = cwd if isinstance(cwd, str) and cwd.startswith("/") else None
        if tool_name in ("Grep", "Glob"):
            found = check_tool(tool_name, tool_input, cwd)
        else:
            command = tool_input.get("command")
            if not isinstance(command, str):
                return 0
            found = find_search(command, cwd)
    except Exception:
        return 0
    if not found:
        return 0
    sys.stderr.write(
        "disk-search-guard: `{}` searches the whole disk. It is slow, and it can read "
        "secret files. Search the folder that holds the file, for example the repo, "
        "~/.config or /etc.\n".format(found)
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
