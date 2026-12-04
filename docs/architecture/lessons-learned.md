# Lessons learned

This file records what surprised the lead or the implementer, the root
cause, what changed, and feedback on the specification, the protocol or
the object-oriented design skills. It cites rule IDs; it never defines a
rule.

## 2026-11-26 — v0.3.0 — #11 (control plane)

**What happened.** Four OpenCode 2.2.6 behaviours differed from what the
plan assumed:

1. `opencode run "/command args"` does not expand a project command; the
   model receives the text and goes looking for the file.
2. `OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR` are not read
   (`opencode debug config` lists no such source), so a worktree based
   on `main` cannot borrow the new policies before they merge.
3. The global `~/.config/opencode/AGENTS.md` (the owner's interactive
   rules) is loaded into unattended runs; a probe run opened its report
   with a Thai timestamp.
4. The `lead_guard` shell check matches a write command and an
   implementation path anywhere in the same command, so it blocked an
   issue body that mentioned a Bundler command, and a `sed -i` on a file
   outside the repository that ran in the same command as `bin/ci`.

**Root cause.** The plan was written from the documentation, which does
not list the `run` flags or the environment overrides, before a probe
ran. The shell check reads command text, not parsed arguments.

**What changed.** The protocol lives in the agent prompts and the
dispatch message is one line (`Issue #N`). The first implementer issue
ran in a worktree with the control files laid over `main` as uncommitted
files, and the message told the implementer never to stage them.
`AGENTS.md` says that global rules about reports and questions do not
apply to unattended runs. The lead writes issue bodies and other text
with the Write tool, and keeps a guard-tripping command separate from
the rest.

**Protocol feedback.** §5 should say that control-plane changes merge
before any issue that depends on their guards is dispatched. The shell
check stays "enforced" only for the probed cases; anything else is
review (§10).

## 2026-11-26 — v0.3.0 — #13, #15, #16 (pilot issues)

**What happened.** Three implementer issues ran through the loop with
zero review rounds. Each stopped correctly once at a boundary instead of
guessing: #13 found a Ruby CVE outside its scope, #15 found lint errors
in a lead-owned file it may not edit. Three acceptance criteria written
by the lead could not pass: `ruby -v` resolved the host's global mise
pin, `opencode debug` is denied by the implementer's own policy, and the
lint gate failed on the lead's control files.

**Root cause.** The lead wrote criteria without running them under the
implementer's environment and policies, and turned on a gate before its
own files met it.

**What changed.** Before filing an issue, the lead runs each evidence
command it can under the same policies, or words the criterion so the
implementer can run it. A gate is enabled only after the lead's files
pass it (#27 before #15).

**Metrics.** Wall time 3 to 7 minutes per implementer run; tokens per
issue 47k to 100k input, 7k to 16k output, 1M to 5M cache read; defects
found in review: 0 blocking.

**Protocol feedback.** §4 could require that every criterion is
runnable by the implementer under its policies.

## 2026-11-26 — v0.3.0 — loop installation

**What happened.** Three traps showed up before the first unattended
tick. A process started with `nohup setsid` inside the driver's oneshot
systemd unit was killed when the unit ended, so a detached implementer
would have died with every lead run. Milestone `v0.2.1` was open with
all its issues closed, so the rule "the lowest open milestone with every
issue closed is complete" would have gated and released it. The headless
lead loads the owner's global `~/.claude/CLAUDE.md`, which asks for
choice prompts, timestamps and new-session suggestions.

**Root cause.** The dispatch was only ever tested from an interactive
session, whose background jobs live outside any service cgroup. The
milestone rule did not say which milestones belong to the loop. Global
instructions assume a person in the chat.

**What changed.** The lead dispatches OpenCode as its own transient unit
with `systemd-run --user` (passing `PATH` and `HOME`) and records its
`MainPID`; a probe proved it outlives the driver. The loop prompt limits
the lead to milestones from `v0.3.0` on, says a milestone with no issues
is never complete, and overrides the chat-only global rules; #54 also
denies `AskUserQuestion` in the driver. A headless probe proved that
`lead_guard` blocks a Write under `app/`.

**First ticks.** Tick 1 ran the v0.3.0 gate in a fresh subagent, which
found that protocol §10 claimed the GitHub ruleset as enforced without a
check (#57), and filed three follow-ups (one duplicate of #28, closed).
Tick 2 dispatched #57. Cost per lead tick: USD 0.30 to 1.20.

## 2026-11-27 — v0.5.0 — milestone gate

**What happened.** The gate passed, with three process findings. The
host has no PostgreSQL 18 client, so `bin/ci` on a clean checkout
needed a `psql` and `pg_dump` shim taken from the pinned image. The
metrics in the final review comments used different formats from one
pull request to the next, which made the gate's summary slow. Handoff
PR #126 changed a control file without the `owner: lead` label.

**Root cause.** The README assumes host clients that only the Dev
Container provides. Protocol §12 lists the metrics but not one layout.
The lead labels its own pull requests by hand.

**What changed.** The lead writes every final review comment with one
metrics block: wall time, rounds, session tokens (input, output, cache
read), defects. Every lead pull request gets `owner: lead` when it is
opened.

**Metrics.** 12 implementer pull requests: 10 approved on the first
pass, 2 change rounds in total, 3 defects found in review; about 166
minutes of implementer wall time (median about 10.5); about 40M tokens
with cache.

**Protocol feedback.** §12 could fix the metrics layout. Whether the
host loop should install a PostgreSQL 18 client or always run `bin/ci`
in the Dev Container is open for v0.6.0 planning.

## 2026-11-28 — v0.8.0 — #166 (finding admission, from Rafelo)

**What happened.** Rafelo reported (at the owner's request) that its AI
gate audits stopped converging: in about 27 hours its round 3 closed 13
of 124 issues while the gates filed 26 new S3 findings, most of them
edge cases in hand-written parsers for small languages. Monova's gates
showed the start of the same pattern: the v0.7.0 gate and its follow-up
drew three findings on one shell guard, `packwerk_check`: #153, #154
and #158.

**Root cause.** Taken from Rafelo's entry of 2026-11-28 and applied
here. The protocol did not define S1, S2 or S3 and did not ask for a
failure scenario, so any edge case an auditor could imagine became an
issue. No threat model said whom a guard defends against. A
hand-written text matcher has an unbounded input space. A fix that
patches the reported string leaves the neighbouring case for the next
audit. And the layers recurse: guards check code, canaries check
guards, gates check canaries.

**What changed.** Protocol §7 gained a finding admission rule: a
four-part failure scenario, severity by impact, a threat model per
surface (adversarial for the runtime that ships to adopters, honest
mistakes for tooling), a fix per input class, parser replacement on a
second same-class finding, a redesign after three rounds, no silent
S1 or S2 downgrade, and a count of findings per component. §6 says how
its two-round limit and the redesign trigger differ. The loop prompt
tells the gate subagent to apply the rule.

**Spec feedback.** None. The rule stays in the protocol, not in
`docs/architecture/`, because an adopted copy keeps the specification
but not the template's own process (ADR-01).

## 2026-12-02 — v0.9.0 — #202 (lead_guard reads parsed shell words)

**What happened.** The v0.9.0 gate found that `lead_guard` blocked
read-only commands whose only `>` sat inside quoted text or a heredoc
body, such as a review comment that quoted `->` before an engine path.
It was the second finding of one class: the hook read raw command text,
not parsed arguments (the #11 entry, item 4, was the first).

**Root cause.** A regular expression over a shell command cannot tell
data from syntax. Quoting, heredocs, comments and command position
belong to the shell's grammar, and every patch to the matcher would have
left the next neighbouring case open.

**What changed.** Following the protocol §7 rule for a second
same-class finding, the matcher was replaced, not patched. The hook now
hands each Bash command to `.claude/hooks/lead_guard_shell.py`, which
tokenises it with Python's `shlex` in POSIX mode with punctuation
characters. Redirect targets and write commands come from the tokens;
quoted strings and heredoc bodies are data. A script given to a shell
(`sh -c`, `eval`, a heredoc fed to a shell) is parsed too, so real
writes stay blocked. One gap is accepted as S3: a command inside a
double-quoted `$(...)` or backticks is data. The old matcher caught
some of those, but re-parsing quoted words would block Markdown bodies
again, and only a command built on purpose writes from a quoted
substitution (protocol §7, tooling threat model). When the parser
cannot run or cannot read the command (python3 missing, an unclosed
quote), the hook blocks.
`shlex` knows neither heredocs nor a comment that starts mid-line, so a
thin layer on top handles them, using the source span of each token.

**Protocol feedback.** A guard that needs an interpreter must have it
in every place that runs its canary. Python is on the host and on the
GitHub runner but not in the Dev Container image, so #203 adds it there
along with the new canary cases.

## 2026-12-02 — v0.9.0 — #212 (lead_guard reads shfmt's syntax tree)

**What happened.** The second v0.9.0 gate found `lead_guard` wrong in
both directions, one day after #207 replaced its regular expression
with `shlex`. It blocked read-only commands: a quoted
`$(cat <<'EOF' …)` with one `"` in its body, and argument words such as
`grep -n install …` or a branch named `test/…`. It also let
`cat <<'EOF' | bash` write an implementation file. Both protocol §7
rules fired: two gates in a row on one component, and a second
same-class finding on a hand-written parser.

**Root cause.** `shlex` is a tokenizer, not a shell grammar. It does
not know that `$(` opens a new quoting context inside double quotes,
and it has no idea of command position, so the 343-line layer on top
guessed both. Each guess left the next case open.

**What changed.** The hook now hands each Bash command to shfmt
(`shfmt -ln bash --to-json`, pinned in `mise.toml` by #210) and reads
the typed tree with `.claude/hooks/lead_guard.jq`. One generic walk
(`..`) finds every redirect and every command at any depth, so command
substitutions, subshells, blocks, functions and unquoted heredoc bodies
count where they are, while single-quoted text and quoted-delimiter
heredoc bodies stay strings. A word is a command name only in command
position or after a fixed list of wrappers (`sudo`, `env`, `xargs`,
`timeout`, `find -exec` and others). Text fed to a shell (a `-c`
argument, `eval`, a heredoc, a here-string or a literal piped into it)
is parsed again. `git checkout` asks git whether its first operand is a
revision. shfmt runs from the repository, because mise's shim cannot
find the pin from `/tmp`, where the loop driver starts. If shfmt is
missing or fails, the hook blocks. The hook needs no python3 now.

**Protocol feedback.** Check a parser's grammar coverage before
adopting it, not only its availability: `shlex` was already in the
stack, which made it look cheap, but the class it missed was the class
under repair. Two v0.10.0 inputs follow: the Dev Container's python3
and the Dockerfile comment that names it (the implementer's file), and
writes the hook never listed (interpreter one-liners, `git stash`,
`reset` and `merge`), which stay a review row in §10.

## 2026-12-03 — v0.9.0 — #223 (lead_guard judges what the shell runs)

**What happened.** The third v0.9.0 gate found two more `lead_guard`
defects, one day after #218 rebuilt the hook on shfmt's syntax tree. It
blocked the lead's own review command, `printf '%s' $'…' | bash -n`,
because it rebuilt the text piped to the shell by joining the raw words
of `printf`, format string included. It also resolved every relative
path against its own working directory, so
`cd /tmp/gate && mkdir -p engines/x` blocked the gate, while
`cd engines/core/app/models && sed -i … user.rb` passed. The hook had
findings in gates 1, 2 and 3, so the redesign rule in protocol §7 fired
a second time.

**Root cause.** Each fix replaced the layer that the last finding named
and kept the layers around it. #207 swapped a regular expression for
`shlex`, and #218 swapped `shlex` for shfmt. Both kept two hand-written
guesses on top of the parser: the text that a shell receives, and the
directory that a relative path means. Each gate then found the next
input that those guesses got wrong, in both directions, so patching one
input class at a time could not converge. The parser was never the
whole guard; the guesses were part of it.

**What changed.** The hook now follows one contract, stated in its
header and in protocol §10. Exact: it judges literal words, `$'…'` text
and the output of `echo`, `printf` or `cat` with literal words, which
bash computes from tree nodes that shfmt prints back (no expansion can
run), and relative paths after the command's own literal `cd`, `pushd`
and `popd`, walked in order and scoped as bash scopes them. Unknown: it
blocks closed, and a script it cannot get exactly has its own message.
Not run: a shell with `-n` is not judged. The `..` walk became an
ordered walk over statements, because a working directory needs order
and scope. The first replay caught a class drawn too wide: blocking
every `-c` script and `eval` text with an expansion would have blocked
15 allowed lead and gate commands, 14 of them an `eval` of a command
substitution such as `eval "$(mise env -s bash)"`. Those are words with
an expansion, so the hook judges them by
their literal rest, and only a script on a shell's standard input that
the hook cannot get exactly is blocked.

**Protocol feedback.** When a guard draws its third finding, write down
the contract it is meant to keep before writing any code, and judge
every layer against it, not only the layer the finding names. The
replay of every historic lead and gate command, run on `main` and on the
branch, is the evidence that a redesign blocks no read-only command; it
belongs in every guard redesign.

## 2026-12-03 — v0.9.0 — #240 (lead_guard checkout operands)

**What happened.** The fourth v0.9.0 gate found that #223 blocked the
lead's own review checkout,
`cd "$W" && git checkout -q --detach origin/test/<N>-…`: after a `cd`
to an unknown target, the hook treated every checkout operand that
named an implementation directory as a path, without asking git. The
replay in #225, over 4,075 historic commands, had passed with this bug
in it.

**Root cause.** Two causes. The code did not apply its own contract:
the Unknown clause says to judge relative words against the repository
root, but the checkout check gave up instead, and it ignored git's
syntax, where the operand of `--detach` is never a path. The replay
asked git about refs as they are now. The four historic `test/…`
branches had been deleted on merge, so their blocks looked right, and
the replay notes labelled those four review checkouts as path
checkouts.

**What changed.** A checkout operand is now a revision by git's syntax
when `--` follows it, or when `--detach`, `-b`, `-B` or `--orphan` is
given. git is asked about a bare first operand in its own directory, or
in the repository root when that directory is unknown or missing. This
PR's replay ran against a scratch clone that held a ref for every
pull request branch. Only the four review checkouts changed verdict.

**Protocol feedback.** A replay of verdicts that depend on repository
state must recreate that state: every ref, directory and file that the
historic commands named. Before labelling a replay row, read the
command. A label taken from the verdict ("checks out a path") only
repeats the bug the replay is meant to find.

## 2026-12-03 — v0.9.0 — #226 (GitHub blocked `pull_request_target`)

**What happened.** Between 2026-12-02 22:10 and 22:55 UTC, GitHub
began restricting the `pull_request_target` trigger on public
repositories by default. The required check `pr-check / check` runs
on that trigger, so every run on #225 ended in `startup_failure` with
no jobs, and no pull request could merge. The loop saw no change on
GitHub rather than a failed check, and the driver paused after three
idle runs. `yutna/rafelo`'s `pr-check`, which calls the same oss-kit
workflow, failed the same way.

**Root cause.** A GitHub default changed. Nothing in either repository
changed. The oss-kit workflow never checks out the pull request's
code; it uses `pull_request_target` only so that its token can write on
pull requests from forks.

**What changed.** The owner chose option 1 in #226: a repository
Actions policy on `yutna/monova` only (ID 20697, "allow
pull_request_target for pr-check"). It applies only to
`.github/workflows/pr-check.yml` and allows only `pull_request_target`.
Inspect it with `GET /repos/yutna/monova/actions/policies`, and undo it
with `DELETE /repos/yutna/monova/actions/policies/20697`. `yutna/rafelo`
was left unchanged. After the change, `pr-check` passed on #225 and
`ci.yml` was unaffected.

**Protocol feedback.** A required check that never starts looks like
an idle loop, not a red check. When a pull request is green except for
a required check with no run, read the run's annotation before waiting
for another tick. The retrospective after the major release should
check Rafelo, which this decision left unchanged.

## 2026-12-03 — v0.10.0 — #228 (DATA-11 row left at `review`)

**What happened.** #198 shipped core's data-class spec and its canary,
but the DATA-11 row in `12_enforcement.md` stayed at `review` through
three v0.9.0 gates, each of which carried it as S3.

**Root cause.** The "Moving a row" rule in `12_enforcement.md` puts the
change in the pull request that adds the tool. Only the lead edits that
file, so the lead has to add the change before merging the
implementer's pull request, and the review of #198 missed it.

**Protocol feedback.** When the review of a pull request that adds a
guard and its canary finds that its row still reads `review`, the lead
moves the row in that pull request before it merges.

## 2026-12-03 — v0.10.0 — #242 (lead_guard's run-time write targets)

**What happened.** #242 asked the lead to decide, one command at a
time, whether the hook judges a write whose files are not its words or
leaves it to review. Taken one by one, each command needed a different
rule. Asked as one question, every case had the same answer: does the
hook already name everything needed to judge it?

**Root cause.** #229 had just frozen the hook's option list, and gate 4
had already put `find -delete` with the writers the hook never lists.
A form the hook can judge from the names it already reads (`git apply`,
`patch`, `find -exec` on `{}`, a writer fed by `xargs`) blocks closed.
A form that needs a new option or primary (`--pathspec-from-file`,
`find -delete`) does not. xargs's own rule, which appends what it reads
to the command, gave the exact test: a writer that writes an appended
word writes files the hook cannot see.

**What changed.** The contract has a fourth clause, Open, that lists
the forms left to review and says why. Each Unknown block now names its
reason, so a block on a scratch path written through a variable says
"expansion" and no longer says "implementation path".

**Protocol feedback.** For a guard that is closed to new rules, a gap
found later goes into the Open clause with a reason. It does not get a
rule for one more input.

## 2026-12-04 — v0.10.0 — #279 and the gate's first attempt

**What happened.** #275's new loop test passed on the host and merged
green, then failed in the Dev Container (no init process reaped a
killed child), which blocked #278 after the scope froze. Separately,
the first gate run used up the five-hour limit and left no report.

**Root cause.** The `devcontainer` job's path filter skips the steps
`bin/ci` runs. The gate writes its report only at the end.

**What changed.** #281 added an init process; the gate filed #286.

**Protocol feedback.** Run the container job whenever anything
`bin/ci` runs changes. The gate should write each finding and the
`bin/ci` result to the loop's state directory as it goes, so a run cut
short by a limit leaves them behind.
