# Testing

The standalone gate preserves the original native TSynTestsLogged/TSynTestCase runner and three independent Python TCP, TLS/MIME and load oracles. It checks native completion, HeapTrc, compiled unit inventory and exact dependency revision. No live relay is contacted by the automated gate.

The native suite now includes `TSmtpWireFixtureTests` (6 loopback TCP fixture methods, 25 assertions) alongside the original `TSmtpTests` (8 methods, 461 assertions): 486 assertions total with exact per-method completeness checked by `scripts/preflight.py --native-log`. The Python wire, TLS/MIME and load suites remain in place as independent oracles. See [test migration](test-migration.md) for inventory, coverage matrix, strategy and first-increment evidence.

Smoke: native, wire, TLS and 144 synthetic submissions. Full: native, wire, TLS, 18,000 load submissions and 2,048 TCP_NODELAY submissions. Full gate passed: [evidence](evidence-SMTP-01AB.md). See [README](../README.md) for invocation and [checklist](QUALIFICATION-CHECKLIST.md) for status.

Evidence is private by default and includes build/native/fixture logs, load results and input hashes. Review before publishing. Explicit live relay runner remains operator-only; a public interactive launcher is not yet provided.
