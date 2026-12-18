# Changelog

## Unreleased — SMTP-01A/B

Initial independent extraction: eight units, original native and external tests, neutral test fixtures, common licensing model, pinned official mORMot2 candidate and standalone gate. Full standalone gate passed; see [evidence](docs/evidence-SMTP-01AB.md).

### Test migration — SMTP-NATIVE-TEST-01A/B/C (first increment)

Native loopback TCP fixture suite (`TSmtpWireFixtureTests`, 6 methods, 25 assertions) migrated from `wire_test.py` responsibilities using an independent FPC RTL socket fixture and shared native probe; exact native assertion completeness; Python wire/TLS/load suites preserved. See [test migration](docs/test-migration.md).
