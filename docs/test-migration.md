# SMTP Native test migration — assessment, architecture and first increment

Status: baseline revision `0ed57125eb00ac8d6726ad19ddf5f62ad4d8bd1c` on branch `feature/smtp-native-test-migration`; working tree originally clean. Implementation scope: SMTP-NATIVE-TEST-01A/01B/01C first increment. Production units under `src/` are unchanged. Evaluation environment: Linux x86-64, FPC 3.2.5 (`/usr/local/bin/fpc`), official mORMot2 `18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff`, OpenSSL 3.5.10, Python 3.13.5. The historical evidence in [SMTP-01AB](evidence-SMTP-01AB.md) remains the full qualification record; this document records the migration baseline and the smoke evidence run.

## 1. Assessment (SMTP-NATIVE-TEST-01A)

### 1.1 Test inventory

| ID | Asset | Kind / level | Cases | Independent oracle / checks | Gate role |
|---|---|---|---|---|---:|
| N-01 | `labs/smtp-01/main.pas` `TSmtpTests` | Native unit/state-machine (`TSynTestCase`) | 8 methods, 461 assertions | Pure protocol, MIME and endpoint expectations | Native `TSynTestsLogged` run, HeapTrc |
| N-02 | `labs/smtp-01/smtp.lab.wire.pas` `TSmtpWireFixtureTests` | Native black-box loopback TCP integration (`TSynTestCase`, added) | 6 methods, 25 assertions | Independent fixture on FPC RTL sockets; scripted wire and expected outcomes | Native `TSynTestsLogged` run, HeapTrc |
| N-03 | `labs/smtp-01/main.pas` `--probe` / `smtp.lab.probe.pas` | Native CLI probe over TCP | 2 phases (greeting/EHLO) | Python wire fixture records raw wire; native fixture asserts exact command | Invoked by P-01; shared by N-02 |
| P-01 | `labs/smtp-01/wire_test.py` | Python black-box TCP oracle | 6 tests | Independent Python sockets, per-process output/exit/HeapTrc, exact wire | Smoke and full gate |
| P-02 | `labs/smtp-01/tls_test.py` | Python black-box TLS/MIME oracle | 3 methods: 30 matrix subcases, invalid-header pre-connect, DNS mismatch pre-connect | OpenSSL certificate fixtures, Python TLS server, Python `email` MIME parser, secrets scan, per-process HeapTrc | Smoke and full gate |
| P-03 | `labs/smtp-01/load_test.py` | Python black-box concurrency/load oracle | Smoke: 6 workloads / 144 messages; full: 18 / 18,000; NODELAY A/B: 32 / 2,048 | Independent threaded Python TLS server, MIME and Message-ID checks, sample/FD/thread counts, TSynLog secret scan, per-process HeapTrc | Smoke/full profiles |
| E-01 | `examples/consumer/template/scripts/fixture.py` | External consumer black-box TLS fixture | 8 scenarios (2 modes × 4 actions) | Independent Python TLS/MIME oracle, pinned component gitlink, secret scan, HeapTrc | Separate consumer gate |
| L-01 | `labs/smtp-01/main.pas` `--relay-live` | Operator-only live relay runner | Manual | Policy tests only; no live relay in automated gates | Never run by automated gate |

### 1.2 Requirements, invariants and existing coverage

| Requirement / invariant | Native coverage | Python / external coverage |
|---|---|---|
| Incremental bounded reply parsing: CRLF strictness, multiline, 512-byte line, 64 lines, 1024-byte chunk, malformed/overflow rejection | N-01 `Fragmentation`, `InvalidReplies`, `Limits`; N-02 wire cases | P-01 `bad_line`, `oversize`, `eof_mid_reply`, fragmentation |
| One-shot session state machine, implicit TLS and STARTTLS phases, AUTH challenge limits, acceptance boundary `soUncertain` | N-01 `StartTlsStates`, `AcceptanceBoundary`, `Failures` | P-02 matrix (in conjunction with client/channel) |
| Mandatory TLS, hostname/SAN verification, SNI independent of numeric peer, no cleartext fallback | Endpoint/state primitives in N-01 | P-02 wrong CA/host, CN-only, expired, SNI, missing STARTTLS, auth-only probes |
| Bounded global monotonic deadline, timeout/closed mapping, no negative deadline wrap | N-02 `SlowDripGlobalBudget`, `Timeout`, `EofMidReply`; parser ops covered by N-01 | P-01 `slow_drip_global_budget`, `timeout`, `eof_mid_reply` |
| MIME deterministic construction, Base64/RFC 2047, injection rejection, attachment bounds, dot-stuffing | N-01 `MimeValidation` (composer-level) | P-02 full MIME parse of wire body; P-03 load body; E-01 consumer body |
| Endpoint policy: DNS identity vs numeric loopback/private validation | N-01 `EndpointValidation` | P-02 live DNS mismatch before connect |
| Credential redaction and diagnostics | No secret printing in probe output | P-02/P-03/E-01 output and TSynLog scans |
| Ownership/lifecycle: one-shot client, closed channel/socket, no leaked memory or descriptors | N-01/N-02 process HeapTrc; N-02 fixture cleanup asserts | P-01/P-02/P-03 per-process HeapTrc, FD/thread checks, consumer HeapTrc |

### 1.3 Dependencies and prerequisites

- Native compilation requires FPC 3.2.5 and the exact mORMot2 checkout from `scripts/mormot-pin.env` with its preinstalled native static objects (`static/x86_64-linux`). Those objects are not stored in the pinned Git commit; the local verification used a clean clone of the pinned commit with the already installed objects copied read-only. The current shared upstream checkout was at a newer revision (`2c73a064…`) and was not modified or used.
- Automated gates require Python 3 standard library, OpenSSL, Bash, Git, GNU coreutils, xz and flock for the existing Python oracles. The new native wire suite adds no external dependency: it uses FPC RTL `Sockets`/`BaseUnix` and `TThread` only in `labs/`.
- No live relay, credential, filesystem persistence or network egress is used by the automated gates.

### 1.4 Duplications and gaps before migration

- P-01 and the new native wire fixture overlap on six TCP/parser/timeout responsibilities; both are intentionally retained during migration. P-01 additionally isolates each probe in a subprocess and checks its HeapTrc file, while N-02 exercises the shared `RunWireProbe` function in-process under the suite HeapTrc gate.
- TLS/certificate validation, full wire-to-MIME parsing, DNS policy and multi-worker load remain Python-oracle responsibilities. Native coverage of those boundaries is not yet equivalent.
- Native completeness previously used a minimum assertion floor (`>=459`), which could not detect an omitted new case. It now matches exact per-method results and the aggregate (486 assertions).
- No production defect was found; no production file was changed.

## 2. Migration architecture (SMTP-NATIVE-TEST-01B)

- **Native suite structure stays mORMot2-native:** `TSynTestsLogged` + `TSynTestCase`, published methods, one `Smtp` group. Responsibilities are separated into protocol/state tests (`TSmtpTests`) and network-fixture black-box tests (`TSmtpWireFixtureTests`), not by multiplying runner frameworks.
- **Black-box fixture independence:** `smtp.lab.wire.pas` creates an ephemeral loopback listener with FPC RTL sockets, sends scripted fragments with controlled delays, records raw client commands and enforces bounded accept/read/send waits. It does not use the production parser, session, channel adapter or mORMot2 networking. `MSG_NOSIGNAL` prevents a disconnected fixture peer from raising `SIGPIPE`; listener and connection are closed in `finally` and the thread is joined before freeing.
- **One probe path:** `smtp.lab.probe.pas` owns `RunWireProbe`, which drives the production `TMormotSmtpChannel` and `TSmtpReplyParser` through greeting and EHLO phases. The existing CLI `--probe` and the new native test methods call the same function, preserving equivalence with P-01 and keeping output free of arbitrary remote text.
- **Oracle separation:** expected wire commands, scripted replies, statuses, timeouts and elapsed bounds are fixed in the test/fixture, not derived by calling the production implementation. P-01 remains an independent Python socket oracle against the same probe function.
- **Error handling and timeouts:** fixture accept 4 s, command read 3 s, client budgets 100–1500 ms as in P-01; the slow-drip case asserts the monotonic global budget (`IO 1` within 900 ms) rather than merely per-chunk inactivity.
- **HeapTrc:** native gate builds with `-gh` and requires `0 unfreed memory blocks` at suite exit. Per-scenario process isolation and per-process HeapTrc remain in P-01 until a future native runner qualifies it.
- **Completeness and mutation calibration:** `preflight.py --native-log` now checks every method label and exact assertion count, case subtotals, total and success marker. Isolated production mutations in disposable copies demonstrated sensitivity (see section 3.4) without modifying production sources.
- **Migration policy:** keep all Python suites until native parity and independent-oracle coverage are demonstrated; no production change or Python deletion is part of this increment.

## 3. First increment (SMTP-NATIVE-TEST-01C)

### 3.1 Implemented files

| File | Change |
|---|---|
| `labs/smtp-01/smtp.lab.probe.pas` | New lab unit: shared `RunWireProbe` extracted unchanged in behavior from the old CLI probe. |
| `labs/smtp-01/smtp.lab.wire.pas` | New lab unit: independent FPC socket fixture and `TSmtpWireFixtureTests` with six published methods. |
| `labs/smtp-01/main.pas` | Uses the probe unit; `Probe` prints its output; `TSmtpSuite.Smtp` registers `TSmtpWireFixtureTests`. |
| `scripts/preflight.py` | Replaces the historical assertion floor with exact per-method/case native completeness validation. |
| `docs/testing.md`, `docs/test-migration.md`, `CHANGELOG.md` | Documentation of the migration and increment evidence. |

### 3.2 Native test coverage added

| Native method | Assertions | Stimulus | Oracle expectation |
|---|---:|---|---|
| `FragmentedGreetingAndMultiline` | 4 | 1-byte fragments with 10 ms delay, multiline `250` reply | `PROBE_OK`, replies `220`/`250`, exact `EHLO fixture.invalid\r\n`, no fixture error |
| `BadLine` | 4 | Bare LF in `220 bad\n` | Nonzero probe, `PARSE_ERROR`, no complete reply |
| `Oversize` | 4 | 507 payload bytes beyond `220 ` (513-byte line) | Nonzero probe, `PARSE_ERROR` |
| `EofMidReply` | 4 | Partial `220 incom` then EOF | Nonzero probe, `IO 2` (closed), no complete reply |
| `SlowDripGlobalBudget` | 5 | 12 fragments across 80 ms intervals, 220 ms budget | Nonzero probe, `IO 1` (timeout), elapsed < 900 ms |
| `Timeout` | 4 | Partial greeting, 400 ms fixture delay, 100 ms budget | Nonzero probe, `IO 1` (timeout) |

### 3.3 Equivalence with Python `wire_test.py`

| P-01 Python test | N-02 native method | Same production path | Same fixture stimulus / expected oracle |
|---|---|---|---|
| `test_fragmented_greeting_and_multiline` | `FragmentedGreetingAndMultiline` | `RunWireProbe` | Byte fragments, delayed multiline reply, exact EHLO wire, `PROBE_OK` |
| `test_bad_line` | `BadLine` | `RunWireProbe` | Bare LF rejected as `PARSE_ERROR` |
| `test_oversize` | `Oversize` | `RunWireProbe` | 507-byte payload over line limit rejected |
| `test_eof_mid_reply` | `EofMidReply` | `RunWireProbe` | Partial reply then close, no completed reply |
| `test_slow_drip_global_budget` | `SlowDripGlobalBudget` | `RunWireProbe` | Fragments within inter-chunk timeout but exceeding global 220 ms budget, elapsed < 900 ms |
| `test_timeout` | `Timeout` | `RunWireProbe` | Partial greeting and 100 ms budget timeout |

Difference retained explicitly: P-01 executes each probe in a child process and checks a separate HeapTrc report; N-02 shares the native suite process and relies on the gate's `-gh` report. Both suites were executed against the same probe implementation in the final smoke gate.

### 3.4 Executed evidence (local, 18 December 2026)

All raw logs/archives remain under ignored `build/evidence/`; only synthetic fixtures were used.

- **Build (baseline final run, 09:01):** clean native build with FPC 3.2.5, pinned mORMot2 `18b2c462…`: `312534 lines compiled, 5.6 sec`, 50 upstream warnings, 0 warnings in component/lab units. The preserved archive copy from this run is `build/evidence/test-migration-01/SMTP-01AB-smoke.tar.xz` (sha256 `3ab5aa9f…`, with matching `.sha256` sidecar verified).
- **Native suite:** 486/486 assertions, 0 failed. `Smtp tests`: 461/461 across 8 methods. `Smtp wire fixture tests`: 25/25 across 6 methods. `preflight.py --native-log`: `NATIVE COMPLETENESS PASS`.
- **HeapTrc gate:** native suite process reported `0 unfreed memory blocks : 0`.
- **Python independent suites (retained):** P-01 `Ran 6 tests ... OK`; P-02 `Ran 3 tests ... OK` (including the 30-case matrix, invalid-header and DNS-mismatch cases); smoke load P-03 completed 6 workloads / 144 submissions with `LOAD PASS`.
- **Gate:** `SMTP_PROFILE=smoke bash scripts/gate.sh` returned exit code 0 and `===== SMTP-01AB smoke PASS =====`. Full 18,000-message profile was not rerun; historical full evidence is unchanged.
- **Independent second run (09:08, historical):** a separate complete smoke run at 09:08 originally produced archive `build/evidence/SMTP-01AB-smoke.tar.xz` with sha256 `3e3cd191…` (distinct from the `3ab5aa9f…` baseline copy preserved in `build/evidence/test-migration-01/`). That archive was subsequently overwritten by the post-review run at 10:37 and is no longer available on disk. The review confirmed its input-hashes byte-identical to the committed content and re-executed both native (486/486, 0 unfreed, exit 0) and P-01 (6/6 OK) against the binary produced by this run.
- **Post-review run (10:37, fix M1/M2/M3):** gate smoke rerun at `2026-12-18T10:37:15+01:00` on HEAD `6e373f4` plus the working-tree fixes M1/M2/M3 applied to `labs/smtp-01/smtp.lab.wire.pas`. Log: `build/evidence/test-migration-01/post-review-smoke-gate.log` (29672 byte, 0 ANSI). Results: SOURCE PREFLIGHT PASS; `312547 lines compiled, 6.0 sec`; 50 warnings upstream, 0 in component/lab; 0/486 failed; `! All tests passed successfully.`; NATIVE COMPLETENESS PASS; `0 unfreed memory blocks : 0`; P-01 `Ran 6 tests in 0.773s OK`; P-02 `Ran 3 tests in 1.931s OK`; LOAD PASS; `===== SMTP-01AB smoke PASS ===== exit 0`. Archive `build/evidence/SMTP-01AB-smoke.tar.xz` overwritten by this run, sha256 `0c405a21565f89b9558d2b00265afcadd1a26c8a7c04946c59efa180ad352669`. Input-hashes byte-identical to the current working tree (src/labs/scripts); reviewer independently re-executed the resulting binary in `/tmp` confirming 486/486, 0 unfreed, exit 0, preflight PASS, P-01 6/6 OK. Note: a formal gate run on the clean committed tree remains a follow-up step and was not executed as part of this docs fix.
- **Formal post-commit run (10:46):** gate smoke rerun at `2026-12-18T10:46:53+01:00` on the clean committed tree at HEAD `fb1630d` (recorded in the log together with an empty `git status --short`; branch ahead of `origin`, nothing pushed). Results: SOURCE PREFLIGHT PASS; `312547 lines compiled, 5.7 sec`; `50 warning(s) issued`, all in upstream mORMot2 units, 0 in component/lab; `Total assertions failed for all test suits: 0 / 486`; `! All tests passed successfully.`; NATIVE COMPLETENESS PASS; `0 unfreed memory blocks : 0`; P-01 `Ran 6 tests in 0.774s OK`; P-02 `Ran 3 tests in 1.947s OK`; LOAD PASS (6 workloads / 144 submissions); `===== SMTP-01AB smoke PASS =====` exit 0. Log: `build/evidence/test-migration-01/formal-post-commit-smoke-gate.log` (29527 byte, 0 ANSI, sha256 `8e4fbac3880258b2454bc5b5266145175e048311f84424dcaabe6dc610e86f97`). Archive: `build/evidence/test-migration-01/formal-post-commit-smoke.tar.xz` sha256 `60c723555631f39b41ac8c7ec1bc4cea36bf60fa7abb32ae471220838d48b1e6` (`.sha256` sidecar verified). This run overwrote `build/evidence/SMTP-01AB-smoke.tar.xz`; the 10:37 post-review archive was preserved beforehand as `build/evidence/test-migration-01/post-review-smoke.tar.xz` (sha256 `0c405a21565f89b9558d2b00265afcadd1a26c8a7c04946c59efa180ad352669`, sidecar verified).
- **Mutation calibration (disposable copies, production tree untouched):**
  - M1: change `SMTP_REPLY_LINE_MAX = 512` to `1024` in a copy. Native suite failed as expected (`Limits` 1/134, wire `Oversize` 1/4; exit 1, 2/486 failed). P-01 independently failed only `test_oversize` (`PARSE_ERROR` missing; observed `REPLY 220\nIO 2\n`).
  - M2: accept bare LF instead of `psMalformed` in a copy. Native suite failed as expected (`Invalid replies` 3/32, wire `BadLine` 1/4; exit 1, 4/486 failed). P-01 independently failed only `test_bad_line`.
  - Both mutations confirmed that the native wire tests fail for the intended boundary rather than for fixture startup errors.

## 4. Findings, residual risks and roadmap

### Findings and risks

1. No production finding; production sources and public API are unchanged.
2. The native wire suite is an in-process black-box suite; per-case subprocess isolation and per-case HeapTrc remain a Python-only capability. This is acceptable while P-01 is retained, but must be addressed before retiring P-01.
3. The native fixture is Linux/POSIX-specific (`BaseUnix`/`Sockets`), matching the project's current Linux x86-64 scope. It is not intended as a portable production API.
4. The slow-drip assertion uses a wall-clock upper bound (<900 ms against a 220 ms budget); this is intentional slack and should be monitored on loaded CI hosts.
5. Exact native methods/assertion counts are now part of `preflight.py`; intentional coverage changes must update those expectations together with tests.
6. The pinned mORMot2 static objects remain an external environment prerequisite, as documented in README; the gate correctly enforces the pinned commit.

### Next increments

1. Migrate TLS-independent client contracts and error/outcome matrix from P-02 into native `TSynTestCase` methods using an independent scripted channel/TCP fixture, including invalid MIME pre-connect and DNS policy rejection.
2. Add a native TLS/MIME oracle for P-02's 30-case matrix: certificate fixtures (valid, wrong CA, hostname mismatch, CN-only, expired, SNI), TLS server fixture independent of production adapter, and an independent MIME verifier. Retain P-02 as differential oracle until qualified.
3. Add native evidence for dot-stuffing, AUTH PLAIN/LOGIN challenge paths, long SASL response, and diagnostics redaction; preserve Python wire checks for cross-implementation parity.
4. Migrate P-03 load/concurrency/lifecycle verification to a native independent threaded TLS oracle, including HeapTrc per process, FD/thread balance, Message-ID uniqueness and TSynLog secret scan; keep Python load as independent comparator.
5. Run runner negative qualification (missing method, filtered case, failed assertion, unexpected exception), complete mutation campaign and independent review before considering any Python suite retirement. No Python test is removed in this increment.
