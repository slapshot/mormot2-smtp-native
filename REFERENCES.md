# References

Pins recorded from executed evidence, not assumptions. Primary record:
`build/evidence/test-migration-01/final-smoke-gate.log` (2026-12-18).

## Toolchain (as used by the smoke gate on 2026-12-18)

| Item | Pin | Source of record |
|---|---|---|
| OS/kernel | Linux x86-64, `Linux 6.12.122+deb13-amd64` | gate log line 3 |
| FPC | 3.2.5 `[2026-11-11]`, `/usr/local/bin/fpc`, sha256 `1720852b9415e8db1257310527223fd2868e0c3246f2e4756acfb59e19bcc07b` | gate log lines 25–26 |
| mORMot2 (pinned) | `18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff` | `scripts/mormot-pin.env`, gate log line 25 |
| Shared upstream checkout | newer revision `2c73a064…`, NOT used for builds, treated read-only | `docs/test-migration.md` §1.3 |
| OpenSSL | 3.5.10 (1 Dec 2026), debian-amd64 | gate log lines 4–8 |
| Python | 3.13.5 (stdlib only) | gate log line 14 |
| Build flags | `-MDelphi -O1 -g -gl -gh -Tlinux -Px86_64 -Se10 -B` (HeapTrc `-gh` gate) | gate log line 28 |

Native static objects for mORMot2 (`static/x86_64-linux`) are an external prerequisite, not stored
in the pinned commit; the gate verified a clean clone of the pinned commit.

## Repository documents

- Agent constraints and console output standard: `AGENTS.md`
- Migration assessment/architecture/evidence: `docs/test-migration.md`
- Full qualification record (historical): `docs/evidence-SMTP-01AB.md`
- Consumer qualification record: `docs/evidence-SMTP-01C.md`
- Testing policy: `docs/testing.md`; checklist: `docs/QUALIFICATION-CHECKLIST.md`
- Architecture/API/contracts: `docs/architecture.md`, `docs/api.md`, `docs/contracts.md`

## Raw evidence (gitignored, kept private)

`build/evidence/test-migration-01/`: baseline/final/increment smoke logs, mutation logs M1/M2,
preflight negative log, `SMTP-01AB-smoke.tar.xz` (+ `.sha256`).

## Knowledge base and references (read-only)

- Shared KB: `~/MyProjects/Dev-Projects/knowledge/software-engineering-knowledge` (read-only).
  Consulted selectively via `BOM.md` / `KNOWLEDGE-INDEX.md` on 2026-12-18; KB git revision was NOT
  pinned this session (shell outside the workspace is denied by permissions) — stamp it at the next
  consultation that drives an architectural or testing decision.
- Qualified labs: `~/MyProjects/Dev-Projects/labs/mormot2-labs`
- Official framework source: `~/MyProjects/Dev-Projects/pascal/mORMot2-upstream` (read-only)
