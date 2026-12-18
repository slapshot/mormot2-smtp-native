# Progress

Last updated: 2026-12-18 (state reconstructed from Git and versioned docs only; this file did not
exist before this date).

## Current position (verified)

- Branch `feature/smtp-native-test-migration`, HEAD `fb1630d` ("test: bound native wire fixture
  sends and add continuity docs") on top of `6e373f4` (pushed to `origin`); `fb1630d` is local-only,
  NOT pushed; working tree clean after the 2026-12-18 consolidation commit.
- `origin/main` and `origin/dev` both at `0ed5712` ("docs: record consumer PASS and console
  rendering standard"). The increment is NOT merged onto `dev`.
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
| 8 Final qualification | smoke scope **done** — formal gate run on the clean committed tree at `fb1630d` (10:46, exit 0): smoke PASS, 486/486, 0 unfreed, NATIVE COMPLETENESS PASS, P-01 6/6 OK, P-02 3/3 OK, LOAD PASS. Remaining: operator decision on full-profile rerun, push and merge to `dev` | `build/evidence/test-migration-01/formal-post-commit-smoke-gate.log`, `formal-post-commit-smoke.tar.xz` (sha256 `60c72355…`) |
| 8 Final qualification (full profile) | not rerun for this increment; historical full gate evidence unchanged | `docs/evidence-SMTP-01AB.md` |
| 9 Documentation | done for increment; continuity docs (this file, ROADMAP, REFERENCES) added 2026-12-18 | — |
| 10 Git consolidation onto `dev` | blocked on phases 6–8 + operator approval | — |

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

## Next step

Review, fixes and local consolidation are complete (phases 6–8 smoke scope done, commits `fb1630d`
local on top of pushed `6e373f4`). Awaiting operator decisions: (a) full-profile gate rerun scope,
(b) push of `fb1630d` to `origin`, (c) merge `feature/smtp-native-test-migration` → `dev`.
No remote operation has been performed.

## Blockers / approvals required later

- Merge `feature/smtp-native-test-migration` → `dev`: after independent review, needs operator OK.
- Full-profile gate rerun: expensive; decide after review.
- Debian 13 qualification and any live relay test: operator approval mandatory (AGENTS.md).
- Push/merge operations: never without explicit operator approval.

## Failure log

- 2026-12-18: shell commands `git branch -a -v`, `git branch -a` and `tail` denied by OpenCode
  permission rules in this session; state reconstructed via `git log --oneline --decorate`,
  `git diff --stat` and file reads. No impact on conclusions.
