# Handoff

The current state of the Monova build, for a new lead session. GitHub
and `git log` win when this note disagrees with them. The process is in
[protocol.md](protocol.md).

## Goal

Monova becomes a production-ready Rails 8.1 API-only template built from
engines, with a specification in `docs/architecture/` and guards that
enforce it. Claude leads and OpenCode implements, unattended, until the
template is complete. The owner is asked only for protocol §8 decisions.

## Decisions (owner, 2026-11-26)

| ID | Decision |
| --- | --- |
| D1 | GitHub template repo, copy-and-own; no kernel-update tool in v1 |
| D2 | Clients: first-party apps and machine clients, bearer tokens |
| D3 | REST; OpenAPI 3.1 design-first YAML is the source of truth |
| D4 | PostgreSQL for primary and Solid* databases |
| D5 | RSpec; contract checks with `openapi_first`, not rswag |
| D6 | Opaque tokens stored as digests, scopes; Action Policy |
| D7 | Row-level `tenant_id` plus PostgreSQL RLS from day one |
| D8 | Engines: kernel `core`, domain engines, product engines; Packwerk |
| D9 | AR invariants; value, command and query objects; no repositories |
| D10 | Only the lead edits the specification and control files |
| D11 | Fresh headless lead run per action; OpenCode implements |
| D12 | The lead merges and closes milestones after the gate passes |
| D13 | Owner decisions through `owner-decision` issues only |
| D14 | Use the personal Claude limits; stop at 95% of the weekly limit |

Details behind D7: the runtime database role does not own tables and has
no `BYPASSRLS`; the tenant is set per transaction from the token, in jobs
too; a separate migrator role; a re-runnable role script.

Dependency conventions: every gem and npm package pinned to an exact
version; lockfiles committed; frozen installs in CI; the Gemfile grouped
by purpose with a comment per group; the RSpec ecosystem used fully
(rspec-rails, factory_bot_rails, shoulda-matchers, webmock, test-prof,
rubocop-rspec and friends), each justified in the testing file.

Markdown: `markdownlint-cli2` with default rules and no rule overrides.
Node 26.13.1 (latest LTS) and Ruby 4.0.10 pinned in `mise.toml`.

## Specification outline

Budget: at most 4,500 lines in total; topic files at most 400 lines;
the enforcement matrix and the ADR file at most 600.

| File | Prefix | Covers |
| --- | --- | --- |
| `00_README.md` | | Principles, rule format, statuses, stack, adoption |
| `01_architecture.md` | ARCH | Engines, Packwerk, surfaces, tables, layout |
| `02_api_contract.md` | API | REST, OpenAPI, versions, pages, errors, caching |
| `03_identity_access.md` | AUTH | Tokens, scopes, policies, tenancy, BOLA |
| `04_data.md` | DATA | Roles, migrations, constraints, IDs, PII, audit |
| `05_domain.md` | DOM | Logic placement, objects, events, outbox |
| `06_async_integration.md` | INT | Jobs, webhooks, outbound HTTP |
| `07_performance.md` | PERF | N+1, query budgets, caching, serialization |
| `08_security.md` | SEC | OWASP API Top 10, rate limits, secrets |
| `09_observability_ops.md` | OPS | Logs, tracing, health, deploy, backups |
| `10_testing.md` | TS | RSpec levels, contracts, canaries, CI budget |
| `11_generators.md` | GEN | Engine and endpoint generators |
| `12_enforcement.md` | | Rule to tool to status matrix |
| `13_decisions.md` | ADR | Architecture decision records |
| `14_workflow.md` | WF | Template process versus the adopter's |
| `15_working_with_ai.md` | AI | AI files, task skills, pack versus project |
| `lessons-learned.md` | | Surprises, root causes, feedback |

The development environment is a Dev Container (OPS): a PostgreSQL
service pinned by version and digest, Ruby and Node installed from
`mise.toml`, and a CI job that rebuilds the image when the pin files
change (Rafelo lesson v0.19.0). `bin/ci` runs the same inside the
container and in GitHub CI.

Rule format, statuses and precedence follow Rafelo
(`~/personal/projects/rafelo/docs/architecture/`): a rule is enforced
only with a CI tool and a canary, otherwise review. The pack-versus-project
table is built against the vendored OO pack version.

## Differences from Rafelo's way of working

| Topic | Rafelo | Monova |
| --- | --- | --- |
| Who drives OpenCode | Cron supervisor | Fresh headless lead run |
| Review | Owner-triggered rounds | Every PR, then a milestone gate |
| Merge and release | Owner | Lead, after CI and the gate |
| Spec | Written before the build | Drafted by the lead in v0.4.0 |
| Protocol for OpenCode | Long continue prompt | Agent prompts, `Issue #N` |
| OpenCode fence | Instructions only | `policies` hard denies, probed |
| Lead fence | None | `lead_guard` hook |
| Delivery | `rails new -m`, kernel update | Template copy-and-own |
| Build loop host | Host, mise, Postgres container | Same, own container |
| Adopter environment | Dev Container | Dev Container, proven in CI |
| GitHub identity | Machine user planned | Owner's account for both roles |

The build loop runs on the host, like Rafelo's: Ruby and Node from
`mise.toml`, and a PostgreSQL container pinned by version and digest,
named `monova-postgres` on `127.0.0.1:5433` (5432 belongs to
`rafelo-postgres`). Adopters get a Dev Container, and a CI job builds it
and runs `bin/ci` inside it so it cannot rot. Because both roles use the
owner's GitHub account, a GitHub approval cannot separate them; the
`REVIEW:` comment is the verdict, as in the OO-skills repository.

## State

- v0.3.0 through v0.8.0 are gated, released and closed (0.8.0 was
  #182). v0.8.0 added AUTH and DATA on top of core: core's base
  record and `core_tenants`, the per-transaction tenancy helper, the
  tenant policy helper with `TenantOwned` and the DATA-03 catalog
  check, strong_migrations with its canary, and the migration replay
  check. Its second gate passed on `main` at `7e22c3e` (comment on
  #181).
- v0.9.0's eight planned issues are closed: #184 (the tenancy helper's
  tenant tracking redesigned from AUTH-12, #191), #185 (the rollback
  check compares the schema before and after, #193), #186 (the DATA-03
  check covers every policy and view, #195), #187 (core's columns
  classified, DATA-11, #198), #188 (global users, #199), #189 (the
  enforcement matrix and handoff, #192) and #190 (memberships, #201).
- The first v0.9.0 gate failed on `main` at `bb1898b` (comment on
  #190). Its blocking findings are fixed: #197 (S1, the DATA-03 check
  missed materialized views; rebuilt from the rule, #206), #202 (S2,
  `lead_guard` reads parsed shell words, #207) and #203 (S2, the
  canary's quoted-text and heredoc cases plus python3 in the Dev
  Container, #208).
- The second v0.9.0 gate failed on `main` at `2c0dac5` (comment on
  #190). Its blocking findings:
  - S2-1: the DATA-03 check rejected valid `security_invoker` spellings.
    #211 rebuilt every per-relation predicate on PostgreSQL's own
    parsing (#217), and #214 stated DATA-03's rule for views (#216).
    With #206, the whole DATA-03 check is now rebuilt from its rule.
  - S2-2 and S2-3: `lead_guard` misread quotes inside a quoted
    `$(...)` and read data words as write commands. Both protocol §7
    rules fired, so #212 rebuilt the hook's Bash check on shfmt's
    syntax tree (#218), with shfmt pinned by #210 (#215).
  - #213 (the canary's syntax-tree input classes) merged as #219, and
    #221 (a one-double-quote heredoc case) as #222.
- The third v0.9.0 gate failed on `main` at `cb480b2` (comment on
  #190). `lead_guard` rebuilt shell input by hand and resolved relative
  words before the command's own `cd`. The lead redesigned the hook to
  judge only what the shell will run (#223, #225); #224 added its
  canary cases (#239). Protocol §10 now states the hook's contract
  (Exact, Unknown, Not run); a new finding is fixed inside it.
- `pr-check` stopped starting when GitHub began blocking
  `pull_request_target`. The owner settled #226: a repository Actions
  policy (ID 20697) allows that event for `pr-check.yml` only, on this
  repository only. #228 records it.
- The fourth v0.9.0 gate failed on `main` at `9f68288` (comment on
  #190). Its one blocking finding (S2): the hook blocked the lead's
  checkout of a `test/…` branch, a regression from #223. The lead
  fixed it inside the contract (#240, #243): checkout operands are
  judged by git's syntax, and git is asked about a bare operand.
- The fifth v0.9.0 gate passed; `VERSION` is 0.9.0 (#249) and the
  milestone closed on 2026-12-03.
- `lead_guard` has drawn findings in all four failed v0.9.0 gates, and
  both protocol §7 rules have fired on it; the next gate will look for
  this. #229 (#257) stated that the hook names no more options. #242
  stated the hook's last two gaps inside the contract: Unknown blocks
  name their reason, and writers whose files are not their words
  (`git apply`, `git am`, `patch`, a writer run by `find -exec` on `{}`
  or fed by `xargs`) block closed. The forms that need a new name
  (`--pathspec-from-file`, `find -delete`, an option value after a
  copy's target, writers the hook does not name) are a fourth clause,
  Open, left to review.
- v0.10.0 added machine clients, tokens, the opaque token value and
  AUTH-07's lookup functions. Its gate passed on `main` at `46bde8b`
  (comment on #282) with no S1 or S2; its four S3 are #283 to #286.
  `VERSION` is 0.10.0 (#287) and the milestone closed on 2026-12-04.
- The v0.10.0 gate's component counts: `lead_guard`'s run of findings
  ended there (0). The redesign rule fired for the Membership model
  (an S3 in two gates in a row), so #285 redesigns tenant-owned
  uniqueness from DATA-03 and DATA-07 rather than patching
  `membership.rb`. The next gate checks that.
- v0.11.0 is the current milestone; its scope froze with its first
  merge (#296). Closed: #289 (the spec settles the machine client key,
  the forbidden machine scopes and client revocation, #296), #253 (the
  token string out of `OpaqueToken#inspect` and `to_s`, #295), #290
  (`lessons-learned.md` under its budget, #299), #264 (webmock 4,
  #298), #267 (#242's canary cases, #300), #277 (the loop driver
  counts only a process in a `monova-impl-` unit, #301), #283 (the
  machine client and user lookups answer nil outside their key's
  format, through one `PresentedKey` check, #303), #284 (lookup
  records stop dropping writes or raising `MissingAttributeError`,
  #305), #285 (tenant-owned uniqueness redesigned, #307), #258
  (Membership's role and status as Rails enums, #309), the gate's
  #286 (the devcontainer CI job runs when `bin/ci` or its steps change,
  #310), #291 (core's Command base class and domain errors, #312),
  #292 (the 24-hour access token limit, #314), #293 (revoking a
  machine client or rotating its secret revokes its tokens, #316) and
  #294 (forbidden scopes on machine clients, #318).
- The first v0.11.0 gate failed on `main` at `756e1a0` (comment on
  #294), after an earlier attempt used up the five-hour limit and left
  no report. `bin/ci` and GitHub CI were green and all 15 issues were
  met. S2-1 is #320 (v0.11.0): a command or `Token#revoke!` called on a
  record loaded inside a `with_tenant` block that has ended returns
  success while RLS drops every write. S3-1 is #321 (no milestone):
  `MachineClient#rotate_secret!` leaves the client's tokens active and
  rotates a revoked client. Metrics: 13 implementer pull requests,
  about 195 minutes, 1 change round, 1 defect.
- The gate's component counts: the redesign rule fired for tenant-owned
  writes under RLS (an S3 in v0.10.0, an S2 now), so #320 fixes the
  class at `Command` and the tenant-owned write path, not with one more
  per-method check like #284's `record_use!`. The next gate checks
  that. `lead_guard` had its second clean gate, and #285's Membership
  redesign held, which ends that run: core's
  `TenantOwned.validates_uniqueness_within_tenant` reads the tenant
  from the query's own connection, so it holds under the `BYPASSRLS`
  migrator role too.
- v0.11.0 open: #320 is with the implementer (draft #322), dispatched
  with `$STATE/pgshim` on `PATH`. When it merges, the gate runs again.
- Since #316, core has two commands on `Monova::Core::Command`:
  `RevokeMachineClient` and `RotateMachineClientSecret`. Each revokes
  the client's tokens; a rotation keeps the previous secret for an
  overlap of at most 7 days. `RevokeMachineClient` keeps the first
  `revoked_at` by reading the in-memory record, as `Token#revoke!`
  does, so a concurrent revocation could overwrite it; the gate found
  no security effect.
- Since #314, `Token::ACCESS_MAX_LIFETIME` (24 hours) caps an access
  token's life in the model and in the `core_tokens_access_lifetime`
  check constraint; refresh tokens are not capped. An application may
  shorten the lifetime, never lengthen it past the cap (AUTH-03).
- Since #312, core has `Monova::Core::Command` (public `.call` and
  `#call` only; it opens no transaction and sets no tenant, DOM-05)
  and the domain errors, each with a code and an HTTP status (DOM-06).
  A brief for a state change names a command built on it.
- Since #305, the token and machine client lookups return read-only
  records, so any write on one raises. The one way to write is
  `TenantOwned#with_tenant`, which reloads the record inside its own
  tenant; `record_use!` raises when it writes no row. A brief that
  writes to a looked-up record names `with_tenant`.
- Since #303, `User.email_digest` answers nil for a non-string email
  instead of raising, so a future sign-in endpoint gets nil, not an
  error. `Token.find_by_presented_token` was left unchanged; #230 has
  the note for the token parser.
- Dependabot: the major updates #260 (PostgreSQL 19) and #262
  (webmock 4) were closed in favour of #263 and #264. #264 merged in
  v0.11.0; #263 waits for a host step (next steps).
- The loop driver is installed as the `monova-loop` systemd user timer
  (from 2026-11-26); see my-notes
  `manuals/asus-nuc-server/13-monova-loop.md`.

## Next steps

1. Finish v0.11.0: review #322 when it is marked ready, then run the
   gate again (protocol §7).
   Every dispatch, fixer rounds included, passes
   `--setenv=PATH="$STATE/pgshim:$PATH"`: the loop prompt's dispatch
   line passes the lead's `PATH`, which lacks the loop's `psql` and
   `pg_dump` shims (lessons-learned, 2026-12-04, #314). #320 was
   dispatched with them.
2. Plan v0.12.0 (loop action 7, when nothing before it applies) from
   these inputs, and never plan further ahead:
   - #297 (the token string out of `OpaqueToken#pretty_inspect`, `pp`,
     `to_json` and `as_json`) and #321 (the gate's S3-1), filed with no
     milestone for the milestone after v0.11.0;
   - the v0.11.0 gate's notes, with no scenario today: `Token.issue`
     accepts a revoked machine client and a grant can race a
     revocation, and `PresentedKey` answers nil for an ASCII-8BIT client
     ID from an HTTP Basic header (both inputs for the token endpoint);
     `core_machine_client_revoked` has no locale or fragment entry
     (API-09, with the machine client endpoints); `12_enforcement.md`
     "Today" omits core's `Command` and the two machine client commands;
   - #263 (PostgreSQL 19). Before it is dispatched, the lead moves the
     host's `monova-postgres` container to 19, with nothing else in
     flight, and records that server change in my-notes (comment on
     #263);
   - the deferred items in the v0.11.0 planning notes (comment on
     #289): refresh rotation, reuse detection and the 90-day family cap
     for the token endpoint, after two DOM-06 questions are settled;
     the base controller accepting only `access` tokens; a password
     change revoking the user's tokens in every tenant (a spec
     decision); membership suspension and removal revoking tokens; the
     purge job, which needs core's base job (INT-01); and `bin/db-roles`
     for production databases (DATA-02);
   - single-column foreign keys skip RLS, with AUTH-08 as their
     defense (a v0.10.0 gate note, no scenario today);
   - Rails `enum` bang methods (`suspended!`, `owner!`, and `Token`'s
     `kind` ones) write a state without a command, which DOM-08
     forbids. An agent calling `membership.suspended!` would skip the
     suspension command and leave the member's tokens live. Plan it
     with membership suspension (#309 review);
   - DATA-16's wording on seeds, a lead decision (#307 review);
   - a lead issue: the loop prompt's dispatch line puts
     `$STATE/pgshim` on the implementer's `PATH` (#314 lesson);
   - a lead issue: the loop prompt's gate step (action 5) tells the gate
     to write each finding and the `bin/ci` result to `$STATE` as it
     goes, so a run cut short by a limit leaves them behind (the gate
     lost a run to the five-hour limit in v0.10.0 and v0.11.0);
   - budget: the specification is at 4,492 of its 4,500 lines on
     `333d247`, so every spec issue replaces text instead of adding it.

## After the major release

The owner decided (2026-11-26): only when both Monova and Rafelo are
finished (both released, no loop, supervisor or open work running, and
the only remaining input is feedback from people using the templates),
the lead runs a retrospective of both repositories' lessons and ways of
working, then Rafelo changes to work the way Monova does. Either one may
finish first; wait for the other. The lessons
also feed Mycelia. Until then, keep every process lesson in
`docs/architecture/lessons-learned.md` so the retrospective has its
material.

## Open questions

- None. (Settled: a headless `claude -p --output-format stream-json
  --verbose` run emits a `rate_limit_event` with the five-hour and
  seven-day utilization and reset times; the driver records it.)
