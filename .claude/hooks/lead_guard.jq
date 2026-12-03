# lead_guard.jq: the Bash half of the lead_guard hook (protocol §3, §10).
# The contract it serves is in the header of .claude/hooks/lead_guard.
#
# Reads the syntax tree that `shfmt -ln bash --to-json` prints for one
# shell script. Arguments:
#
#   $mode     `requests` or `records`
#   $values   text that bash computed for this tree, by request key
#   $start    the directory where the script starts; `?` when unknown
#
# `requests` prints NUL-separated pairs of a key and a syntax tree (a
# shfmt File). The hook prints each tree with `shfmt --from-json`, runs
# it in a scrubbed bash and passes the output back in $values:
#
#   d<offset>,…   printf '%s\0' over every `$'…'` word part, in order
#   p<offset>     the echo, printf or cat whose output a pipe feeds a shell
#   f<offset>     cat with the heredocs and here-strings fed to a shell
#
# Only literal words reach a request, so bash runs no expansion. When the
# `d` request is due, it is printed alone: the others read its values.
#
# `records` prints NUL-separated triples of a kind, a word and the
# directory the word is relative to (`?` when unknown):
#
#   redirect <target> <dir>   a file that an output redirect writes
#   write <word> <dir>        an operand of a command that writes files
#   revision <word> <dir>     a bare git checkout operand, which git
#                             decides when it runs; <dir> is git's
#                             directory, where the hook asks git whether
#                             the operand is a revision
#   redirect-expansion, write-expansion, revision-expansion
#                             the same, for a word with an expansion,
#                             which the hook judges by its literal rest
#   hidden <reason>           a writer whose files are not its words: it
#                             takes them at run time, from a patch, its
#                             input or a search
#   generator <name>          a generator or a dependency change
#   script <text> <dir>       text that a shell runs, exactly; the hook
#                             checks it in turn, starting in <dir>
#   unknown <reason>          a shell runs text the hook cannot get
#   end                       the output is complete; always last
#
# The walk is ordered and scoped, so each command is judged in the
# directories the shell may be in when it runs (see `run`).

# ---- Words ----------------------------------------------------------

# The text of one word part. Literal parts come from the tree, with
# backslashes removed the way the shell removes them; a `$'…'` part comes
# from bash. An expansion becomes a placeholder (`$name`, `$()`) behind
# the sentinel "\u0000": a shell word never holds NUL, so a text with the
# sentinel is not exact, and the hook judges it by its literal rest. The
# sentinel is dropped when the text is printed (`shown`).
def render($quoted):
  if .Type == "Lit" then
    .Value
    | gsub("\\\\\n"; "")
    | if $quoted then gsub("\\\\(?<c>[$`\"\\\\])"; "\(.c)")
      else gsub("\\\\(?<c>.)"; "\(.c)") end
  elif .Type == "SglQuoted" then
    if .Dollar then $values["d\(.Pos.Offset)"] // "\u0000*" else .Value end
  elif .Type == "DblQuoted" then [.Parts[]? | render(true)] | add // ""
  elif .Type == "ParamExp" then "\u0000$" + (.Param.Value // "")
  elif .Type == "CmdSubst" then "\u0000$()"
  elif .Type == "ArithmExp" then "\u0000$(())"
  elif .Type == "ProcSubst" then "\u0000<()"
  else "\u0000*" end;

# The text of a word, with a leading unquoted `~` expanded.
def word:
  ([.Parts[]? | render(false)] | add // "") as $text
  | if .Parts[0].Type? == "Lit" and ($text | test("^~(/|$)"))
    then ($ENV.HOME // "~") + $text[1:]
    else $text end;

# True when a word's text holds no expansion.
def exact: test("\u0000") | not;

# A word's text as printed: placeholders without the sentinel.
def shown: gsub("\u0000"; "");

# True when no part of a word node expands: bash gives its value exactly.
def literal_word:
  all(.Parts[]?;
      .Type == "Lit" or .Type == "SglQuoted"
      or (.Type == "DblQuoted" and all(.Parts[]?; .Type == "Lit")));

# True when a word node is exactly one of $names, unquoted.
def bare($names):
  (.Parts | length) == 1 and .Parts[0].Type == "Lit"
  and (.Parts[0].Value | IN($names[]));

# ---- The tree -------------------------------------------------------

# A statement node. An `else` branch is an untyped node too, but it has
# no command and no redirects.
def is_stmt:
  type == "object" and has("Position") and (has("Type") | not)
  and (has("Cmd") or has("Redirs"));

def substitution: .Type? | IN("CmdSubst", "ProcSubst");

# The statements directly inside a compound command, in order. The
# statements inside those, and command and process substitutions, are
# reached from the statement that holds them.
def inner_stmts:
  def go:
    if type == "object" then
      if is_stmt then . elif substitution then empty else .[] | go end
    elif type == "array" then .[] | go
    else empty end;
  .[] | go;

# The command and process substitutions in a statement's own words and
# redirects, not in the statements inside it.
def own_substs:
  def go:
    if type == "object" then
      if substitution then . elif is_stmt then empty else .[] | go end
    elif type == "array" then .[] | go
    else empty end;
  (.Redirs, .Cmd) | go;

# ---- Commands -------------------------------------------------------

def base: split("/") | last // "";

def is_shell: IN("sh", "bash", "zsh", "dash", "ksh");

# Wrappers that run the command after their options, with the options of
# each that take a separate value.
def wrapper_options:
  {
    "sudo": ["-u", "-g", "-C", "-D", "-h", "-p", "-U", "-r", "-t", "-T",
             "--user", "--group", "--close-from", "--chdir", "--host",
             "--prompt", "--other-user", "--role", "--type",
             "--command-timeout"],
    "doas": ["-u", "-C"],
    "env": ["-u", "-C", "-S", "--unset", "--chdir", "--split-string"],
    "xargs": ["-a", "-d", "-E", "-I", "-L", "-n", "-P", "-s", "--arg-file",
              "--delimiter", "--max-args", "--max-chars", "--max-lines",
              "--max-procs"],
    "timeout": ["-s", "-k", "--signal", "--kill-after"],
    "nice": ["-n", "--adjustment"],
    "ionice": ["-c", "-n", "-p", "-P", "-u", "--class", "--classdata",
               "--pid", "--pgid", "--uid"],
    "stdbuf": ["-i", "-o", "-e", "--input", "--output", "--error"],
    "exec": ["-a"],
    "nohup": [], "setsid": [], "command": [], "builtin": [],
    "chronic": [], "unbuffer": []
  };

# The index of the word that a wrapper runs: past the wrapper's options
# and their values, env's NAME=VALUE words and timeout's duration.
def wrapped_start($w; $name):
  wrapper_options[$name] as $takes
  | def step($i; $positional; $options):
      if $i >= ($w | length) then $i
      elif $options and $w[$i] == "--" then step($i + 1; $positional; false)
      elif $options and ($w[$i] | startswith("-")) and $w[$i] != "-" then
        step($i + (if $w[$i] | IN($takes[]) then 2 else 1 end); $positional; $options)
      elif $name == "env" and ($w[$i] | test("^[A-Za-z_][A-Za-z0-9_]*=")) then
        step($i + 1; $positional; $options)
      elif $positional > 0 then step($i + 1; $positional - 1; $options)
      else $i end;
    step(1; (if $name == "timeout" then 1 else 0 end); true);

# The command words that find's -exec, -execdir, -ok and -okdir run, one
# list each, up to the `;` or `+` that ends it.
def find_execs:
  . as $w
  | range(1; $w | length) | select($w[.] | IN("-exec", "-execdir", "-ok", "-okdir")) as $k
  | $w[$k + 1:]
  | (first(range(0; length) as $j | select(.[$j] | IN(";", "+")) | $j) // length) as $end
  | .[:$end];

# Every command that a list of words runs: the words themselves, the
# command after a wrapper (also `bundle exec` and `mise exec --`), and
# each command that `find -exec` runs. A word is a command name only
# here: in command position.
def invocations:
  if length == 0 then empty
  else
    . as $w
    | ($w[0] | base) as $name
    | $w,
      ( if wrapper_options[$name] != null then
          $w[wrapped_start($w; $name):] | invocations
        elif $name == "bundle" and $w[1] == "exec" then
          $w[2:] | invocations
        elif $name == "mise" and ($w[1] | IN("exec", "x")) then
          first(range(2; $w | length) | select($w[.] == "--")) as $dd
          | $w[$dd + 1:] | invocations
        elif $name == "find" then
          $w | find_execs | invocations
        else empty end )
  end;

# How a shell invocation gets its script, read from its options in order
# up to the first operand: `c` with the `-c` script, `stdin`, or `file`.
# `noexec` is true when -n or -o noexec leaves it running nothing. An
# option cluster with `o` or `O` takes the next word as its value.
def shell_call:
  . as $w
  | def go($i; $o):
      ($w[$i] // null) as $a
      | if $a == null then $o + {i: $i}
        elif $a == "-" or $a == "--" then $o + {i: ($i + 1)}
        elif $a | test("^[-+][A-Za-z]+$") then
          ($a | startswith("-")) as $on
          | $a[1:] as $letters
          | (if $letters | test("[oO]") then $w[$i + 1] // "" else null end) as $value
          | go($i + (if $value == null then 1 else 2 end);
               $o
               + (if $on and ($letters | test("c")) then {c: true} else {} end)
               + (if $on and ($letters | test("s")) then {s: true} else {} end)
               + (if $letters | test("n") then {n: $on} else {} end)
               + (if ($letters | test("o")) and $value == "noexec" then {n: $on} else {} end))
        elif $a | IN("--rcfile", "--init-file") then go($i + 2; $o)
        elif $a | startswith("--") then go($i + 1; $o)
        else $o + {i: $i} end;
    go(1; {c: false, s: false, n: false})
  | if .c then {mode: "c", script: $w[.i], noexec: .n}
    elif .s or .i >= ($w | length) then {mode: "stdin", noexec: .n}
    else {mode: "file", noexec: .n} end;

# True when an invocation is a shell that runs what it reads on standard
# input.
def shell_stdin:
  (.[0] | base | is_shell) and (shell_call | .mode == "stdin" and (.noexec | not));

def generator:
  (.[0] | base) as $name
  | .[1] as $action
  | if $name == "rails" and ($action | IN("g", "generate", "d", "destroy")) then "rails \($action)"
    elif $name == "bundle" and ($action | IN("add", "update", "remove")) then "bundle \($action)"
    elif $name == "npm" and ($action | IN("install", "i", "uninstall"))
         and any(.[2:][]; startswith("-") | not) then "npm \($action)"
    else empty end;

# The non-option words of a list, skipping the values of the options
# named in $takes. Any other option's value, also one inside a short-option
# cluster, stays an operand (lead_guard's header, Unknown).
def operands($takes):
  . as $a
  | def go($i):
      if $i >= ($a | length) then empty
      elif $a[$i] | IN($takes[]) then go($i + 2)
      elif $a[$i] | startswith("-") then go($i + 1)
      else $a[$i], go($i + 1) end;
    go(0);

# The records for a git invocation run in directory $d. Every `-C`
# changes git's directory. checkout and restore follow git's own syntax
# (`git help checkout`) for the options named here, each written as its
# own word; any other option is read by position (lead_guard's header,
# Unknown). After `--` every word is a path, and the rest of checkout's
# operands after its first are paths too. checkout's first operand is a
# revision by syntax, with no record, when `--` follows it or when
# --detach, -b, -B or --orphan is given anywhere as its own word (git
# permutes options): it is then the commit, the tree-ish or the start
# point.
# Otherwise it is bare, and git decides at run time, so the hook asks git
# (a `revision` record). restore takes only paths. switch takes no paths.
# apply and am write the files that their patch names, which are not
# their words (a `hidden` record): the patch file is read, not written.
def git_pairs($d):
  . as $w
  | def subcommand_at($i):
      if $i >= ($w | length) then null
      elif $w[$i] | IN("-C", "-c", "--git-dir", "--work-tree", "--namespace",
                       "--config-env", "--super-prefix") then subcommand_at($i + 2)
      elif $w[$i] | startswith("-") then subcommand_at($i + 1)
      else $i end;
    subcommand_at(1) as $s
  | select($s != null)
  | (reduce (range(1; $s) | select($w[.] == "-C") | $w[. + 1] // "") as $c ($d;
       if ($c | exact | not) then "?"
       elif $c | startswith("/") then $c
       elif $c == "" or . == "?" then .
       else . + "/" + $c end)) as $dir
  | $w[$s] as $command
  | $w[$s + 1:] as $rest
  | (first(range(0; $rest | length) | select($rest[.] == "--")) // null) as $dd
  | (if $dd == null then $rest else $rest[:$dd] end) as $before
  | (if $dd == null then [] else $rest[$dd + 1:] end) as $after
  | if $command | IN("apply", "am") then
      ["hidden", "git \($command) writes the files that its patch names", ""]
    elif $command | IN("rm", "mv") then
      $rest[] | ["write", ., $dir]
    elif $command == "checkout" then
      [$before | operands(["-b", "-B", "--orphan"])] as $ops
      | ( $dd != null
          or any($before[]; IN("--detach", "-b", "-B", "--orphan") or startswith("--orphan="))
        ) as $by_syntax
      | ( if ($ops | length) > 0 and ($by_syntax | not) then ["revision", $ops[0], $dir]
          else empty end ),
        ( $ops[1:][], $after[] | ["write", ., $dir] )
    elif $command == "restore" then
      ( ($before | operands(["-s", "--source"])), $after[] ) | ["write", ., $dir]
    else empty end;

# The operands that a write command writes: every operand, the target of
# a copy (all operands when a target directory option names it), the
# files of an in-place edit, and dd's output file. A copy's options are
# not read otherwise: its target is its last word that is not an option
# (lead_guard's header, Unknown).
def writes:
  (.[0] | base) as $name
  | .[1:] as $args
  | if $name | IN("tee", "truncate", "mv", "rm", "touch", "mkdir",
                  "rmdir", "unlink", "shred", "chmod") then $args[]
    elif $name | IN("cp", "install", "ln", "rsync") then
      if any($args[]; test("^--target-directory|^-[^-]*t")) then $args[]
      else last($args[] | select(startswith("-") | not)) // empty end
    elif $name == "sed" and any($args[]; test("^-[A-Za-z]*i|^--in-place")) then $args[]
    elif $name == "perl" and any($args[]; test("^-[a-z]*i")) then $args[]
    elif $name == "dd" then $args[] | select(startswith("of=")) | .[3:]
    else empty end;

# The words that an invocation run in directory $d writes, as `write`
# records name them.
def write_words($d):
  if (.[0] | base) == "git" then git_pairs($d) | select(.[0] == "write") | .[1]
  else writes end;

# The `hidden` records for one invocation: a writer whose files are not
# its words, but words that another command fills in at run time.
#
# - patch writes the files that its patch names.
# - find -exec, -execdir, -ok and -okdir put each file they find where
#   the command they run has `{}`; a writer that writes such a word
#   writes files the hook does not see.
# - xargs appends the words it reads to the command it runs, or, with
#   -I, puts them where that command has -I's string; a writer that
#   writes such a word writes files the hook does not see. The appended
#   word is marked with the sentinel, which no shell word holds.
def hidden_pairs($d):
  (.[0] | base) as $name
  | if $name == "patch" then
      ["hidden", "patch writes the files that its patch names", ""]
    elif $name == "find" then
      find_execs | invocations
      | select(any(write_words($d); contains("{}")))
      | ["hidden", "find gives \(.[0] | base) the files it finds", ""]
    elif $name == "xargs" then
      . as $w
      | wrapped_start($w; "xargs") as $s
      | select($s < ($w | length))
      | (first(range(1; $s) | select($w[.] == "-I") | $w[. + 1] // empty) // null) as $replace
      | (if $replace != null and $replace != "" then {words: $w[$s:], mark: $replace}
         else {words: ($w[$s:] + ["\u0000"]), mark: "\u0000"} end) as $fed
      | $fed.words | invocations
      | select(any(write_words($d); contains($fed.mark)))
      | ["hidden", "xargs gives \(.[0] | base) its files from its input", ""]
    else empty end;

# The records for one invocation run in directory $d. A shell's `-c`
# script and eval's text are words, so they are checked in turn: exactly
# when they are literal, by their literal rest when they hold an
# expansion (as `eval "$(mise env -s bash)"` does).
def command_pairs($d):
  (.[0] | base) as $name
  | (generator | ["generator", ., ""]),
    ( select($name | is_shell)
      | shell_call
      | select(.mode == "c" and (.noexec | not) and .script != null)
      | ["script", (.script | shown), $d] ),
    ( select($name == "eval")
      | .[1:] | (if .[0] == "--" then .[1:] else . end)
      | ["script", (join(" ") | shown), $d] ),
    ( if $name == "git" then git_pairs($d) else writes | ["write", ., $d] end ),
    hidden_pairs($d);

def redirect_pairs($d):
  .Redirs[]?
  | (.Word | word) as $target
  | if .Op | IN(">", ">>", ">|", "&>", "&>>", "<>") then ["redirect", $target, $d]
    elif .Op == ">&" and ($target | test("^([0-9]+|-)$") | not) then ["redirect", $target, $d]
    else empty end;

# ---- Scripts that a shell runs --------------------------------------

def runs_stdin_shell:
  .Cmd.Type? == "CallExpr" and any([.Cmd.Args[]? | word] | invocations; shell_stdin);

def fed_redirects: [.Redirs[]? | select(.Op | IN("<<", "<<-", "<<<"))];

def fed_literal:
  all(fed_redirects[]; (.Word | literal_word) and ((.Hdoc // {}) | literal_word));

# True when a statement is echo, printf, or cat reading only its standard
# input, with literal words and no redirects but heredocs and
# here-strings: bash runs it with no expansion and no other effect.
def producer:
  (.Negated | not) and (.Background | not) and (.Coprocess | not)
  and .Cmd.Type? == "CallExpr"
  and ((.Cmd.Assigns // []) | length) == 0
  and ((.Cmd.Args // []) | length) > 0
  and (.Cmd.Args[0] | bare(["echo", "printf", "cat"]))
  and all(.Cmd.Args[]; literal_word)
  and all(.Redirs[]?; .Op | IN("<<", "<<-", "<<<"))
  and fed_literal
  and (if .Cmd.Args[0].Parts[0].Value == "cat"
       then all(.Cmd.Args[1:][]; bare(["-"])) else true end);

# A shell that reads standard input runs what its heredocs and
# here-strings feed it, as cat would print it (bash computes it). A file
# on its standard input is a script the hook cannot see.
def stmt_scripts($d):
  select(runs_stdin_shell)
  | ( select(any(.Redirs[]?; .Op == "<" and ((.N.Value // "0") == "0")))
      | ["unknown", "the shell reads a file on its standard input", ""] ),
    ( select((fed_redirects | length) > 0)
      | if fed_literal then
          ($values["f\(.Pos.Offset)"] // null) as $text
          | if $text == null then ["unknown", "bash did not give the text fed to the shell", ""]
            else ["script", $text, $d] end
        else ["unknown", "the text fed to the shell holds an expansion", ""] end );

# A pipe into a shell runs the output of the command on its left, which
# must be a producer (bash computes the output).
def pipe_scripts($d):
  select(.Y | runs_stdin_shell)
  | if .X | producer then
      ($values["p\(.X.Pos.Offset)"] // null) as $text
      | if $text == null then ["unknown", "bash did not give the text piped to the shell", ""]
        else ["script", $text, $d] end
    else ["unknown", "the shell reads the output of a command that is not echo, printf, or cat reading its standard input, with literal words only", ""] end;

# ---- The working directory ------------------------------------------
#
# A state is an array of directory stacks, one for each way the shell may
# be at that point; the first entry of a stack is the working directory,
# `?` when unknown.

def tops: map(.[0]) | unique;

def dir_words: until(length == 0 or (.[0] | IN("builtin", "command") | not); .[1:]);

# The directory that a cd target names from the stack's top. A target
# with an expansion, a relative target from an unknown directory, and a
# relative target that CDPATH may redirect are unknown.
def target_dir($t):
  if ($t | exact | not) then "?"
  elif $t | startswith("/") then $t
  elif .[0] == "?" then "?"
  elif ($ENV.CDPATH // "") != "" and ($t | test("^\\.\\.?(/|$)") | not) then "?"
  elif $t == "" then .[0]
  else .[0] + "/" + $t end;

# The stack after a cd, pushd or popd ($v: its words). `cd -`, a stack
# index, a pushd or popd option, and popd past the stack this command
# built make the directory unknown.
def change_dir($v):
  $v[0] as $name
  | if $name == "cd" then
      ($v[1:] | until(length == 0 or (.[0] | test("^-[LPe@]+$") | not); .[1:])
              | if .[0] == "--" then .[1:] else . end) as $a
      | if ($a | length) == 0 then [$ENV.HOME // "?"] + .[1:]
        elif $a[0] == "-" then ["?"] + .[1:]
        else [target_dir($a[0])] + .[1:] end
    elif $name == "pushd" then
      ($v[1:] | if .[0] == "--" then .[1:] else . end) as $a
      | if ($a | length) == 0 then
          (if length >= 2 then [.[1], .[0]] + .[2:] else ["?"] + . end)
        elif $a[0] | test("^[-+]") then ["?"] + .
        else [target_dir($a[0])] + . end
    elif ($v | length) == 1 and length >= 2 then .[1:]
    else ["?"] + .[1:] end;

# True when a node runs a cd, pushd or popd somewhere inside it.
def changes_dir:
  any(.. | objects | select(.Type? == "CallExpr");
      [.Args[]? | word] | dir_words | (.[0] // "") | IN("cd", "pushd", "popd"));

# One simple command from state $S: its records in each directory, and
# the states after it succeeds and after it fails. A cd that fails leaves
# the directory as it was; exit ends the script.
def call($S):
  [.Args[]? | word] as $w
  | ($w | dir_words) as $v
  | [$S | tops[] as $d | $w | invocations | command_pairs($d)] as $r
  | ($v[0] // "") as $name
  | if $name | IN("cd", "pushd", "popd") then
      {r: $r, ok: ([$S[] | change_dir($v)] | unique), fail: $S}
    elif $name == "exit" then {r: $r, ok: [], fail: []}
    elif $name == "return" then {r: $r, ok: [], fail: $S}
    else {r: $r, ok: $S, fail: $S} end;

# Runs a statement, or a list of statements, from state $S, and gives
# {r: records, ok: state after success, fail: state after failure}.
#
# - A list runs each statement in every state the one before may leave,
#   so after `cd x;` both the old and the new directory count.
# - `a && b` runs b after a succeeds; `a || b` runs b after a fails.
# - A subshell, a command or process substitution, each side of a pipe,
#   a background command and a coprocess keep their directory changes to
#   themselves. A { } group does not.
# - Any other compound command (if, case, a loop, a function, time) runs
#   its statements in order. Afterwards the shell may be in the state
#   before it, in the state its statements leave, or, when a cd, pushd
#   or popd runs inside it, in an unknown directory.
def run($S):
  if type == "array" then
    reduce .[] as $s ({r: [], ok: $S, fail: $S};
      ((.ok + .fail) | unique) as $now
      | ($s | run($now)) as $x
      | {r: (.r + $x.r), ok: $x.ok, fail: $x.fail})
  else
    . as $s
    | [$s | own_substs | .Stmts // [] | run($S) | .r[]] as $subst
    | [$S | tops[] as $d | $s | redirect_pairs($d), stmt_scripts($d)] as $own
    | ($s.Cmd // {Type: "None"}) as $c
    | ( if $c.Type == "None" then {r: [], ok: $S, fail: $S}
        elif $c.Type == "CallExpr" then $c | call($S)
        elif $c.Type == "Block" then $c.Stmts | run($S)
        elif $c.Type == "Subshell" then ($c.Stmts | run($S)) | .ok = $S | .fail = $S
        elif $c.Type == "BinaryCmd" and $c.Op == "&&" then
          ($c.X | run($S)) as $x
          | ($c.Y | run($x.ok)) as $y
          | {r: ($x.r + $y.r), ok: $y.ok, fail: (($x.fail + $y.fail) | unique)}
        elif $c.Type == "BinaryCmd" and $c.Op == "||" then
          ($c.X | run($S)) as $x
          | ($c.Y | run($x.fail)) as $y
          | {r: ($x.r + $y.r), ok: (($x.ok + $y.ok) | unique), fail: $y.fail}
        elif $c.Type == "BinaryCmd" then
          ($c.X | run($S)) as $x
          | ($c.Y | run($S)) as $y
          | {r: ($x.r + $y.r + [$S | tops[] as $d | $c | pipe_scripts($d)]), ok: $S, fail: $S}
        else
          ([$c | inner_stmts] | run($S)) as $x
          | (($S + $x.ok + $x.fail
              + (if $c | changes_dir then [["?"]] else [] end)) | unique) as $after
          | {r: $x.r, ok: $after, fail: $after}
        end ) as $res
    | (if $s.Negated then {r: $res.r, ok: $res.fail, fail: $res.ok} else $res end)
    | (if $s.Background or $s.Coprocess then .ok = $S | .fail = $S else . end)
    | .r = $subst + $own + .r
  end;

# ---- Output ---------------------------------------------------------

def lit($v): {Parts: [{Type: "Lit", Value: $v}]};

def call_file($args; $redirs):
  {Type: "File", Stmts: [{Cmd: {Type: "CallExpr", Args: $args}, Redirs: $redirs}]};

def requests:
  [.. | objects | select(.Type? == "SglQuoted" and .Dollar == true)] as $dollars
  | if ($dollars | length) > 0 and ($values | keys | any(startswith("d")) | not) then
      ("d" + ($dollars | map(.Pos.Offset | tostring) | join(","))),
      ( call_file([lit("printf"), {Parts: [{Type: "SglQuoted", Value: "%s\\0"}]}]
                  + [$dollars[] | {Parts: [.]}]; [])
        | tojson )
    else
      ( .. | objects
        | select(.Type? == "BinaryCmd" and (.Op | IN("|", "|&")))
        | select((.Y | runs_stdin_shell) and (.X | producer))
        | "p\(.X.Pos.Offset)" as $k
        | select($values[$k] == null)
        | $k, ({Type: "File", Stmts: [.X]} | tojson) ),
      ( .. | select(is_stmt)
        | select(runs_stdin_shell and (fed_redirects | length) > 0 and fed_literal)
        | "f\(.Pos.Offset)" as $k
        | select($values[$k] == null)
        | $k, (call_file([lit("cat")]; fed_redirects) | tojson) )
    end;

def records:
  [.Stmts // [] | run([[$start]]) | .r[]
   | if (.[0] | IN("redirect", "write", "revision")) and (.[1] | exact | not)
     then .[0] += "-expansion" else . end]
  | unique
  | (.[], ["end", "", ""])
  | .[]
  | shown;

if $mode == "requests" then requests else records end
