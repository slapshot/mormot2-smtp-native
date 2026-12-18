# M4-1 design — native client-contract migration of P-02 TLS-independent scope

Author: `architect` subagent session, 2026-12-18. Persisted by the orchestrator for review and
implementation traceability. Repository baseline: branch `feature/smtp-native-test-migration`,
HEAD `4909c7a5c6a3608d8eefe2230468243667f7b5dd`. KB revision consulted: `4583006ae9d991dfa69bd55764a4b3408f066b25`.
Framework pin verified present: mORMot2 `18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff`.

## 0. Decision summary

New lab unit `labs/smtp-01/smtp.lab.client.pas` with `TScriptedSmtpChannel : TInterfacedObject, ISmtpChannel`
(an in-process, synchronous, threadless scripted double) driving the real `TSmtpClient` through all
TLS-independent contracts of P-02. Seam is existing public API: `TSmtpClient.Create(ISmtpChannel)`
(`src/mormot.ext.smtp.client.pas:54,68`); session TLS proof is external by contract
(`src/mormot.ext.smtp.session.pas:66`). **No `src/` change is required for any M4-1 scope.**
Alternatives rejected: loopback-TCP double (cannot complete post-TLS flow without certificates;
would duplicate N-02), hybrid (parser/timeout already covered by N-02/P-01), per-case subprocess
runner (deferred to a dedicated future increment; P-02 retains per-process isolation meanwhile).

Suite registration: `TSmtpClientContractTests` added as third case in `TSmtpSuite.Smtp` (`main.pas`).
Total native target: 486 + 616 = **1102 assertions**, 16 new published methods. Assertion counts are
arithmetic targets from fixed checklists; reconcile exactly at first GREEN run and pin in
`scripts/preflight.py` in the same commit (deviation = plan update, never expected-adjusting).

## A. Key design points

- Double script: ordered steps — `Connect` (literal Host/Port), scripted reply fragments, literal
  expected writes, `UpgradeTls` (literal Host/CaFile, scripted status), …; records every `WriteChunk`
  (sizes + concatenation); on deviation sets `ErrorText := 'step N: unexpected write'` (never payload),
  absorbs further writes, returns `ioClosed` on reads; exhausted script = closed peer; injectable
  per-step faults (`ioTimeout/ioError/ioClosed`) without wall-clock; DATA body captured with RFC 5321
  §4.5.2 unstuffing independent of chunk boundaries. Exposes `CommandTranscript`, `Body`, I/O counts,
  `WriteStepCount`, chunk sizes, `ErrorText`.
- Independent oracle: expected wire literals derived from RFC 5321/4954/2045/2047/4648 and synthetic
  inputs, never from production output. Design-time Base64 literals (independent encoder, Python
  stdlib, not a runtime gate dependency): SASL short `AGZpeHR1cmUtdXNlcgBmaXh0dXJlLXBhc3N3b3Jk`
  (51-char line ≤ 510 → single-step `AUTH PLAIN <b64>`); LOGIN `Zml4dHVyZS11c2Vy`, `Zml4dHVyZS1wYXNzd29yZA==`,
  challenges `334 VXNlcm5hbWU6` / `334 UGFzc3dvcmQ6`; long SASL (password 1024×`p`): 1384 chars =
  prefix `AGZpeHR1cmUtdXNlcgBw` + `cHBw`×341; 1395 > 510 → two-step, wire line+CRLF 1386 B → client
  chunks 1024+362; MIME values `U01UUCBUZXN0IENhZsOp` (From display), `Q2FmZsOo` (Subject),
  `cGxhaW4NCi5kb3QNCi4NCg==` (plain), `PHA+Y2Fmw6k8L3A+` (html), `AAEC/w==` (attachment).
- Independent MIME verifier: lab-local decoder from RFC 4648 (not `mormot.core.buffers`, which the
  product uses for encoding); boundary parsed generically from headers (production boundary
  constants NOT hardcoded); fixed checklist **K=25** (see B.2).

## B. Methods (16; labels to be taken from first real run output — [U1])

Fixed blocks: **R**=4 (`Ord(Outcome/Phase)`, `ReplyCode`, `Ord(Io)` via CheckEqual);
**P**=6 (`Verified`,`PlainAvailable`,`LoginAvailable` Check + `Phase/ReplyCode/Io` CheckEqual), **P7**=+`Authenticated`;
**W**=1 transcript equality via **`Check(...,'wire transcript mismatch (redacted)')`** — never CheckEqual on
credential-bearing strings (CheckEqual failure prints values, `mormot.core.test.pas:894-927`; Check prints
only the message, `:860-866`); **F**=1 `CheckEqual(D.ErrorText,'')`; **Z**=5 zero-I/O counts;
**M**=25 MIME checklist. Shared stimulus = synthetic message identical to `DeliveryProbe`
(`main.pas:303-313`), `O.Host='localhost'`, `O.EhloName='fixture.invalid'`, `O.Port=587`, `O.BudgetMs=3000`,
`O.CaFile='ca.pem'` (pass-through asserted only).

| # | Method | Assertions | Stimulus → expected oracle | P-02 mapping |
|---|---|---:|---|---|
| 1 | `SendAcceptedMatrix` | 155 = 5×(R+W+F+M) | 5 variants: implicit+plain; starttls auto→PLAIN; starttls auto login-only→LOGIN; starttls login; implicit+none → `soAccepted/250/ioOk`, full transcript EHLO→(STARTTLS→EHLO)→AUTH→MAIL→RCPT→DATA→body→`.`→QUIT, MIME K25, no write after QUIT | implicit-plain, auto-plain, auto-login, starttls-login, implicit-noauth |
| 2 | `SendOutcomeMatrix` | 168 = 7 + 4×32 + 33 | rcpt-550 (no DATA/body), final 451→2, final 550→3, peer-close after terminator→`4/spFinalReply/0/ioClosed`, final 251→4, lost-quit→`1` with QUIT attempted despite write fail | rcpt-reject, final-451, final-550, lost-final, bad-final, lost-quit |
| 3 | `AuthRejectNoFallback` | 14 = 2×(R+W+F+1) | explicit and auto PLAIN rejected 535 → `3/spAuth/535`; zero further writes (no LOGIN fallback, no MAIL); `WriteStepCount` pinned | auth-reject, auto-reject-no-fallback |
| 4 | `AuthOnlyMatrix` | 30 = 3×(P7+W+F+1) | `CheckAuthentication` starttls auto→PLAIN; implicit login-only→LOGIN; 535 → no QUIT, no further writes | auth-only-plain, auth-only-login, auth-only-reject |
| 5 | `AuthOnlyMissingCapability` | 10 = P7+W+F+1 | secure EHLO advertises only `XAUTH` decoy → `Verified=1, Authenticated=0`; no AUTH, no QUIT | auth-only-no-capability |
| 6 | `ProbeMatrix` | 18 = 2×(P+W+F+1) | Probe authNone implicit (PLAIN+LOGIN) and starttls login-only (`PLAIN 0 LOGIN 1`; pre-TLS capabilities not reused, `client.pas:171`); transcript ends QUIT; no AUTH/MAIL | probe-implicit, probe-starttls |
| 7 | `MissingStartTlsNoCleartext` | 7 = R+W+F+1 | EHLO without STARTTLS (decoy `XSTARTTLS`) → `0/spEhlo/250/ioOk`; no cleartext write after EHLO (`WriteStepCount=1`) | missing-starttls |
| 8 | `MissingAuthCapability` | 7 = R+W+F+1 | secure EHLO with `XAUTH` decoy → `0/spEhloSecure/250`; no AUTH/MAIL (`WriteStepCount=3`) | missing-auth |
| 9 | `AuthPlainLongSasl` | 34 = R+W+F+M+3 | bare `AUTH PLAIN` → `334 ` → literal 1384-char response in **chunks 1024+362** (3 dedicated checks) → 235 → submission | plain-long-secret |
| 10 | `InvalidMimePreConnect` | 10 = R+Z+1 | Subject `bad#13#10Bcc: injected` → `soRejected/spNew/0/ioInvalid`; Z=0 before free; after free `CloseCount=1` | test_invalid_header_no_connection |
| 11 | `DnsPolicyMismatchPreConnect` | 9 = 3+P6 | REAL `TMormotSmtpChannel.Create(True,'192.0.2.1',False)` + Probe(host localhost, 587, starttls, authNone). Fail-fast preconditions: `GetKnownHost('localhost')=127.0.0.1`; `ValidSmtpIPv4('192.0.2.1',False)=True`. Expect `Verified=0,Plain=0,Login=0, spNew/0/ioInvalid` (= P-02 `VERIFIED 0 … IO 4`); rejection before `OpenBind` (`channel.mormot.pas:96-103`); no real DNS/TCP/CLI | test_live_dns_mismatch_before_connect |
| 12 | `ClientOneShot` *(ext)* | 24 = 6+8+10 | second Send and Probe on used client → default records, I/O counts unchanged; no implicit retry (`FUsed`) | contract `docs/contracts.md:3` |
| 13 | `OptionsValidationPreConnect` *(ext)* | 83 = 4×9+1×11+3×12 | 8 invalid variants (Port=0; BudgetMs=600001; numeric host; empty password; creds w/ authNone; authNone check-auth; empty user; `#0` password) → `ioInvalid`, **Z=0** per variant | bounded inputs |
| 14 | `UpgradeFailureNoFallback` *(ext)* | 14 = 2×(R+W+F+1) | `UpgradeTls`→`ioError`: starttls `0/spUpgradeTls/0/ioError, ReadCount=3`; implicit `0/spImplicitTls/0/ioError, ReadCount=0`; no post-upgrade writes | client aspect of tls_reject |
| 15 | `AuthChallengeLimit` *(ext)* | 7 = R+W+F+1 | LOGIN third `334` → stop at limit (`FAuthChallenges<2`, `session.pas:134`), `0/spAuth/334/ioOk`, no further writes | AUTH challenge limit |
| 16 | `GreetingTransportFaults` *(ext)* | 26 = 6+6+7+7 | injected faults: greeting ioClosed/ioTimeout → `2/spGreeting/0/…`; final ioTimeout (terminator armed) → `4`; body write ioClosed → `2/spBody/0/ioClosed`, terminator never written | client failure paths |

Non-duplication table vs N-01/N-02 (see partition rationale below): M4-1 tests client ORCHESTRATION +
wire scripts + zero-I/O + transcripts; N-01 keeps session/parser/composer unit levels; N-02 keeps
adapter/wall-clock/timeouts. M4-1 methods use no sockets, threads, sleeps or DNS (except #11 fail-fast
preconditions).

## C. Partition P-02 (32 scenarios) → {M4-1: 24, M4-2: 8, retention: all during M4-1}

Matrix subcases → method#variant: implicit-plain 1v1; probe-implicit 6v1; probe-starttls 6v2;
auth-only-plain 4v1; auth-only-login 4v2; auth-only-reject 4v3; auth-only-no-capability 5; auto-plain 1v2;
auto-login 1v3; auto-reject-no-fallback 3v2; plain-long-secret 9; starttls-login 1v4; implicit-noauth 1v5;
missing-starttls 7; missing-auth 8; auth-reject 3v1; rcpt-reject 2v1; final-451 2v2; final-550 2v3;
lost-final 2v4; bad-final 2v5; lost-quit 2v6; invalid-header-no-connection 10; live-dns-mismatch 11.
TLS/certificate subcases → M4-2 (retention P-02 meanwhile): probe-wrong-ca, auth-only-wrong-ca,
sni-implicit, sni-starttls, wrong-host, wrong-ca, cn-only, expired (8). Note: docs said "30 matrix
subcases"; real count `tls_test.py:306-341` = 30 subcases + 2 standalone methods = 32 scenarios [U5 resolved].

Transversal retention until §E met: real TLS handshake/cert validation end-to-end, per-process
HeapTrc + exit-code + secret-scan per scenario, subprocess timeout, Python `email` MIME parse, CLI
`--delivery` surface. Retirement of any P-02 part requires EQ-1..EQ-6 below + explicit operator approval.

## D. Increment steps (dependencies 1→2→3→4→5→6; sequential, max 2 build jobs)

1. Double + verifier + methods 1,4,6; `main.pas` registration; provisional `preflight.py` entries.
   Exit: clean build (0 warnings in lab units), GREEN, `0 unfreed`, counts reconciled, no secrets in logs.
2. Methods 2,3,5,7,8,9,14,15,16; preflight pin. Exit: GREEN; outcomes 1/2/3/4 and no-fallback asserted;
   chunk 1024+362 asserted.
3. Methods 10,11,12,13; preflight pin. Exit: GREEN; zero-I/O asserted; DNS mismatch via API only.
4. Gate hardening (additive): `scripts/gate.sh` secret-scan on `native.log` for 4 literals
   (`fixture-user`, `fixture-password`, b64 password, b64 SASL short) → FAIL if present; final exact
   preflight pin (16 methods / total 1102 target). Exit: smoke gate exit 0 end-to-end; P-01 6/6,
   P-02 3/3, LOAD PASS unchanged.
5. Mutation calibration on disposable copies (`/tmp/opencode/…`, never repo `src/`): MU-1 acceptance
   boundary `session.pas spFinalReply Code=250 → Code in [250,251]` → `SendOutcomeMatrix` bad-final
   outcome 1≠4 (and N-01 `AcceptanceBoundary`); MU-2 `client.pas` initial-response threshold
   `Length(Response)+11<=510 → False` → `SendAcceptedMatrix`/`AuthOnlyMatrix` fail via
   `ErrorText='step N: unexpected write'` (contract deviation, not fixture failure); MU-3 `WriteBody`
   `BeginTerminator` moved after terminator write → `lost-final` outcome 2≠4; CTRL: legal refactoring
   (extract chunking helper) stays GREEN. Record diff, command, exit code, failed labels per mutation.
6. Docs + evidence + commit: this file updated with real counts/labels, `docs/test-migration.md` M4-1
   section, `docs/testing.md`, `CHANGELOG.md`; formal smoke gate on committed clean tree; independent
   review before consolidation.

## E. Equivalence criteria for future P-02 retirement (NOT applied in M4-1)

EQ-1 coverage bijection (table C reviewed/signed by independent reviewer). EQ-2 differential GREEN:
3 consecutive formal smoke runs + 1 full run, native and P-02 both PASS, zero divergences; every
divergence arbitrated with documentation, never automatic expected update. EQ-3 mutation sensitivity:
≥2 production mutations fail the native tests **on the intended assertion** and P-02 independently on
the corresponding case; ≥1 legal refactoring stays GREEN on both. EQ-4 native per-scenario subprocess
runner qualified (per-process `0 unfreed`, classified exit codes, output secret scan, negative proofs:
missing method / filtered case / failed assertion / unexpected exception / injected leak all detected).
EQ-5 redaction parity (gate native secret scan + Check-not-CheckEqual rule, 0 occurrences). EQ-6
retirement only with EQ-1..EQ-5 + explicit operator approval.

## F. Risks and declared limits

1. Double simulates TLS proof: defects inside the real TCP/TLS adapter invisible to M4-1 → covered by
   P-02 retention + M4-2; boundary documented.
2. Double/production co-drift on legitimate wire changes → literal RFC-derived scripts, review.
3. In-process isolation: crash aborts suite, leaks suite-aggregate only → P-02 per-process retained
   until runner (EQ-4) is qualified. Declared M4-1 limit.
4. No wall-clock in double: budget/timeouts remain N-02/P-01 territory; no new sleep/timing assertions.
5. DNS environment dependency: fail-fast precondition `GetKnownHost('localhost')=127.0.0.1` inside
   method 11 before any resolution; no resolver fallback exercised.
6. Credential printing on failure: Check-not-CheckEqual redaction rule + additive gate secret scan.
7. Preflight pins drift → same-commit pinning; direction of failure is safe (gate FAIL).
8. Pinned clone in /tmp volatile → recreate per `docs/test-migration.md` §1.3 recipe if absent.

## G. Cost estimate (not measured)

+~1000 lab lines build <1s extra; new methods in-process ≈ <0.1s; smoke profile unchanged otherwise.
Full profile not required for M4-1 (operator scope decision); 1 full run recommended before any future
retirement decision (EQ-2). No new environment dependencies.

## UNVERIFIED register (to close in implementation/review)

- [U1] exact TSynTestCase labels of 16 methods → take from first real run output.
- [U2] `Date:` header literal layout (`Sun, 06 Dec 2026 12:00:00 +0000`) tokens at pin → verify at first run.
- [U3] subprocess spawn API for future runner → not needed in M4-1.
- [U4] assertion totals 616/1102 are checklist arithmetic → reconcile at first GREEN, then pin.
- [U5] resolved: 32 scenarios (30 subcases + 2 standalone).
- [U6] `Check` failure output body full read → defense in depth via gate secret scan.
- [U7] baseline reuse across docs-only commits → moot: full smoke re-run performed in M4-1.
