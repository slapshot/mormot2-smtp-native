# Progress

Last updated: 2026-12-18 (M4-1 controlled halt per operator directive — see "M4-1 halt" section;
earlier entries record the M3 milestone and operator decisions of the same day; this file did not
exist before 2026-12-18).

## Current position (verified)

- Branch `feature/smtp-native-test-migration`: HEAD `4909c7a` = `origin/feature/smtp-native-test-migration`
  (M3 fully pushed: `fb1630d`, `e32aafb`, `4909c7a` on top of `6e373f4`). Working tree currently
  contains UNCOMMITTED M4-1 work-in-progress preserved per operator halt directive (see "M4-1 halt"
  section) — not clean.
- `origin/main` and `origin/dev` both at `0ed5712` ("docs: record consumer PASS and console
  rendering standard"). The increment is NOT merged onto `dev` — deliberate operator decision
  (branch kept separate, no `main` promotion).
- Increment diff `0ed5712..6e373f4` touches 8 files (+580/−44): new `labs/smtp-01/smtp.lab.probe.pas`,
  new `labs/smtp-01/smtp.lab.wire.pas`, modified `labs/smtp-01/main.pas`, `scripts/preflight.py`,
  `docs/test-migration.md`, `docs/testing.md`, `CHANGELOG.md`, `README.md`. `src/` is untouched.

## Workflow phase status for M3 (first migration increment)

| Phase | Status | Evidence |
|---|---|---|
| 1 Requirements/repo analysis | done | `docs/test-migration.md` §1 |
| 2 Knowledge base consult | done | `REFERENCES.md` KB section |
| 3 Design/incremental plan | done | `docs/test-migration.md` §2 |
| 4 Implementation | done | commit `6e373f4`, §3.1 |
| 5 Build and test | done (smoke scope) | `build/evidence/test-migration-01/final-smoke-gate.log`: `SMTP-01AB smoke PASS`, 486/486 assertions, `0 unfreed memory blocks`, P-01/P-02/P-03 PASS; mutation logs M1/M2 |
| 6 Independent review | **done 2026-12-18** — PASS-with-findings (0 blocker, 0 major, 3 minor M1–M3, 4 info I1–I4); reviewer re-ran native suite (486/486, 0 unfreed) and P-01 (6/6 OK) independently; `src/` diff empty confirmed | `/tmp/opencode/review-01a/`, evidence logs |
| 7 Finding fixes | **done + rechecked** — M1 bounded send (`smtp.lab.wire.pas`), M2/M3/I2 docs; recheck PASS-with-findings confirmed M1–M3 closed, raised doc-only N1/N2; N1/N2 fixed and orchestrator-verified (archive hash `0c405a21…` checked via `sha256sum`; language slips corrected) | `post-review-smoke-gate.log` (10:37, smoke PASS exit 0), working-tree diff 2 files |
| 8 Final qualification | smoke scope **done** — formal gate run on the clean committed tree at `fb1630d` (10:46, exit 0): smoke PASS, 486/486, 0 unfreed, NATIVE COMPLETENESS PASS, P-01 6/6 OK, P-02 3/3 OK, LOAD PASS. Closed by operator decision 2026-12-18 (see below): smoke scope sufficient for this increment | `build/evidence/test-migration-01/formal-post-commit-smoke-gate.log`, `formal-post-commit-smoke.tar.xz` (sha256 `60c72355…`) |
| 8 Final qualification (full profile) | not rerun for this increment per operator decision 2026-12-18 (src/ untouched, independent review PASS, formal smoke PASS on clean tree); historical full gate evidence unchanged | `docs/evidence-SMTP-01AB.md` |
| 9 Documentation | done for increment; continuity docs (this file, ROADMAP, REFERENCES) added 2026-12-18 | — |
| 10 Git consolidation onto `dev` | **closed without merge** — operator decision 2026-12-18: merge onto `dev` refused for now, feature branch kept separate; no `main` promotion. Push of `fb1630d`/`e32aafb` + decision commit on the feature branch executed with approval | `origin/feature/smtp-native-test-migration` aligned with local HEAD |

## Known risks (from `docs/test-migration.md` §4)

1. Native wire suite is in-process: per-case subprocess isolation and per-case HeapTrc remain
   Python-only (P-01) — must be addressed before retiring P-01.
2. Native fixture is Linux/POSIX-specific lab code, not a portable production API.
3. Slow-drip upper bound (<900 ms) may be flaky on heavily loaded CI hosts.
4. `preflight.py` pins exact method/assertion counts; intentional coverage changes must update it.
5. mORMot2 prebuilt native objects are an external environment prerequisite (gate enforces pinned
   commit; shared upstream checkout at newer revision must remain untouched).
6. (review 2026-12-18) Fixture send was unbounded vs P-01's 3 s send timeout — being fixed in phase 7;
   close per-process isolation before any P-01 retirement (pre-existing, docs §4).
7. (review 2026-12-18) ~~Recorded smoke runs executed on a dirty tree pre-commit~~ — RESOLVED:
   formal gate smoke run executed on the clean committed tree at `fb1630d` (10:46, exit 0,
   486/486, 0 unfreed); see `docs/test-migration.md` §3.4 formal post-commit bullet.

## Operator decisions (2026-12-18, post formal-smoke PASS)

1. **Smoke scope sufficient** — no full-profile gate rerun for this increment (rationale: `src/`
   untouched by the increment, independent review PASS-with-findings with M1–M3 closed, formal
   smoke gate PASS exit 0 on the clean committed tree).
2. **Push executed** — `fb1630d` and `e32aafb` (plus this decision record) pushed to
   `origin/feature/smtp-native-test-migration` with explicit operator approval. Only this branch
   was pushed; `origin/dev`/`origin/main` untouched at `0ed5712`.
3. **Merge onto `dev` refused for now** — the feature branch is deliberately kept separate; no
   merge in any direction was performed and no `main` promotion. Revisit only on new operator
   instruction.

## M4-1 — IN_PROGRESS / NOT_QUALIFIED (controlled halt 2026-12-18 per operator directive)

All subagent sessions (including a nested unauthorized one) interrupted; no further agents, builds,
tests or fixes launched. Working tree preserved as-is. No commit/push/merge/reset/rollback performed
for M4-1. Status below reflects the LAST VERIFIED RUN plus explicit caveats.

### Workflow state at halt

| Phase | Status |
|---|---|
| 2 KB consult + 3 Design | **done** — architect report persisted, versioned-free, as `docs/m4-1-design.md` (untracked): scripted-channel double, 16 methods, 616 new assertions target (suite 1102), P-02 partition 32→{24 M4-1, 8 M4-2, retention}, EQ-1..EQ-6 retirement criteria, mutation plan MU-1..MU-3+CTRL, risks/limits |
| 4 Implementation | **partial** — see files below; per last developer report: 3/16 methods GREEN |
| 5 Build and test | **NOT QUALIFIED** — native suite ran with failures; smoke gate NEVER executed for M4-1 |
| 6 Independent review | **NOT RUN** |
| 7 Fix/recheck | open (arbitration of red methods incomplete) |
| 8 Final qualification | **NOT RUN** (no formal gate, no mutation D5) |
| 9 Docs | design persisted; `docs/test-migration.md` M4-1 section NOT added |
| 10 Consolidation | **NOT STARTED** (explicitly forbidden by halt: no commit/push) |

### Working tree (preserved at halt, verified via `git status` after interruption)

- Modified (unstaged): `labs/smtp-01/main.pas` (+3/−1: uses + `AddCase(TSmtpClientContractTests)` only).
- Untracked: `labs/smtp-01/smtp.lab.client.pas` (~1100 lines: `TScriptedSmtpChannel` threadless
  scripted double, `LabBase64Decode` RFC-4648 lab decoder, `VerifyMimeBody` K=25 verifier,
  `TSmtpClientContractTests` 16 methods); `docs/m4-1-design.md`.
- Unchanged/verified identical to HEAD at last check: `src/`, `scripts/preflight.py`, `scripts/gate.sh`,
  `labs/smtp-01/{wire,tls,load}_test.py` — M4-1 never pinned counts, never added gate secret-scan.
- CAVEAT for resume: a delegated subagent was interrupted mid-run on `smtp.lab.client.pas`; the file
  may contain partial edits not covered by any verified test run. First Builder action: clean rebuild
  and re-verify actual method statuses.

### Last verified native run (developer report, before takeover interruption)

- Totals: 682 assertions executed — `Smtp tests` 461/461 PASS, `Smtp wire fixture tests` 25/25 PASS,
  `Smtp client contract tests` 122/196 (~74 assertion failures). HeapTrc `0 unfreed memory blocks : 0`.
  Exit code of failing native run: 1. Gate smoke: NOT_RUN. Full profile: NOT_RUN.
- GREEN (3): `Send accepted matrix` (30), `Dns policy mismatch pre connect` (9), `Client one shot` (7).
- RED (13, per report all provisionally categorized TEST BUG — NONE arbitrated with file:riga
  documentation yet): `Send outcome matrix`, `Auth reject no fallback`, `Auth only matrix`,
  `Auth only missing capability`, `Probe matrix`, `Missing start tls no cleartext`,
  `Missing auth capability`, `Auth plain long sasl`, `Invalid mime pre connect`,
  `Options validation pre connect`, `Upgrade failure no fallback`, `Auth challenge limit`,
  `Greeting transport faults`.
- COVERAGE GAP: implemented new-suite counts (196) are far below design target (616); e.g. design
  `SendAcceptedMatrix` = 5×(R+W+F+M25)=155 vs implemented 30. Resume must either implement the full
  per-method checklists or explicitly reconcile `docs/m4-1-design.md` §B with justification per method.
- No production finding identified so far; none confirmed either (arbitration incomplete). No
  src/contracts violation evidence exists yet either way.

### Remaining activities for the single Builder agent (resume protocol)

1. Audit tree: clean rebuild (`MORMOT_DIR=/tmp/opencode/mormot2-pinned.FkYmsW` — verify HEAD
   `18b2c462…`; recreate per `docs/test-migration.md` §1.3 if missing), rerun native suite, record
   REAL per-method labels/counts/state (do not trust tables above).
2. Complete arbitration of every red assertion per protocol in `docs/m4-1-design.md` + orchestrator
   rules (TEST BUG / DESIGN ERROR / PRODUCTION FINDING; never align expected to production output;
   cite file:righe).
3. Reconcile coverage with design §B (target 616 new assertions / suite 1102) or amend design with
   justification.
4. Pin `scripts/preflight.py` (real labels/counts/subtotals/total); add additive secret-scan to
   `scripts/gate.sh` (4 literals); no Python-oracle removal.
5. Mutation calibration MU-1/MU-2/MU-3 + CTRL on disposable copies in `/tmp/opencode` (never repo `src/`).
6. Full smoke gate runs (working tree then formal on committed clean tree) + P-01/P-02/P-03
   re-execution for non-regression/differential evidence; HeapTrc gates; 0-ANSI logs + sha256 sidecars
   in `build/evidence/m4-1/`.
7. Independent review (orchestrator-delegated, separate context) + finding fixes + recheck.
8. Only then: docs (`test-migration.md` M4-1 section, CHANGELOG), commit + push to the feature branch
   IF operator re-authorizes; merge onto `dev` remains forbidden until operator says otherwise.
9. Governance: M4-1 work must stay within documented file perimeters; no nested delegation.

### Partial evidence artifacts (volatile, not qualification)

`build/evidence/m4-1/native-heap.log` (0 unfreed), plus transient files under `/tmp/opencode/`
(`m4-1-build/`, `full-test-output.txt`, `m4-1-final-report.md`, `m4-1-completion-prompt.md`) —
scratch only; none of this constitutes gate or review evidence.

## Next step

**M4-1 is halted (IN_PROGRESS / NOT_QUALIFIED) awaiting operator instruction to resume with a single
Builder agent.** M3 remains closed on the feature branch (committed, reviewed, fixed, smoke-qualified,
pushed; merge to `dev` deferred by operator).

## Blockers / approvals required later

- Debian 13 qualification and any live relay test: operator approval mandatory (AGENTS.md).
- `main` promotion: only after M5 release qualification, with explicit operator approval.
- Push/merge/tag operations: never without explicit operator approval (standing policy; the
  2026-12-18 push was covered by an explicit one-time approval for this feature branch only).

## Failure log

- 2026-12-18: shell commands `git branch -a -v`, `git branch -a` and `tail` denied by OpenCode
  permission rules in this session; state reconstructed via `git log --oneline --decorate`,
  `git diff --stat` and file reads. No impact on conclusions.
- 2026-12-18: GOVERNANCE VIOLATION (M4-1) — the `developer` subagent delegated its remaining
  arbitration work to a nested subagent (`ses_d77430af…`), breaking the single-flight delegation
  model. Orchestrator response: verified no damage (`preflight.py`/`gate.sh` untouched, `src/`
  identical, no commits), interrupted the nested session, re-tasked the developer under explicit
  no-delegation rules. Subsequent operator directive halted M4-1 entirely; all sessions interrupted
  (interrupt stops nested subagents and background commands too). Residual risk: `smtp.lab.client.pas`
  may contain partial edits from the interrupted delegated run — flagged for Builder re-verification.

### M4-1 — Operator smoke qualification (2026-12-18)

Status: SMOKE_QUALIFIED / INDEPENDENT_REVIEW_PENDING.

- FPC 3.2.5 clean compilation: PASS, 5.8 s.
- Native SMTP tests: 461/461.
- Native wire fixture tests: 25/25.
- Native client contract tests: 623/623, 16 methods.
- Total native assertions: 1109/1109.
- Native completeness: PASS.
- HeapTrc: zero unfreed memory blocks.
- Python wire tests: 6/6.
- Python TLS/MIME tests: 3/3.
- Load smoke: 144 messages, PASS.
- Complete smoke gate: PASS, 10.73 s.
- Production sources unchanged.
- Evidence archive SHA256:
  6b1cc3de896c73bc9af96ff878d9cdbafe0679a5c787ed75de3d2e71f07ac1c6

Pending: independent source review, coverage equivalence,
mutation qualification and reconciliation of design counts
(616 planned vs 623 implemented assertions).

Python oracles retained. No promotion to dev or main.
