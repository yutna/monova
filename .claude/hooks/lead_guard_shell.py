"""Shell parsing for the lead_guard hook (protocol §3 and §10).

Reads one Bash tool command on standard input and prints NUL-separated
pairs of a kind and a word for .claude/hooks/lead_guard:

    redirect <target>   a file that an output redirect writes
    write <word>        a word of a command that writes files
    generator <name>    a generator or a dependency change
    fallback <reason>   the command cannot be read the way the shell would
    end                 the output is complete; always the last pair

Tokens come from Python's shlex in POSIX mode with punctuation
characters, so a quoted string stays one word and a quoted `>` is not a
redirect. Heredoc bodies are data. A script handed to a shell (`sh -c`,
`eval`, or a heredoc fed to a shell) is parsed as a command too, so the
guard stays as strict for real redirects and real writes.
"""

import io
import os
import re
import shlex
import sys

PUNCTUATION = ";&|()<>"
WHITESPACE = " \t\r\n"
# Longest first, so a run such as `>&` or `;;&` is one operator.
OPERATORS = (
    ";;&", "&>>", "<<<",
    "&&", "||", "|&", ";;", ";&", ">>", ">|", "&>", ">&", "<<", "<>", "<&",
    ";", "&", "|", "(", ")", ">", "<",
)
SEPARATORS = {";;&", "&&", "||", "|&", ";;", ";&", ";", "&", "|", "(", ")"}
OUTPUT_REDIRECTS = {">", ">>", ">|", "&>", "&>>", "<>", ">&"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
# Commands that may write any of their operands.
WRITE_COMMANDS = {"tee", "truncate", "mv", "rm", "patch", "cp", "install", "ln"}
# Commands that write only their target operand.
TARGET_COMMANDS = {"cp", "install", "ln"}
GIT_OPTIONS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}
MAX_DEPTH = 4

ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\+?=")
FILE_DESCRIPTOR = re.compile(r"[0-9]+")
SHELL_COMMAND_OPTION = re.compile(r"-[A-Za-z]*c[A-Za-z]*")
SED_IN_PLACE = re.compile(r"-[A-Za-z]*i|--in-place")
PERL_IN_PLACE = re.compile(r"-[a-z]*i")
TARGET_DIRECTORY = re.compile(r"--target-directory|-[^-]*t")


class Unreadable(Exception):
    """The command cannot be tokenised the way the shell would."""


class Token:
    __slots__ = ("value", "operator", "quoted", "glued")

    def __init__(self, value, operator=False, quoted=False, glued=False):
        self.value = value
        self.operator = operator  # an unquoted shell operator
        self.quoted = quoted  # the source had quotes or escapes
        self.glued = glued  # no whitespace before it


class Heredoc:
    __slots__ = ("delimiter", "strip_tabs", "words")

    def __init__(self, delimiter, strip_tabs, words):
        self.delimiter = delimiter
        self.strip_tabs = strip_tabs
        self.words = words  # the command that reads the body


def split_operators(run):
    operators = []
    while run:
        operator = next(op for op in OPERATORS if run.startswith(op))
        operators.append(operator)
        run = run[len(operator):]
    return operators


def lex(line):
    """Returns the tokens of one logical line; raises ValueError when a
    quote or an escape is still open at its end."""
    stream = io.StringIO(line)
    lexer = shlex.shlex(stream, posix=True, punctuation_chars=PUNCTUATION)
    lexer.whitespace_split = True
    lexer.commenters = ""  # a comment starts only where a word starts; see below
    lookahead = getattr(lexer, "_pushback_chars", None)
    if lookahead is None:
        raise Unreadable("this Python's shlex has no lookahead queue")

    tokens = []
    position = 0  # index in line of the next character the lexer reads
    last_end = -1
    while True:
        ahead = line[position:].lstrip(WHITESPACE)
        if ahead.startswith("#"):
            # A word that starts with `#` starts a comment, which runs to
            # the end of the line.
            newline = line.find("\n", len(line) - len(ahead))
            position = len(line) if newline < 0 else newline
            stream.seek(position)
            lookahead.clear()
            continue

        start = position
        value = lexer.get_token()
        position = stream.tell() - len(lookahead)
        if value is None:
            break
        raw = line[start:position]
        source = raw.strip(WHITESPACE)
        token_start = start + len(raw) - len(raw.lstrip(WHITESPACE))
        glued = token_start == last_end
        last_end = start + len(raw.rstrip(WHITESPACE))

        if value and source == value and all(c in PUNCTUATION for c in value):
            for operator in split_operators(value):
                tokens.append(Token(operator, operator=True, glued=glued))
                glued = True
        else:
            tokens.append(Token(value, quoted=source != value, glued=glued))
    return tokens


class Parser:
    def __init__(self):
        self.records = []

    def emit(self, kind, word=""):
        self.records.append((kind, word))

    def script(self, text, depth=0):
        if depth > MAX_DEPTH:
            raise Unreadable("shell scripts are nested too deeply")
        lines = text.split("\n")
        index = 0
        while index < len(lines):
            line = lines[index]
            index += 1
            while True:
                try:
                    tokens = lex(line)
                    break
                except ValueError as error:
                    if index >= len(lines):
                        raise Unreadable(str(error)) from error
                    if str(error) == "No escaped character":
                        line = line[:-1] + lines[index]  # backslash-newline
                    else:
                        line = line + "\n" + lines[index]  # a quote spans lines
                    index += 1

            for heredoc in self.logical_line(tokens, depth):
                body = []
                while index < len(lines):
                    body_line = lines[index]
                    index += 1
                    end = body_line.lstrip("\t") if heredoc.strip_tabs else body_line
                    if end == heredoc.delimiter:
                        break
                    body.append(body_line)
                if self.reads_script(heredoc.words):
                    self.script("\n".join(body), depth + 1)

    def logical_line(self, tokens, depth):
        """Records the line's redirects and commands; returns its heredocs."""
        commands = []
        words = []
        heredocs = []
        expect = None  # the redirect operator waiting for its word
        for token in tokens:
            if token.operator:
                expect = None
                if token.value in SEPARATORS:
                    commands.append(words)
                    words = []
                    continue
                if (token.glued and words and not words[-1].quoted
                        and FILE_DESCRIPTOR.fullmatch(words[-1].value)):
                    words.pop()  # `2>`: the number names a descriptor
                expect = token.value
                continue
            if expect is None:
                words.append(token)
                continue

            operator, expect = expect, None
            if operator == "<<":
                if token.value == "-":
                    expect = "<<-"
                elif token.value.startswith("-"):
                    heredocs.append(Heredoc(token.value[1:], True, words))
                else:
                    heredocs.append(Heredoc(token.value, False, words))
            elif operator == "<<-":
                heredocs.append(Heredoc(token.value, True, words))
            elif operator in OUTPUT_REDIRECTS:
                duplicate = operator == ">&" and (
                    FILE_DESCRIPTOR.fullmatch(token.value) or token.value == "-")
                if not duplicate:
                    self.emit("redirect", token.value)
            # `<`, `<&` and `<<<` only read their word.
        commands.append(words)

        for command in commands:
            self.command(command, depth)
        return heredocs

    @staticmethod
    def command_start(words):
        first = 0
        while first < len(words) and ASSIGNMENT.match(words[first].value):
            first += 1
        return first

    @staticmethod
    def names(words, first):
        """The words that can name a command: the command word itself, and
        any unquoted word after it (as after sudo, env, xargs or timeout)."""
        names = [""] * len(words)
        for i in range(first, len(words)):
            if i == first:
                names[i] = os.path.basename(words[i].value)
            elif not words[i].quoted:
                names[i] = words[i].value
        return names

    def reads_script(self, words):
        """True when the command is a shell that reads its script from
        standard input."""
        first = self.command_start(words)
        names = self.names(words, first)
        if not any(name in SHELLS for name in names):
            return False
        return not any(not w.quoted and SHELL_COMMAND_OPTION.fullmatch(w.value)
                       for w in words[first + 1:])

    def command(self, words, depth):
        first = self.command_start(words)
        if first >= len(words):
            return
        values = [w.value for w in words]
        names = self.names(words, first)
        name = names[first]

        if name == "eval":
            self.script(" ".join(values[first + 1:]), depth + 1)
        for i in range(first, len(words)):
            if names[i] not in SHELLS:
                continue
            for j in range(i + 1, len(words) - 1):
                if not words[j].quoted and SHELL_COMMAND_OPTION.fullmatch(values[j]):
                    self.script(values[j + 1], depth + 1)
                    break

        self.generators(values, first)

        writes = any(n in WRITE_COMMANDS for n in names[first + 1:])
        writes = writes or self.in_place(names, values, "sed", SED_IN_PLACE)
        writes = writes or self.in_place(names, values, "perl", PERL_IN_PLACE)
        writes = writes or self.git_writes(names, values)
        if name in TARGET_COMMANDS and not writes:
            target = self.target(values[first + 1:])
            for word in ([target] if target is not None else values):
                self.emit("write", word)
        elif name in WRITE_COMMANDS or writes:
            for word in values:
                self.emit("write", word)

    @staticmethod
    def target(arguments):
        """The target operand of cp, install or ln: the last operand that is
        not an option. None when a target directory option names it."""
        target = None
        for argument in arguments:
            if TARGET_DIRECTORY.match(argument):
                return None
            if not argument.startswith("-"):
                target = argument
        return target

    @staticmethod
    def in_place(names, values, command, option):
        for i, name in enumerate(names):
            if name == command and any(option.match(v) for v in values[i + 1:]):
                return True
        return False

    @staticmethod
    def git_writes(names, values):
        for i, name in enumerate(names):
            if name != "git":
                continue
            j = i + 1
            while j < len(values):
                if values[j] in GIT_OPTIONS_WITH_VALUE:
                    j += 2
                elif values[j].startswith("-"):
                    j += 1
                else:
                    break
            if j >= len(values):
                continue
            subcommand = values[j]
            if subcommand == "apply":
                return True
            if subcommand in ("checkout", "restore") and j + 1 < len(values):
                following = values[j + 1]
                if following == "--" or not following.startswith("-"):
                    return True
        return False

    def generators(self, values, first):
        for i in range(first, len(values) - 1):
            command = os.path.basename(values[i])
            action = values[i + 1]
            if command == "rails" and action in ("g", "generate", "d", "destroy"):
                self.emit("generator", f"rails {action}")
            elif command == "bundle" and action in ("add", "update", "remove"):
                self.emit("generator", f"bundle {action}")
            elif command == "npm" and action in ("install", "i", "uninstall"):
                if any(not v.startswith("-") for v in values[i + 2:]):
                    self.emit("generator", f"npm {action}")


def main():
    text = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    parser = Parser()
    try:
        parser.script(text)
        records = parser.records
    except Unreadable as error:
        records = [("fallback", str(error))]
    out = sys.stdout.buffer
    for kind, word in records + [("end", "")]:
        out.write(kind.encode() + b"\0" + word.encode("utf-8", "surrogateescape") + b"\0")


if __name__ == "__main__":
    main()
