# lead_guard.jq: the Bash half of the lead_guard hook (protocol §3, §10).
#
# Reads the syntax tree that `shfmt -ln bash --to-json` prints for one
# shell script and prints NUL-separated pairs of a kind and a word for
# .claude/hooks/lead_guard:
#
#   redirect <target>   a file that an output redirect writes
#   write <word>        an operand of a command that writes files
#   gitdir <dir>        the `git -C` directory of the revision pair that
#                       follows; empty for the working directory
#   revision <word>     a git checkout operand: a path unless git resolves
#                       it as a revision
#   generator <name>    a generator or a dependency change
#   script <text>       text that a shell runs: a `-c` argument, `eval`,
#                       or a heredoc, here-string or piped literal on a
#                       shell's standard input; the hook parses it in turn
#   end                 the output is complete; always the last pair
#
# The walk visits every node at every depth (`..`), so a redirect or a
# command inside a command or process substitution, a subshell, a block,
# a pipeline, a function or an unquoted heredoc body counts where it is.
# Single-quoted text, the literal parts of double-quoted text and the
# body of a heredoc with a quoted delimiter are plain strings in the
# tree: data, never commands.

# The text of one word part. Backslashes are removed the way the shell
# removes them. An expansion stays as a `$` placeholder, so a word such
# as "$W/engines/x.rb" is judged by its literal rest.
def render($quoted):
  if .Type == "Lit" then
    .Value
    | gsub("\\\\\n"; "")
    | if $quoted then gsub("\\\\(?<c>[$`\"\\\\])"; "\(.c)")
      else gsub("\\\\(?<c>.)"; "\(.c)") end
  elif .Type == "SglQuoted" then .Value
  elif .Type == "DblQuoted" then [.Parts[]? | render(true)] | add // ""
  elif .Type == "ParamExp" then "$" + (.Param.Value // "")
  elif .Type == "CmdSubst" then "$()"
  elif .Type == "ArithmExp" then "$(())"
  elif .Type == "ProcSubst" then "<()"
  else "*" end;

# The text of a word, with a leading unquoted `~` expanded.
def word:
  ([.Parts[]? | render(false)] | add // "") as $text
  | if .Parts[0].Type? == "Lit" and ($text | test("^~(/|$)"))
    then ($ENV.HOME // "~") + $text[1:]
    else $text end;

# The text of a heredoc body.
def body: [.Parts[]? | render(true)] | add // "";

def base: split("/") | last // "";

def is_shell: IN("sh", "bash", "zsh", "dash", "ksh");

def shell_command_option: test("^-[A-Za-z]*c[A-Za-z]*$");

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
          range(1; $w | length) | select($w[.] | IN("-exec", "-execdir", "-ok", "-okdir")) as $k
          | $w[$k + 1:]
          | (first(range(0; length) as $j | select(.[$j] | IN(";", "+")) | $j) // length) as $end
          | .[:$end] | invocations
        else empty end )
  end;

# True when an invocation is a shell that reads its script from standard
# input: no `-c`, and `-s` or no script file operand.
def stdin_shell:
  . as $w
  | def operand($i):
      if $i >= ($w | length) then false
      elif $w[$i] | IN("-o", "+o", "-O", "+O", "--rcfile", "--init-file") then operand($i + 2)
      elif $w[$i] | test("^[-+]") then operand($i + 1)
      else true end;
    ($w[0] | base | is_shell)
    and (any($w[1:][]; shell_command_option) | not)
    and (any($w[1:][]; test("^-[A-Za-z]*s[A-Za-z]*$")) or (operand(1) | not));

def generator:
  (.[0] | base) as $name
  | .[1] as $action
  | if $name == "rails" and ($action | IN("g", "generate", "d", "destroy")) then "rails \($action)"
    elif $name == "bundle" and ($action | IN("add", "update", "remove")) then "bundle \($action)"
    elif $name == "npm" and ($action | IN("install", "i", "uninstall"))
         and any(.[2:][]; startswith("-") | not) then "npm \($action)"
    else empty end;

# The non-option words of a list, skipping the values of the options
# named in $takes.
def operands($takes):
  . as $a
  | def go($i):
      if $i >= ($a | length) then empty
      elif $a[$i] | IN($takes[]) then go($i + 2)
      elif $a[$i] | startswith("-") then go($i + 1)
      else $a[$i], go($i + 1) end;
    go(0);

# The pairs for a git invocation. checkout and restore follow git's own
# syntax: after `--` every word is a path; before it, checkout's first
# operand is a revision when git resolves it (the hook asks git) and the
# rest are paths; restore takes only paths. switch takes no paths.
def git_pairs:
  . as $w
  | def subcommand_at($i):
      if $i >= ($w | length) then null
      elif $w[$i] | IN("-C", "-c", "--git-dir", "--work-tree", "--namespace",
                       "--config-env", "--super-prefix") then subcommand_at($i + 2)
      elif $w[$i] | startswith("-") then subcommand_at($i + 1)
      else $i end;
    subcommand_at(1) as $s
  | select($s != null)
  | (reduce (range(1; $s) | select($w[.] == "-C") | $w[. + 1] // "") as $d
       (""; if . == "" or ($d | startswith("/")) then $d else . + "/" + $d end)) as $dir
  | def in_dir: if $dir == "" or startswith("/") then . else $dir + "/" + . end;
    $w[$s] as $command
  | $w[$s + 1:] as $rest
  | (first(range(0; $rest | length) | select($rest[.] == "--")) // null) as $dd
  | (if $dd == null then $rest else $rest[:$dd] end) as $before
  | (if $dd == null then [] else $rest[$dd + 1:] end) as $after
  | if $command | IN("apply", "rm", "mv") then
      $rest[] | in_dir | ["write", .]
    elif $command == "checkout" then
      [$before | operands(["-b", "-B", "--orphan"])] as $ops
      | ( if ($ops | length) > 0 then ["gitdir", $dir], ["revision", $ops[0]] else empty end ),
        ( $ops[1:][], $after[] | in_dir | ["write", .] )
    elif $command == "restore" then
      ( ($before | operands(["-s", "--source"])), $after[] ) | in_dir | ["write", .]
    else empty end;

# The operands that a write command writes: every operand, the target of
# a copy (all operands when a target directory option names it), the
# files of an in-place edit, and dd's output file.
def writes:
  (.[0] | base) as $name
  | .[1:] as $args
  | if $name | IN("tee", "truncate", "mv", "rm", "patch", "touch", "mkdir",
                  "rmdir", "unlink", "shred", "chmod") then $args[]
    elif $name | IN("cp", "install", "ln", "rsync") then
      if any($args[]; test("^--target-directory|^-[^-]*t")) then $args[]
      else last($args[] | select(startswith("-") | not)) // empty end
    elif $name == "sed" and any($args[]; test("^-[A-Za-z]*i|^--in-place")) then $args[]
    elif $name == "perl" and any($args[]; test("^-[a-z]*i")) then $args[]
    elif $name == "dd" then $args[] | select(startswith("of=")) | .[3:]
    else empty end;

def command_pairs:
  (.[0] | base) as $name
  | (generator | ["generator", .]),
    ( select($name | is_shell)
      | . as $w
      | first(range(1; length) | select($w[.] | shell_command_option)) as $i
      | ($w[$i + 1] // empty) | ["script", .] ),
    ( select($name == "eval") | .[1:] | join(" ") | ["script", .] ),
    ( if $name == "git" then git_pairs else writes | ["write", .] end );

def redirect_pairs:
  .Redirs[]?
  | (.Word | word) as $target
  | if .Op | IN(">", ">>", ">|", "&>", "&>>", "<>") then ["redirect", $target]
    elif .Op == ">&" and ($target | test("^([0-9]+|-)$") | not) then ["redirect", $target]
    else empty end;

# The text that heredocs and here-strings feed to standard input.
def fed:
  .Redirs[]?
  | select(.Op | IN("<<", "<<-", "<<<"))
  | if .Op == "<<<" then .Word | word else .Hdoc | body end;

def runs_stdin_shell:
  .Cmd.Type? == "CallExpr" and any([.Cmd.Args[]? | word] | invocations; stdin_shell);

# A statement whose command is a shell reading standard input runs its
# heredocs and here-strings.
def stmt_scripts:
  select(runs_stdin_shell) | fed | ["script", .];

# A pipe into a shell runs the literal text before it: heredocs,
# here-strings and the arguments of echo and printf. Pipelines nest to
# the left, so each shell is the Y of exactly one pipe.
def pipe_scripts:
  select(.Y | runs_stdin_shell)
  | .X
  | ( (.. | objects | select(has("Redirs")) | fed),
      ( .. | objects | select(.Type == "CallExpr") | [.Args[]? | word]
        | select(length > 0 and (.[0] | base | IN("echo", "printf")))
        | .[1:] | join(" ") ) )
  | ["script", .];

[ ( .. | objects | select(has("Cmd") or has("Redirs")) | redirect_pairs, stmt_scripts ),
  ( .. | objects | select(.Type? == "CallExpr") | [.Args[]? | word] | invocations | command_pairs ),
  ( .. | objects | select(.Type? == "BinaryCmd" and (.Op | IN("|", "|&"))) | pipe_scripts ),
  ["end", ""] ]
| .[][]
