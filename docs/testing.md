# Testing

Two gates are available. `scripts/gate.sh` is the comparative gate: it preserves the original native TSynTestsLogged/TSynTestCase runner and the three independent Python TCP, TLS/MIME and load oracles, and checks native completion, HeapTrc, compiled unit inventory and exact dependency revision. `scripts/gate-native.sh` is the zero-Python gate: it builds the native preflight, runs its self-qualification, the source checks and the exact native-log completeness check natively, executes the native suite and verifies the suite, preflight and per-child HeapTrc reports. No live relay is contacted by either gate.

The native suite now has four cases and 1170 assertions: `TSmtpTests` (8 methods, 461 assertions), `TSmtpWireFixtureTests` (6 loopback TCP fixture methods, 25 assertions), `TSmtpWireProcessTests` (6 methods, 61 assertions, which re-execute the built binary as an isolated child with its own HeapTrc report) and `TSmtpClientContractTests` (16 methods, 623 assertions, scripted in-process channel double). Exact per-method completeness is checked by `scripts/preflight.py --native-log`. The Python wire, TLS/MIME and load suites remain in place as independent oracles. See [test migration](test-migration.md) for inventory, coverage matrix, strategy and increment evidence.

The isolated-process case writes two artifacts per scenario (`native-<case>.log` and `native-<case>-heap.log`). Because the mORMot2 runner changes the current directory to the executable folder before each case, the gate exports `SMTP_EVIDENCE_DIR` so those artifacts land in the evidence archive.

Smoke: native, wire, TLS and 144 synthetic submissions. Full: native, wire, TLS, 18,000 load submissions and 2,048 TCP_NODELAY submissions. Full gate passed: [evidence](evidence-SMTP-01AB.md). See [README](../README.md) for invocation and [checklist](QUALIFICATION-CHECKLIST.md) for status.

Evidence is private by default and includes build/native/fixture logs, load results and input hashes. Review before publishing. Explicit live relay runner remains operator-only; a public interactive launcher is not yet provided.
