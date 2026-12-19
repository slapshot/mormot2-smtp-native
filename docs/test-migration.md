# SMTP Native test migration — assessment, architecture and increments

Status: baseline revision `0ed57125eb00ac8d6726ad19ddf5f62ad4d8bd1c` on branch `feature/smtp-native-test-migration`; working tree originally clean. Implementation scope: SMTP-NATIVE-TEST-01A/01B/01C first increment, SMTP-NATIVE-TEST-02 continuation (§5). Production units under `src/` are unchanged. Evaluation environment for §1–§3: Linux x86-64, FPC 3.2.5 (`/usr/local/bin/fpc`), official mORMot2 `18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff`, OpenSSL 3.5.10, Python 3.13.5; the §5 runs were executed on Linux 7.3.6-17-omarchy x86-64, FPC 3.2.5 (sha256 `1720852b9415e8db1257310527223fd2868e0c3246f2e4756acfb59e19bcc07b`), same mORMot2 pin, OpenSSL 4.1.1, Python 3.14.10. The historical evidence in [SMTP-01AB](evidence-SMTP-01AB.md) remains the full qualification record; this document records the migration baseline and the smoke evidence runs.

## 1. Assessment (SMTP-NATIVE-TEST-01A)

### 1.1 Test inventory

| ID | Asset | Kind / level | Cases | Independent oracle / checks | Gate role |
|---|---|---|---|---|---:|
| N-01 | `labs/smtp-01/main.pas` `TSmtpTests` | Native unit/state-machine (`TSynTestCase`) | 8 methods, 461 assertions | Pure protocol, MIME and endpoint expectations | Native `TSynTestsLogged` run, HeapTrc |
| N-02 | `labs/smtp-01/smtp.lab.wire.pas` `TSmtpWireFixtureTests` | Native black-box loopback TCP integration (`TSynTestCase`, added) | 6 methods, 25 assertions | Independent fixture on FPC RTL sockets; scripted wire and expected outcomes | Native `TSynTestsLogged` run, HeapTrc |
| N-03 | `labs/smtp-01/main.pas` `--probe` / `smtp.lab.probe.pas` | Native CLI probe over TCP | 2 phases (greeting/EHLO) | Python wire fixture records raw wire; native fixture asserts exact command | Invoked by P-01; shared by N-02 and N-05 |
| N-04 | `labs/smtp-01/smtp.lab.client.pas` `TSmtpClientContractTests` | Native client contract suite on an in-process scripted channel double (delivered by SMTP-NATIVE-TEST-01 M4-1, present at the §5 baseline) | 16 methods, 623 assertions | Wire literals derived from RFC 5321/4954/2045/2047/4648 and from the synthetic fixture inputs, never from production output; lab-local Base64 decoder and MIME verifier | Native `TSynTestsLogged` run, HeapTrc |
| N-05 | `labs/smtp-01/smtp.lab.wire.pas` `TSmtpWireProcessTests` + `smtp.lab.process.pas` | Native black-box wire parity in an **isolated child process** (`TExternalProcess`, added by §5) | 6 methods, 61 assertions | Same independent FPC socket fixture as N-02; candidate is the real built binary re-executed with `--probe`, own HeapTrc report, exit code, captured output, elapsed bound, descriptor balance | Native `TSynTestsLogged` run, per-child HeapTrc |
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
| Ownership/lifecycle: one-shot client, closed channel/socket, no leaked memory or descriptors | N-01/N-02 process HeapTrc; N-02 fixture cleanup asserts; N-05 per-child HeapTrc, child reaping, fixture thread join and descriptor balance | P-01/P-02/P-03 per-process HeapTrc, FD/thread checks, consumer HeapTrc |

### 1.3 Dependencies and prerequisites

- Native compilation requires FPC 3.2.5 and the exact mORMot2 checkout from `scripts/mormot-pin.env` with its preinstalled native static objects (`static/x86_64-linux`). Those objects are not stored in the pinned Git commit; the local verification used a clean clone of the pinned commit with the already installed objects copied read-only. The current shared upstream checkout was at a newer revision (`2c73a064…`) and was not modified or used.
- Automated gates require Python 3 standard library, OpenSSL, Bash, Git, GNU coreutils, xz and flock for the existing Python oracles. The new native wire suite adds no external dependency: it uses FPC RTL `Sockets`/`BaseUnix` and `TThread` only in `labs/`.
- No live relay, credential, filesystem persistence or network egress is used by the automated gates.

### 1.4 Duplications and gaps before migration

- P-01 and the new native wire fixture overlap on six TCP/parser/timeout responsibilities; both are intentionally retained during migration. P-01 additionally isolates each probe in a subprocess and checks its HeapTrc file, while N-02 exercises the shared `RunWireProbe` function in-process under the suite HeapTrc gate. §5 status: closed for the wire scope — N-05 reproduces subprocess isolation, per-child HeapTrc, exit code and elapsed bound natively; P-01 is retained only as a differential oracle.
- TLS/certificate validation, full wire-to-MIME parsing, DNS policy and multi-worker load remain Python-oracle responsibilities. Native coverage of those boundaries is not yet equivalent. §5 status: partially closed by N-04 for the TLS-independent client contracts (scripted channel double, no real TLS handshake); certificate/identity rejection over a real TLS handshake, the live DNS policy path, multi-worker load and the consumer fixture are still open.
- Native completeness previously used a minimum assertion floor (`>=459`), which could not detect an omitted new case. It now matches exact per-method results and the aggregate (486 assertions at the §3 increment, 1109 at the §5 baseline with N-04, 1170 after §5).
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
2. The native wire suite is an in-process black-box suite; per-case subprocess isolation and per-case HeapTrc remain a Python-only capability. This is acceptable while P-01 is retained, but must be addressed before retiring P-01. §5 status: addressed for the wire scope by N-05; still open for the TLS/MIME (P-02), load (P-03) and consumer (E-01) scopes.
3. The native fixture is Linux/POSIX-specific (`BaseUnix`/`Sockets`), matching the project's current Linux x86-64 scope. It is not intended as a portable production API. §5 extends the same scope: `smtp.lab.process.pas` resolves the candidate through `/proc/self/exe` and counts descriptors through `/proc/self/fd`.
4. The slow-drip assertion uses a wall-clock upper bound (<900 ms against a 220 ms budget); this is intentional slack and should be monitored on loaded CI hosts.
5. Exact native methods/assertion counts are now part of `preflight.py`; intentional coverage changes must update those expectations together with tests.
6. The pinned mORMot2 static objects remain an external environment prerequisite, as documented in README; the gate correctly enforces the pinned commit.

### Next increments

1. Migrate TLS-independent client contracts and error/outcome matrix from P-02 into native `TSynTestCase` methods using an independent scripted channel/TCP fixture, including invalid MIME pre-connect and DNS policy rejection. **Delivered at the §5 baseline by N-04 (M4-1), smoke-qualified, independent review pending.**
2. Add a native TLS/MIME oracle for P-02's 30-case matrix: certificate fixtures (valid, wrong CA, hostname mismatch, CN-only, expired, SNI), TLS server fixture independent of production adapter, and an independent MIME verifier. Retain P-02 as differential oracle until qualified. **Open.**
3. Add native evidence for dot-stuffing, AUTH PLAIN/LOGIN challenge paths, long SASL response, and diagnostics redaction; preserve Python wire checks for cross-implementation parity. **Delivered at the §5 baseline by N-04 for the scripted-double level; wire-level redaction over a real handshake stays with item 2.**
4. Migrate P-03 load/concurrency/lifecycle verification to a native independent threaded TLS oracle, including HeapTrc per process, FD/thread balance, Message-ID uniqueness and TSynLog secret scan; keep Python load as independent comparator. **Open.**
5. Run runner negative qualification (missing method, filtered case, failed assertion, unexpected exception), complete mutation campaign and independent review before considering any Python suite retirement. No Python test is removed in this increment. **Partially delivered by §5.5 for the N-05 harness (CTRL + MU-1/MU-2/MU-3); the native preflight runner qualification and the full campaign remain open.**
6. Replace the Python source/completeness preflight with a native Object Pascal verifier and provide a zero-Python native gate. **Delivered by §6 for the native gate; `scripts/preflight.py` is retained because the comparative gate still runs the Python oracles.**

## 5. Second increment (SMTP-NATIVE-TEST-02) — isolated-process wire parity

Scope executed in this increment: native subprocess TCP parity with P-01 (N-05). No production source, public API or mORMot2 pin change; no Python oracle removed. TLS/MIME, load and consumer scopes were not started (§5.7).

### 5.1 Implemented files

| File | Change |
|---|---|
| `labs/smtp-01/smtp.lab.process.pas` | New lab unit: `TSmtpChildRun`, one-shot supervision of the candidate binary in an isolated child with its own HeapTrc report, plus `ProcessDescriptorCount` for the descriptor balance. Observations only, no expectations. |
| `labs/smtp-01/smtp.lab.wire.pas` | `TSmtpWireFixture` moved from the implementation to the interface so both observation boundaries share one fixture; new `TSmtpWireProcessTests` (6 published methods) and the `TSmtpWireProcessObservation` record. |
| `labs/smtp-01/main.pas` | `TSmtpSuite.Smtp` registers `TSmtpWireProcessTests` between the in-process wire case and the client contracts. |
| `scripts/gate.sh` | Exports `SMTP_EVIDENCE_DIR="$EVIDENCE"` for the native suite run (see finding F-2). No other behavior change. |
| `scripts/preflight.py` | Exact completeness expectations extended with the `Smtp wire process tests` case (6 methods, 61 assertions, aggregate 1170). |
| `docs/test-migration.md`, `docs/testing.md`, `CHANGELOG.md` | Migration matrix corrected against the real baseline (N-04 was undocumented) and this increment recorded. |

### 5.2 Design decisions

- **Single responsibility and ownership.** `TSmtpChildRun` owns exactly one child execution: it resolves the candidate, builds a minimal environment, starts the process, waits within a monotonic budget, drains the captured output, reads the child HeapTrc report and writes the per-case artifacts. It owns its `TExternalProcess` and terminates it with a bounded kill before release. Judgement (expected exit code, output, wire bytes, elapsed bound) stays in the test case, as required for oracle independence.
- **No callbacks.** `TExternalProcess` at the pin has no `CallbackFailures`; per KB `native-qualification` EP-01 an exception in an output callback could truncate the captured output while the child still exited zero. N-05 therefore sets no `OnOutput`/`OnError`: the pump accumulates into the internal buffer under `fOutputSafe` and `ReadAvailable` is consumed after `WaitFor`, which waits for process exit *and* output EOF.
- **Explicit minimal child environment.** Only `HEAPTRC=log=<case>-heap.log` is passed, without `roEnvAddExisting`. With that flag the inherited suite `HEAPTRC` would precede the new pair in `envp` and the child would write into the parent report (finding F-4). `RUN_PROCESS` supplies `roStdinNull` and `roStderrMerge`; `roCloseChildren` keeps the child process group under supervision until release.
- **One fixture, two boundaries.** N-02 observes `RunWireProbe` in the suite process; N-05 observes the same six stimuli against the real built binary re-executed with `--probe`. Sharing `TSmtpWireFixture` avoids a second, divergent implementation of the independent oracle.
- **No shared test case across threads.** The fixture is a `TThread` owned by the executing test method, started and joined inside it; `TSynTestCase.Check` is only called from the runner thread, so the MT01 concurrent-assertion loss recorded in the KB does not apply.

### 5.3 Native coverage added (N-05)

Seven assertions are common to every method, asserted by the shared `Exercise` helper exactly as `wire_test.py.exercise` does: isolated child completed (`coCompleted`), child not running after the wait, per-child HeapTrc report present, per-child report contains `0 unfreed memory blocks`, independent fixture reported no error, fixture thread finished, descriptor count unchanged across the case.

| Native method | Assertions | Stimulus (identical to N-02 and P-01) | Additional expectations |
|---|---:|---|---|
| `FragmentedGreetingAndMultiline` | 10 | 1-byte fragments, 10 ms delay, multiline `250` | exit 0; output exactly `REPLY 220\nREPLY 250\nPROBE_OK\n`; wire exactly `EHLO fixture.invalid\r\n` |
| `BadLine` | 10 | bare LF in `220 bad\n` | exit ≠ 0; output exactly `PARSE_ERROR\n`; no command read |
| `Oversize` | 10 | 507 payload bytes beyond `220 ` | exit ≠ 0; output exactly `PARSE_ERROR\n`; no command read |
| `EofMidReply` | 10 | partial `220 incom` then EOF | exit ≠ 0; output exactly `IO 2\n` (subsumes P-01 `assertNotIn("REPLY 220")`); no command read |
| `SlowDripGlobalBudget` | 11 | 12 fragments, 80 ms intervals, 220 ms budget | exit ≠ 0; output exactly `IO 1\n`; elapsed < 900 ms; no command read |
| `Timeout` | 10 | partial greeting, 400 ms fixture delay, 100 ms budget | exit ≠ 0; output exactly `IO 1\n`; no command read |

Case subtotal 61 assertions; suite aggregate 1170 (461 + 25 + 61 + 623).

### 5.4 Equivalence with Python `wire_test.py` (P-01)

| P-01 responsibility | N-05 native equivalent | Difference retained |
|---|---|---|
| Independent Python socket fixture, ephemeral loopback port, scripted fragments and delays | Same independent FPC RTL socket fixture as N-02 (`TSmtpWireFixture`) | Implementation language only; both avoid the production parser, session and channel adapter |
| `subprocess.run([BIN, "--probe", port, budget], timeout=6)` | `TSmtpChildRun.Execute(['--probe', port, budget])` with `WaitFor(6000)` | Native wait is bounded and classifies `coTimeout` explicitly, then hard-kills |
| `env={**os.environ, "HEAPTRC": "log=<case>-heap.log"}`, `cwd=EVIDENCE` | Minimal explicit environment with the same `HEAPTRC` pair, `wrkdir=SMTP_EVIDENCE_DIR` | Native child environment is smaller by design (F-4) |
| `assertIn("0 unfreed memory blocks", heap)` | `Check(Pos(HeapZeroMarker, Run.HeapReport) > 0)` on the same per-case report | Identical guarantee, per child process |
| `assertEqual(proc.returncode, …)`, `assertIn(...)` on stdout | Exact exit code and **exact full output equality** | Native expectation is strictly stronger |
| `wire == [b"EHLO fixture.invalid\r\n"]` | `CheckEqual(Observation.Received, 'EHLO fixture.invalid'#13#10)` | Equivalent |
| `assertLess(proc.elapsed, .9)` for slow drip | `Check(Observation.ElapsedMs < 900)` | Equivalent |
| `thread.join(5)` + `assertFalse(thread.is_alive())` | `F.WaitFor` + `Check(F.Finished)` | Equivalent |
| — (not covered by P-01) | `Check(not Run.RunningAfterWait)` and descriptor balance around the case | Native-only additions: no orphan/zombie child, no descriptor leak in the harness |
| Per-case `<name>.log` and `<name>-heap.log` artifacts | Same two artifacts per case, prefixed `native-` to avoid collisions in the shared evidence directory | Both archived by the gate |

### 5.5 Executed evidence (local, 19 December 2026)

Host Linux 7.3.6-17-omarchy x86_64, 16 logical CPUs; FPC 3.2.5 sha256 `1720852b9415e8db1257310527223fd2868e0c3246f2e4756acfb59e19bcc07b`; mORMot2 pin `18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff`, clean tree; OpenSSL 4.1.1; Python 3.14.10 (retained oracles only). Synthetic loopback fixtures only; no relay, no credentials, no network egress.

- **Baseline before the change** (`SMTP_PROFILE=smoke bash scripts/gate.sh` at HEAD `67fd844`, clean tree, 17:49:20+01:00): exit 0, wall 11.246 s; `314136 lines compiled, 6.3 sec`, 50 warnings (all upstream); `0 / 1,109` assertions failed (461 + 25 + 623); NATIVE COMPLETENESS PASS; suite HeapTrc `0 unfreed memory blocks : 0`; P-01 `Ran 6 tests in 0.782s OK`; P-02 `Ran 3 tests in 1.878s OK`; LOAD PASS (6 workloads / 144 submissions); archive sha256 `58cedbe792f5e8a51e793fceaa4786828035474fe8f0f96dc2ef025b3b025f40`.
- **After the increment** (same command, final run on the cleaned tree 18:21:09+01:00 → 18:21:21+01:00): exit 0, wall 12.245 s; `314470 lines compiled, 6.4 sec`, **50 warnings, none in `src/` or `labs/`**; `0 / 1,170` assertions failed; `Smtp wire process tests` 61/61 in 796.39 ms; NATIVE COMPLETENESS PASS; suite HeapTrc `0 unfreed memory blocks : 0`; the six per-child reports in the archive all report `0 unfreed memory blocks : 0`; captured child outputs are exactly `REPLY 220\nREPLY 250\nPROBE_OK\n`, `PARSE_ERROR\n`, `PARSE_ERROR\n`, `IO 2\n`, `IO 1\n`, `IO 1\n`; P-01 `Ran 6 tests in 0.784s OK`; P-02 `Ran 3 tests in 1.897s OK`; LOAD PASS. Preserved evidence: gate log `build/evidence/test-02/inc1-smoke-gate.log` (sha256 `d39e3c047036faa0e8fc0571144a0b0fb87bcc1c97ca537006cc592f893fc38a`, 0 ANSI bytes) and archive copy `build/evidence/test-02/inc1-smoke.tar.xz` (sha256 `a4abc62f3d1885d26afd3272918dd76a4c18296f87a9d8604c5e86065a04f873`, `.sha256` sidecar). Both paths are private and ignored; the reviewer reads them from the working tree or requests them explicitly.
- Two earlier passing runs of the same increment are recorded for traceability: 18:05:52 (archive `4e1071fad16cf57fedbe8f3a5bbe443de4c1cc25d8c12f7243ac56f3f0b9430b`) wrote the per-child artifacts next to the binary instead of into the evidence directory — finding F-2 and the `SMTP_EVIDENCE_DIR` export closed it; 18:09:23 (archive `40a4c8d441f454a4113936447b1c800d3acfa06de2dc5f001bb8a053d210d179`, 1170/1170) archived all twelve per-case files before the final harness cleanup that removed two unused properties from `TSmtpChildRun`.
- Full-profile gate (`SMTP_PROFILE=full`, 18,000 + 2,048 submissions): **NOT_RUN** in this increment; no load or TLS responsibility changed, and the historical full evidence remains the reference.

### 5.6 Calibration: healthy control and three mutants (disposable copies)

All mutants were built and executed in `/tmp/smtp-mu/<id>` from a copy of `src/`, `labs/` and `scripts/`; the repository tree was never mutated. Each run reports build exit, suite exit, per-case results, suite HeapTrc, per-child HeapTrc and an orphan-process check. P-01 was re-executed against the same binaries as an independent differential oracle. The healthy control was repeated as `mu0-final` after the last harness cleanup and reproduced the delivered build exactly (`314470 lines compiled`, 50 warnings, `0 / 1,170`, suite wall 1.891 s, 6 clean child reports, 0 orphans).

| ID | Mutation (copy only) | Native observed | P-01 observed | Verdict |
|---|---|---|---|---|
| CTRL `mu0-control` | none | build 0; suite exit 0; `0 / 1,170`; suite heap 0; 6 child heaps 0; orphans 0 | `Ran 6 tests … OK` | Healthy control green || MU-1 `mu1-linemax` | `src/mormot.ext.smtp.reply.pas`: `SMTP_REPLY_LINE_MAX` 512 → 1024 | build 0; suite exit 1; **3 / 1,170 failed**: `Smtp tests.Limits`, N-02 `Oversize` 1/4, **N-05 `Oversize` 1/10**; child heaps 0 | exit 1, only `test_oversize` fails: `'PARSE_ERROR' not found in 'REPLY 220\nIO 2\n'` | Killed by both oracles, same boundary |
| MU-2 `mu2-child-leak` | `labs/smtp-01/main.pas` `Probe()` (child-only path): `GetMem(Leaked,64)` never released | build 0; suite exit 1; **13 / 61 failed, only in N-05**; `Smtp tests` 461/461, N-02 25/25, N-04 623/623 green; **suite HeapTrc still `0 unfreed`**; all six child reports `1 unfreed memory blocks : 64` | exit 1, 6 failures on the same per-child HeapTrc assertion | Killed only by the per-process HeapTrc gate: proves N-05 adds an observation the in-process suite cannot make |
| MU-3 `mu3-child-hang` | `labs/smtp-01/main.pas` `Probe()`: `Sleep(20000)` (child-only path) | build 0; suite exit 1; **27 / 61 failed in N-05**, each method bounded at ~6.0 s (case 36.04 s, suite wall 36.95 s, not 6 × 20 s); diagnostics layered: `isolated child did not complete`, `child heap not clean` with 0-byte reports, independent fixture error `fixture accept timeout`, empty output vs expected; **orphans 0**; N-01/N-02/N-04 green | exit 1, 6 errors `subprocess.TimeoutExpired … timed out after 6 seconds` | Bounded wait, timeout classification, hard kill and reaping verified |

MU-2 side effect recorded honestly: the FPC HeapTrc unit of the child raised `EAccessViolation` inside `HEAPTRC_$$_TRACEFREEMEMSIZE` while dumping the deliberately leaked block, so the captured child output carried an extra exception message and N-05 additionally failed its exact-output equality (3 failures on `FragmentedGreetingAndMultiline`, 2 on the others). This is an artifact of the injected defect in a disposable copy, not a product or harness property; the leak was nevertheless detected by the intended per-child HeapTrc assertion in all six methods, and independently by P-01.

### 5.7 Findings, residual scope and limits

Findings (no production defect; `src/` untouched, verified by `git diff --stat`):

- **F-1 (lab code, FPC 3.2.5 at pin).** `Result := RawUtf8(@Buffer[0])` on a `PAnsiChar` compiled to `fpc_ansistr_assign` with a pointer argument and corrupted the caller stack: SIGSEGV on function return, reproduced under gdb at `smtp.lab.process.pas:86`. Replaced by `FastSetString(Result, @Buffer[0], Count)`. Affects new lab code only.
- **F-2 (framework behavior at pin).** `TSynTests.Run` executes `SetCurrentDir(fWorkDir)` with `fWorkDir := Executable.ProgramFilePath` before every case (`mormot.core.test.pas` L730 and L1634–1635, restored at L1734). Relative artifact paths therefore resolve next to the binary, not in the gate evidence directory. Closed by the explicit `SMTP_EVIDENCE_DIR` variable read by `TSmtpChildRun` and exported by `scripts/gate.sh`; when unset, artifacts stay in the current directory.
- **F-3 (framework capability at pin).** `TExternalProcess` has no `CallbackFailures` at `18b2c462` (introduced upstream by `9f0c138b`, adopted by MM-06). No pin change is requested: N-05 avoids callbacks entirely, so the EP-01 truncation mode cannot occur. If a future increment needs callback fault isolation, a separate pin adoption proposal is required.
- **F-4 (harness).** With `roEnvAddExisting`, `RunBuildEnv` appends the new pairs *after* the inherited environment (`mormot.core.os.posix.inc` L5472–L5497), so a duplicated `HEAPTRC` would resolve to the parent value and the child would overwrite the suite report. The minimal explicit environment avoids the duplication; verified by probe and by twelve distinct per-case reports.

Residual scope, explicitly **NOT_RUN / NOT_QUALIFIED** at the end of this increment:

1. Native TLS/MIME oracle for the P-02 matrix (certificate fixtures, wrong CA, hostname mismatch, CN-only, expired, SNI, real handshake) — open; P-02 remains the only oracle.
2. Native load/concurrency/lifecycle replacement of P-03 (threaded TLS oracle, FD/thread balance under load, Message-ID uniqueness, TSynLog secret scan) — open; P-03 remains the only oracle.
3. Native consumer fixture replacement of E-01 — open.
4. Native zero-Python preflight and gate — delivered by §6; `scripts/preflight.py` is still the source and completeness checker in the comparative `scripts/gate.sh`, which also invokes Python for P-01/P-02/P-03.
5. Full-profile gate, parallel isolated execution measurement, runner negative qualification for the completeness checker, and the complete mutation campaign — open.
6. Independent review of N-04 and N-05 and any Python retirement decision — pending; no Python oracle was removed.

## 6. Second increment, part B (SMTP-NATIVE-TEST-02) — native preflight and zero-Python gate

Scope executed: replace the Python source/completeness preflight with a native Object Pascal verifier and provide a gate that invokes no Python. No production source, public API or pin change; no Python oracle removed; `scripts/gate.sh` keeps running `scripts/preflight.py` and the three Python oracles as the comparative gate.

### 6.1 Implemented files

| File | Change |
|---|---|
| `scripts/smtp-preflight.lpr` | New native program: `TSmtpPreflightChecks` (stateless verifier, raises `ESmtpPreflight` on the first defect like `preflight.py` raises `SystemExit`) and `TSmtpPreflightSelfTests` (5 published methods, 24 assertions, positive and negative controls on synthetic trees and synthetic logs). Modes `--source`, `--native-log FILE`, `--self-test`, optional `--root DIR`. |
| `scripts/gate-native.sh` | New zero-Python gate: pin and toolchain verification, static self-audit for Python invocations, two builds, preflight self-test with its own HeapTrc gate, source preflight, native suite, secret scan, suite/per-child/preflight HeapTrc gates, native completeness check, evidence archive with sha256, console colour per the repository standard. |
| `docs/test-migration.md`, `docs/testing.md`, `README.md`, `CHANGELOG.md` | Factual instructions and this record. |

### 6.2 Check parity with `scripts/preflight.py`

| `preflight.py` check | Native equivalent | Status |
|---|---|---|
| `src/*.pas` inventory equals the eight expected units | `CheckUnitInventory`, sorted set comparison | Equivalent |
| Forbidden `/home/` or `native.smtp.` in `src/*.pas`, `labs/**/*.pas`, `labs/**/*.py` | `CheckForbiddenLiterals`, case-insensitive literal scan | Equivalent |
| Forbidden `mormot.{db,orm,rest,soa}.` dependency in `src` | `CheckSourceUnitRules`, four literal prefixes | Equivalent |
| `unit <stem>;` matches the file name | `CheckSourceUnitRules`, normalized first `unit` line | Equivalent |
| `uses` whitelist (`sysutils`, `classes`, `mormot.core.*`, `mormot.net.*`, `mormot.lib.*`, `mormot.ext.smtp.*`) | `CheckSourceUnitRules` with an explicit word-boundary `uses` scanner | Equivalent |
| `bash -n scripts/gate.sh` | `CheckShellSyntax` through `TExternalProcess`, extended to `scripts/gate-native.sh` | Equivalent, wider |
| Local markdown links resolve inside the repository | `CheckMarkdownLinks` with an explicit bracket/parenthesis scanner, fragment and scheme skipping | Equivalent, with one declared difference: percent-encoded targets are not decoded and now fail loudly instead of being resolved through `urllib.parse.unquote` |
| `compile()` of every `labs/**/*.py` | Not portable natively | **Not ported.** Compensated twice: the retained oracles are still *executed* by the comparative gate, which is a stronger check than compiling them, and `CheckRetainedOracles` verifies natively that the four Python oracles exist and are non-empty, so an early deletion is detected without an interpreter |
| `--native-log` exact per-method labels, counts, subtotals, aggregate and success marker, no extra records | `VerifyNativeLog` with the same record extraction (ANSI stripping, `- ` and `Total failed:` truncation at the first double space, whitespace normalization of the aggregate line) and the same 1170-assertion table | Equivalent |

### 6.3 Infrastructure qualification (`--self-test`)

`Smtp preflight self tests`: 5 methods, 24 assertions, all HeapTrc clean.

| Method | Assertions | Control |
|---|---:|---|
| `ValidNativeLogPasses` | 4 | Positive: a synthetic log with the real shape (noise lines, per-record timings, ANSI wrapping) is accepted, and the aggregate expectation is 1170 |
| `NativeLogDefectsDetected` | 9 | Negative: wrong assertion count, missing method, failure marker, failed method line, extra record, wrong case subtotal, empty log — each rejected; the valid log is still accepted afterwards |
| `ValidSourceTreePasses` | 3 | Positive: a synthetic tree (eight product units, lab unit, four retained oracles, two shell scripts, linked docs) is verified, after asserting the stimulus files really exist |
| `SourceDefectsDetected` | 7 | Negative: forbidden literal, bad inventory, unit/file mismatch, unexpected `uses`, forbidden framework dependency, broken link, removed oracle — each rejected **for the expected reason**, matched against the exception message |
| `ShellSyntaxDefectDetected` | 1 | Negative: `bash -n` rejects an injected shell syntax error |

Two defects of the self-test itself were found and fixed while building it, and both are recorded because they are exactly the failure mode the KB warns about:

- A malformed synthetic root made every negative control raise for the *wrong* reason (missing repository root), so all seven passed trivially. `ExpectFailure` now compares the exception message against the expected reason fragment, and `ValidSourceTreePasses` asserts the synthetic files exist before accepting the tree.
- `TSynTests.RunAsConsole` parses the program's own command line; with the unknown `--self-test` option it printed its usage and returned exit 0 **without running any test**, which the first version reported as `PREFLIGHT SELF-TEST PASS`. The self-test now instantiates `TSmtpPreflightSuite` directly, calls `Run`, and requires `Run = true`, `AssertionsFailed = 0` and `Assertions > 0`, so an empty or filtered suite cannot pass.

### 6.4 Zero-Python evidence

- **Static self-audit inside the gate:** the executable body of `scripts/gate-native.sh` (comment lines excluded) is scanned for a `python`/`pythonN` token; the run prints `===== ZERO PYTHON SELF-AUDIT PASS =====`. The token in the audit rule is built by concatenation so the rule does not match itself.
- **Measured runtime proof:** the gate was executed with a `PATH` whose first entries are stub executables named `python`, `python2`, `python3`, `python3.13`, `python3.14` and `python3.15`, each appending to `/tmp/nopython-marker` and exiting 1. `command -v python3` resolved to the stub during the run; the gate finished with exit 0 and the marker file was never created, so no Python process was spawned.
- The comparative gate `scripts/gate.sh` still invokes Python by design (three oracles plus `preflight.py`); Python is therefore no longer a dependency of the native gate, not yet of the project's test infrastructure as a whole.

### 6.5 Console output standard

`HB_GATE_COLOR=auto|always|never` and `NO_COLOR` are honoured; `auto` colours only on a TTY. Children are exported `NO_COLOR=1`, so nested renderers are disabled and no ANSI reaches the evidence: colour is applied once, after the final `tee`, by a single `awk` renderer (green PASS, blue totals and metrics, red failures, yellow warnings, cyan headings, gray compilation). `set -Eeuo pipefail` and `${PIPESTATUS[0]}` preserve the real exit status of every phase.

Both directions were executed:

- Successful, `HB_GATE_COLOR=always`, piped: 241 coloured lines on the console, exit 0, and **0 ANSI bytes** in all 26 archived evidence logs.
- Successful, `HB_GATE_COLOR=never`: 0 ANSI bytes in the console stream, exit 0.
- Failing, `HB_GATE_COLOR=always`, on a disposable mutated copy (`/tmp/smtp-neg/repo`, `SMTP_REPLY_LINE_MAX` 512 → 1024, own throwaway git repository): exit 1, red `FAILED` lines for `Limits`, both `Oversize` cases and the aggregate, red `! Some tests FAILED`, blue totals, the `===== SMTP NATIVE GATE FAIL (exit=1) =====` banner on the console and in the archived `gate.log`, evidence still archived, and the preflight self-test inside the same run still 24/24 — the infrastructure verdict is independent of the product defect. 0 ANSI bytes in that archive as well.
- Invalid `HB_GATE_COLOR` value: exit 2 with a usage error before any work.

### 6.6 Executed evidence (19 December 2026)

Same host and toolchain as §5.5. Synthetic loopback fixtures only.

- **Native gate** (`PATH=<python stubs>:$PATH HB_GATE_COLOR=never bash scripts/gate-native.sh`, 18:40:12+01:00 → 18:40:27+01:00): exit 0, wall 14.941 s. Builds: preflight `294531 lines compiled, 6.1 sec`, suite `314470 lines compiled, 6.7 sec`, 50 warnings each, none in `src/`, `labs/` or `scripts/`. `PREFLIGHT SELF-TEST PASS` (24 assertions, 0 failed); `SOURCE PREFLIGHT PASS`; suite `0 / 1,170`; `NATIVE COMPLETENESS PASS`; ten HeapTrc reports at `0 unfreed memory blocks : 0` (suite, three preflight phases, six isolated children); summary `SMTP_NATIVE_RESULT python_used=0 assertions=1170 failed=0 child_heap_reports=6`; Python stub marker absent. Preserved evidence: `build/evidence/test-02/inc2-native-gate.log` (sha256 `5bcc35601d37eeabd3e687ae0944500db913870fffa5f5a71d5d407b5dd49cd3`, 0 ANSI) and `build/evidence/test-02/inc2-native.tar.xz` (sha256 `de4f7ee130718d5e9061d9358886eb5d8dfd85bfcd518c4c72cbb6de9e6eadb0`, sidecar `.sha256`).
- **Comparative gate after the change** (`SMTP_PROFILE=smoke bash scripts/gate.sh`, 18:39:51+01:00): exit 0, `SOURCE PREFLIGHT PASS` from `preflight.py`, `0 / 1,170`, `NATIVE COMPLETENESS PASS`, HeapTrc 0, P-01 `Ran 6 tests in 0.782s OK`, P-02 `Ran 3 tests in 1.948s OK`, `LOAD PASS`, `===== SMTP-01AB smoke PASS =====`; log `build/evidence/test-02/inc2-comparative-smoke-gate.log`, archive sha256 `d25d0fd9469cc51c6b8654a7b62182377edd4a88147c6f139759ca93cdbbdac1`. The two gates therefore agree on the same tree.
- Full profile of either gate: **NOT_RUN** in this increment.

### 6.7 Findings and residual scope

- **F-5 (framework behavior at pin).** `TSynTests.RunAsConsole` is a class procedure that parses the host program's command line and, on an unknown option, prints the usage and leaves the process exit code at 0 without executing any test. Any tool that embeds a `TSynTestsLogged` suite behind its own CLI must either keep the suite mode argument-free or instantiate the suite and inspect `Run`, `Assertions` and `AssertionsFailed`.
- **F-6 (toolchain).** An FPC program built with `-gh` and run without `HEAPTRC=log=` dumps its report on stderr at process exit; the tail of that dump interleaved with the next gate line and truncated it (`True SMTP_NATIVE_RESULT …`). Every preflight phase now runs with its own `HEAPTRC=log=` file, which removes the interleaving and turns each phase into a leak gate.
- **F-7 (harness).** The first self-test draft produced seven false-positive negative controls; see §6.3. Recorded because a negative control that passes without the intended stimulus is worse than no control.
- Residual, explicitly **NOT_RUN / NOT_QUALIFIED**: retirement of `scripts/preflight.py` and of P-01/P-02/P-03 (requires the independent parity review); native TLS/MIME oracle for the P-02 matrix; native load/concurrency replacement of P-03; native consumer fixture for E-01; full-profile native gate; measured parallel isolated execution; percent-encoded markdown link targets in the native checker; scanning `scripts/` for forbidden literals (parity with `preflight.py`, which does not scan it either).

### 6.8 Formal post-commit runs (both increments)

Executed on the clean committed tree at HEAD `e076de1d6eb89da5cd433739beee0169f9e3063b` (empty `git status --porcelain`, branch ahead of `origin`, nothing pushed at that moment), 2026-12-19T18:43:33+01:00 → 18:43:59+01:00, same host and toolchain as §5.5.

- **Comparative gate** `SMTP_PROFILE=smoke bash scripts/gate.sh`: exit 0, `0 / 1,170` assertions failed, `NATIVE COMPLETENESS PASS`, HeapTrc `0 unfreed memory blocks : 0`, P-01 `Ran 6 tests in 0.783s OK`, P-02 `Ran 3 tests in 1.955s OK`, `LOAD PASS`, `===== SMTP-01AB smoke PASS =====`. Log `build/evidence/test-02/formal-comparative-smoke.log` sha256 `f1c47d84a9b406a55e326edfbe4663ed4f4c4b2e540ac758d59a8cecc365b43f`, 0 ANSI; archive sha256 `a277830b1b580af4547ea4e16242e8a0104b336500f45a7e8c9c28f7677ffa00`.
- **Native gate** `PATH=<python stubs>:$PATH HB_GATE_COLOR=never bash scripts/gate-native.sh`: exit 0, `ZERO PYTHON SELF-AUDIT PASS`, builds `294531 lines compiled, 5.8 sec` (preflight) and `314470 lines compiled, 6.2 sec` (suite), `PREFLIGHT SELF-TEST PASS`, `SOURCE PREFLIGHT PASS`, `NATIVE COMPLETENESS PASS`, `SMTP_NATIVE_RESULT python_used=0 assertions=1170 failed=0 child_heap_reports=6`, `===== SMTP NATIVE GATE PASS =====`, stub marker never created. Log `build/evidence/test-02/formal-native-gate.log` sha256 `de624f4f890399bfaa214c5bd364094e20be653e6d1949958f0f6e05c440198f`, 0 ANSI; archive sha256 `1b1fe9b901615b8ee7995a42ef61a86f2ac282469ed518528108d6b834e2bab1`.
- These two runs supersede the pre-commit runs of §5.5 and §6.6 as the formal evidence for the increment pair; the earlier runs remain recorded for traceability. Full profile: **NOT_RUN**.
