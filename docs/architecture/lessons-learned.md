# Lessons learned

This file records what surprised the lead or the implementer, the root
cause, what changed, and feedback on the specification, the protocol or
the object-oriented design skills. It cites rule IDs; it never defines a
rule.

## 2026-11-26 — v0.3.0 — #11 (control plane)

**What happened.** Four OpenCode 2.2.6 behaviours broke the plan.
`opencode run "/command args"` does not expand a project command.
`OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR` are not read, so a worktree
on `main` cannot borrow unmerged policies. The global
`~/.config/opencode/AGENTS.md` loads into unattended runs (a probe
report opened with a Thai timestamp). The `lead_guard` shell check
matched a write command and an implementation path anywhere in one
command, so it blocked an issue body that named a Bundler command.

**Root cause.** The plan came from documentation that lists neither the
`run` flags nor the environment overrides, before any probe ran. The
shell check read command text, not parsed arguments.

**What changed.** The protocol lives in the agent prompts and the
dispatch message is `Issue #N`. The first implementer issue ran with the
control files laid over `main` uncommitted and never staged. `AGENTS.md`
says global report and question rules do not apply unattended. The lead
writes issue bodies with the Write tool and runs a guard-tripping
command on its own.

**Protocol feedback.** §5: control-plane changes merge before any issue
that depends on their guards is dispatched. The shell check is
"enforced" only for probed cases; the rest is review (§10).

## 2026-11-26 — v0.3.0 — #13, #15, #16 (pilot issues)

**What happened.** Three pilot issues ran with zero review rounds, and
each stopped once at a boundary instead of guessing (#13 at a Ruby CVE
outside its scope, #15 at lint errors in a lead-owned file). Three of
the lead's criteria could not pass: `ruby -v` resolved the host's global
mise pin, `opencode debug` is denied by the implementer's own policy,
and the lint gate failed on the lead's control files.

**Root cause.** The lead wrote criteria without running them under the
implementer's environment and policies, and enabled a gate before its
own files met it.

**What changed.** Before filing, the lead runs each evidence command it
can under the same policies, or words it so the implementer can. A gate
is enabled only after the lead's files pass it (#27 before #15).

**Metrics.** 3 to 7 minutes per run; per issue 47k to 100k input, 7k to
16k output and 1M to 5M cache-read tokens; 0 blocking review defects.

**Protocol feedback.** §4: every criterion is runnable by the
implementer under its policies.

## 2026-11-26 — v0.3.0 — loop installation

**What happened.** Three traps before the first tick. A `nohup setsid`
process inside the driver's oneshot unit died when the unit ended.
Milestone `v0.2.1`, open with every issue closed, would have been gated
and released. The headless lead loads the owner's global
`~/.claude/CLAUDE.md`, which asks for choice prompts, timestamps and
new-session suggestions.

**Root cause.** Dispatch was tested only from an interactive session,
whose background jobs live outside any service cgroup. The milestone
rule did not say which milestones are the loop's. Global instructions
assume a person in the chat.

**What changed.** OpenCode runs as its own transient unit
(`systemd-run --user`, passing `PATH` and `HOME`), and the lead records
its `MainPID`; a probe proved it outlives the driver. The loop prompt
limits the lead to milestones from `v0.3.0` on, says an empty milestone
is never complete, and overrides the chat-only global rules; #54 denies
`AskUserQuestion` in the driver. A headless probe proved that
`lead_guard` blocks a Write under `app/`.

**First ticks.** Tick 1's gate found that §10 claimed the GitHub ruleset
as enforced without a check (#57) and filed three follow-ups (one a
duplicate of #28). Tick 2 dispatched #57. USD 0.30 to 1.20 per tick.

## 2026-11-27 — v0.5.0 — milestone gate

**What happened.** The gate passed with three process findings. The
host has no PostgreSQL 18 client, so `bin/ci` on a clean checkout needed
a `psql` and `pg_dump` shim from the pinned image. Review comments gave
metrics in different formats. Handoff PR #126 changed a control file
without the `owner: lead` label.

**Root cause.** The README assumes host clients that only the Dev
Container provides. §12 lists the metrics but no layout. The lead labels
its pull requests by hand.

**What changed.** Every final review comment has one metrics block: wall
time, rounds, input, output and cache-read tokens, defects. Every lead
pull request gets `owner: lead` when it opens.

**Metrics.** 12 pull requests, 10 approved first time, 2 change rounds,
3 review defects; about 166 minutes of implementer time (median about
10.5); about 40M tokens with cache.

**Protocol feedback.** §12 could fix the metrics layout. A host
PostgreSQL 18 client, or `bin/ci` always in the Dev Container, was left
to v0.6.0 planning.

## 2026-11-28 — v0.8.0 — #166 (finding admission, from Rafelo)

**What happened.** Rafelo reported (at the owner's request) that its
gates stopped converging: in about 27 hours its round 3 closed 13 of 124
issues while the gates filed 26 new S3 findings, mostly edge cases in
hand-written parsers. Monova showed the start of it: three findings on
one shell guard, `packwerk_check` (#153, #154, #158).

**Root cause.** From Rafelo's entry of 2026-11-28. The protocol defined
no severities and asked for no failure scenario, so any imaginable edge
case became an issue. No threat model said whom a guard defends against.
A hand-written matcher has an unbounded input space, a fix for the
reported string leaves its neighbour for the next audit, and the layers
recurse: guards check code, canaries check guards, gates check canaries.

**What changed.** Protocol §7 gained the finding admission rule: a
four-part failure scenario, severity by impact, a threat model per
surface, a fix per input class, parser replacement on a second
same-class finding, a redesign after three rounds, no silent S1 or S2
downgrade, and a count per component. §6 separates its two-round limit
from the redesign trigger. The gate subagent is told to apply the rule.

**Spec feedback.** None. The rule stays in the protocol, because an
adopted copy keeps the specification but not the template's process
(ADR-01).

## 2026-12-02 to 2026-12-03 — v0.9.0 — #202, #212, #223, #240 (lead_guard)

**What happened.** `lead_guard` drew findings in four v0.9.0 gates in a
row, in both directions:

1. #202: it blocked read-only commands whose only `>` sat in quoted text
   or a heredoc body, the second finding of the class in the #11 entry.
   #207 replaced the regular expression with Python's `shlex` and a thin
   layer for heredocs and comments; #203 put python3 in the Dev
   Container for the canary.
2. #212: it blocked a quoted `$(cat <<'EOF' …)` with one `"` in its body
   and argument words such as `grep -n install` or a `test/…` branch,
   and let `cat <<'EOF' | bash` write.
3. #223: it blocked `printf '%s' $'…' | bash -n` by joining `printf`'s
   raw words into the piped text, and it resolved relative paths against
   its own directory, so `cd /tmp/gate && mkdir -p engines/x` blocked
   while `cd engines/core/app/models && sed -i … user.rb` passed.
4. #240: after a `cd` to an unknown target, it blocked the lead's review
   checkout `git checkout -q --detach origin/test/<N>-…`. #225's replay
   over 4,075 historic commands had passed with this bug in it.

**Root cause.** A regular expression and a tokenizer cannot tell data
from syntax: `shlex` knows neither that `$(` opens a new quoting context
inside double quotes nor command position. Each fix then replaced the
layer the last finding named and kept two hand-written guesses on top of
the parser: the text a shell receives and the directory a relative path
means. The parser was never the whole guard. In #240 the code ignored
its own Unknown clause and git's syntax (the operand of `--detach` is
never a path), and the replay asked git about refs as they are now: the
four `test/…` branches had been deleted on merge, so their blocks looked
right and the replay notes labelled them path checkouts.

**What changed.** Both protocol §7 rules fired: a second same-class
finding on a hand-written parser, and the redesign after repeated
findings.

- #218 rebuilt the hook on shfmt's syntax tree (`shfmt -ln bash
  --to-json`, pinned by #210), read with `lead_guard.jq`; it needs no
  python3. shfmt runs from the repository, because mise's shim cannot
  find the pin from `/tmp`, where the driver starts.
- #223 gave the hook one contract, stated in its header and in protocol
  §10. Exact: literal words, `$'…'` text, the output of `echo`, `printf`
  or `cat` with literal words, and relative paths after the command's
  own literal `cd`, `pushd` and `popd`, scoped as bash scopes them.
  Unknown: block closed; a word with an expansion is judged by its
  literal rest, and a script on a shell's standard input that the hook
  cannot get exactly is blocked with its own message. Not run: a shell
  with `-n`. An ordered walk over statements replaced the `..` walk. Its
  first replay showed that blocking every `-c` or `eval` with an
  expansion would have stopped 15 allowed commands, 14 of them like
  `eval "$(mise env -s bash)"`.
- #240 made a checkout operand a revision by git's syntax (`--` after
  it, or `--detach`, `-b`, `-B`, `--orphan`), and asks git about a bare
  first operand in its own directory or the repository root. Its replay
  ran on a scratch clone with a ref for every pull request branch; only
  the four review checkouts changed verdict.

**Protocol feedback.**

- Check a parser's grammar coverage, not only its availability: `shlex`
  was in the stack, but the class it missed was the class under repair.
- A guard that needs an interpreter must have it wherever its canary
  runs.
- At a guard's third finding, write down its contract before any code
  and judge every layer against it, not only the one the finding names.
- A guard redesign replays every historic lead and gate command on
  `main` and on the branch, in a scratch clone that recreates every ref,
  directory and file they named. Read each command before labelling its
  row; a label taken from the verdict repeats the bug.
- Inputs to v0.10.0: python3 out of the Dev Container; writes the hook
  never listed (interpreter one-liners, `git stash`, `reset`, `merge`)
  stay a review row in §10.

## 2026-12-03 — v0.9.0 — #226 (GitHub blocked `pull_request_target`)

**What happened.** Between 2026-12-02 22:10 and 22:55 UTC, GitHub began
restricting `pull_request_target` on public repositories by default. The
required check `pr-check / check` runs on it, so every run on #225 ended
in `startup_failure` with no jobs, and nothing could merge. The loop saw
no change rather than a red check, and the driver paused after three
idle runs. `yutna/rafelo`'s `pr-check` (the same oss-kit workflow)
failed the same way.

**Root cause.** A GitHub default changed; neither repository did. The
oss-kit workflow never checks out pull request code; it uses the trigger
only so that its token can write on pull requests from forks.

**What changed.** The owner chose option 1 in #226: a repository Actions
policy on `yutna/monova` only (ID 20697, "allow pull_request_target for
pr-check"), for `.github/workflows/pr-check.yml` and that trigger only.
Inspect it with `GET /repos/yutna/monova/actions/policies`; undo it with
`DELETE /repos/yutna/monova/actions/policies/20697`. `yutna/rafelo` was
left unchanged.

**Protocol feedback.** A required check that never starts looks like an
idle loop. When a pull request is green except for a required check with
no run, read the run's annotation before waiting another tick. The
retrospective after the major release should check Rafelo.

## 2026-12-03 — v0.10.0 — #228 (DATA-11 row left at `review`)

**What happened.** #198 shipped core's data-class spec and canary, but
the DATA-11 row in `12_enforcement.md` stayed at `review` through three
v0.9.0 gates, each carrying it as S3.

**Root cause.** "Moving a row" in `12_enforcement.md` puts the change in
the pull request that adds the tool. Only the lead edits that file, and
the review of #198 missed it.

**Protocol feedback.** When the review of a pull request that adds a
guard and its canary finds its row still at `review`, the lead moves the
row in that pull request before merging.

## 2026-12-03 — v0.10.0 — #242 (lead_guard's run-time write targets)

**What happened.** #242 asked the lead to decide, command by command,
whether the hook judges a write whose files are not its words. One by
one, each needed a different rule; asked as one question, all had one
answer: does the hook already name everything needed to judge it?

**Root cause.** #229 had frozen the hook's option list, and gate 4 had
put `find -delete` with the writers the hook never lists. A form the
hook can judge from names it already reads (`git apply`, `patch`,
`find -exec` on `{}`, a writer fed by `xargs`) blocks closed; one that
needs a new option or primary (`--pathspec-from-file`, `find -delete`)
does not. xargs's own rule gave the test: a writer of an appended word
writes files the hook cannot see.

**What changed.** The contract gained a fourth clause, Open, listing the
forms left to review and why. Each Unknown block names its reason, so a
scratch path written through a variable says "expansion", not
"implementation path".

**Protocol feedback.** For a guard closed to new rules, a later gap goes
into the Open clause with a reason, not a rule for one more input.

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

## 2026-12-04 — v0.11.0 — #290 (this file filled its budget)

**What happened.** After v0.10.0 this file had 397 of its 400 lines, so
the next lesson would have failed `bin/ci`.

**Root cause.** Entries retold context and narrated each step, and four
entries told one `lead_guard` story across one milestone.

**What changed.** Narration went, the four entries became one, and
every issue number stayed.

**Protocol feedback.** Write an entry as its facts, not its story, and
add to a component's entry for the milestone instead of starting a new
one.

## 2026-12-04 — v0.11.0 — #302 (`scan_ruby` red on a docs change)

**What happened.** `scan_ruby` failed on a handoff-only pull request:
brakeman 8.1.1 raised `NoMethodError` (`date` for nil) in
`Brakeman.ensure_latest` while the runner had DNS and cache timeouts.
A rerun of the failed jobs passed.

**Root cause.** `bin/brakeman` adds `--ensure-latest` (the Rails
default), so the scan asks rubygems.org for the newest version. A
network failure crashes it, and a new brakeman release turns every pull
request red until the update merges.

**What changed.** Nothing yet. A red `scan_ruby` on a change with no
Ruby is rerun once before anyone reads it as a defect.

## 2026-12-04 — v0.11.0 — #314 (implementer runs without `psql`)

**What happened.** The implementer runs for #277 and #292 (#314) found
no `psql` or `pg_dump` and wrote their own shims to
`/tmp/opencode/pgbin` before `bin/ci` could run. The #293 run (#316)
started without the loop's shims on its `PATH` too.

**Root cause.** The loop prompt's dispatch passes the lead's `PATH`,
and the loop's `$STATE/pgshim` (the v0.5.0 gate's host shims) was never
on it. The lead's own reviews add the shims by hand.

**What changed.** The handoff tells every dispatch to put
`$STATE/pgshim` first on `PATH` until a v0.12.0 lead issue fixes the
loop prompt.

**Protocol feedback.** A host tool the lead needs for `bin/ci` belongs
in the dispatch environment too; check the implementer's `PATH` when
the host setup changes.

## 2026-12-04 — v0.11.0 — the gate's first attempt, again

**What happened.** The first v0.11.0 gate run used up the five-hour
limit and left no report, as the v0.10.0 one did (the #279 entry). A
second run from a clean worktree wrote the report (comment on #294).

**Root cause.** The #279 entry's feedback (the gate writes each finding
as it goes) was never filed as an issue, so nothing changed.

**What changed.** The handoff lists a v0.12.0 lead issue for the loop
prompt's gate step.

**Protocol feedback.** Protocol feedback that changes a control file
becomes a lead issue in the next milestone when it is written down.
