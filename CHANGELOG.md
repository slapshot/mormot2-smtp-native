# Changelog

## Unreleased — SMTP-01A/B

Initial independent extraction: eight units, original native and external tests, neutral test fixtures, common licensing model, pinned official mORMot2 candidate and standalone gate. Full standalone gate passed; see [evidence](docs/evidence-SMTP-01AB.md).

### Test migration — SMTP-NATIVE-TEST-01A/B/C (first increment)

Native loopback TCP fixture suite (`TSmtpWireFixtureTests`, 6 methods, 25 assertions) migrated from `wire_test.py` responsibilities using an independent FPC RTL socket fixture and shared native probe; exact native assertion completeness; Python wire/TLS/load suites preserved. See [test migration](docs/test-migration.md).

### Test migration — SMTP-NATIVE-TEST-01 M4-1 (delivered at the TEST-02 baseline)

Native TLS-independent client contract suite (`TSmtpClientContractTests`, 16 methods, 623 assertions) on an in-process scripted channel double, with lab-local Base64 decoding and MIME verification; smoke-qualified by the operator, independent review pending. Recorded here for completeness of the migration log; see [test migration](docs/test-migration.md) §1.1 N-04.

### Test migration — SMTP-NATIVE-TEST-02 (isolated-process wire parity)

New lab unit `smtp.lab.process.pas` (`TSmtpChildRun`) runs the built binary once as an isolated child through `TExternalProcess` with a minimal explicit environment, bounded monotonic wait, hard kill on timeout and its own HeapTrc report; new `TSmtpWireProcessTests` (6 methods, 61 assertions) reproduces every `wire_test.py` guarantee natively — per-process HeapTrc, exit code, exact captured output, exact wire command, elapsed bound, fixture thread join — and adds child reaping and descriptor balance. Suite aggregate 1170 assertions; the gate exports `SMTP_EVIDENCE_DIR` so per-case artifacts are archived. Healthy control plus three mutants (parser limit, child-only leak, child-only hang) killed for the intended reason, with `wire_test.py` re-executed as differential oracle. No production source, public API, pin or Python oracle change. See [test migration](docs/test-migration.md) §5.

### Test migration — SMTP-NATIVE-TEST-02 (native preflight and zero-Python gate)

New `scripts/smtp-preflight.lpr`: native Object Pascal replacement for `scripts/preflight.py`, with the same unit inventory, forbidden literal, framework dependency, unit/file, `uses` whitelist, `bash -n` and markdown link checks, the same exact native-log completeness table (1170 assertions), a native presence check for the four retained Python oracles, and a `--self-test` mode that qualifies the verifier itself (5 methods, 24 assertions, positive and negative controls matched on the failure reason). New `scripts/gate-native.sh`: zero-Python gate with pin and toolchain verification, static Python self-audit, per-phase HeapTrc gates, secret scan, evidence archive and the repository console colour standard (`HB_GATE_COLOR`, `NO_COLOR`, colour applied once after tee, ANSI-free evidence, real exit status preserved). Zero-Python measured with `python*` stubs on `PATH`; successful coloured, uncoloured and failing output all executed. The Python `compile()` check is not portable and is deliberately not ported; `scripts/preflight.py` and the three Python oracles remain in the comparative gate. No production source, public API, pin or Python oracle change. See [test migration](docs/test-migration.md) §6.
