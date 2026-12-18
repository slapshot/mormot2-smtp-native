# Roadmap

Authoritative plan derived from `docs/evidence-SMTP-01AB.md`, `docs/evidence-SMTP-01C.md`,
`docs/test-migration.md` and `docs/QUALIFICATION-CHECKLIST.md`. Status words: done (evidence in
repo), candidate (implemented, awaiting independent review), pending (no work started).

## M1 — Standalone extraction and full gate (SMTP-01A/B) — done

- Eight production units under `src/`, native suite and three Python oracles extracted.
- Full standalone gate passed on Linux x86-64; record: `docs/evidence-SMTP-01AB.md`.

## M2 — Independent consumer qualification (SMTP-01C) — done

- Separate clean consumer project, public API only, 8/8 scenarios PASS, 8/8 zero-leak HeapTrc.
- Record: `docs/evidence-SMTP-01C.md`. Consumer regression `b6acc3b` asserts rejected MIME outcome.

## M3 — Native test migration, first increment (SMTP-NATIVE-TEST-01A/B/C) — done (smoke scope; on feature branch)

- Inventory, coverage matrix and duplication assessment (01A) — done, `docs/test-migration.md` §1.
- Migration architecture with independent FPC RTL socket fixture (01B) — done, §2.
- `TSmtpWireFixtureTests` (6 methods, 25 assertions) + shared `RunWireProbe` + exact native
  completeness in `scripts/preflight.py` (01C) — implemented, smoke-qualified locally 2026-12-18,
  committed on `feature/smtp-native-test-migration` as `6e373f4` (qualification candidate).
- Review closed 2026-12-18 (PASS-with-findings; M1–M3 fixed, formal smoke PASS on clean tree).
  Operator decision 2026-12-18: increment committed and pushed on `feature/smtp-native-test-migration`
  (smoke scope sufficient, no full-profile rerun); merge onto `dev` deliberately deferred, branch
  kept separate; `main` promotion out of scope.

## M4 — Migration follow-ups (from `docs/test-migration.md` §4) — pending

1. Native migration of P-02 TLS-independent client contracts and error/outcome matrix.
2. Native TLS/MIME oracle for the 30-case matrix (cert fixtures, independent MIME verifier).
3. Native evidence for dot-stuffing, AUTH PLAIN/LOGIN, long SASL, diagnostics redaction.
4. Native load/concurrency oracle replacing P-03 responsibilities (kept differential).
5. Runner negative qualification + complete mutation campaign before any Python suite retirement.

## M5 — Release qualification — pending (gates open in QUALIFICATION-CHECKLIST)

- Independent security/lifecycle review and fault qualification of hard-deadline limits.
- Debian 13 qualification and explicit operator-approved relay tests (operator approval required;
  never inside automated gates).
- Evidence review and release promotion (operator approval required for push/merge/tag).

## Standing constraints

- Develop on `dev`; `main` promotion only after qualification. No live relay in automated gates.
- Python oracles retained until native parity and independent-oracle coverage are demonstrated.
- Console output standard in `AGENTS.md` applies to every new gate script.
