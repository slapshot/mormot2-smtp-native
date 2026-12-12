# Agent instructions

Read actual source and tests first. Maintain OOP, GRASP, SOLID, explicit ownership and lifecycle. Prefer composition and existing contracts. No additional facade, hierarchy or feature without a demonstrated requirement. Preserve one-shot semantics, bounded parsing, mandatory TLS and uncertain acceptance handling. Use native mORMot2 tests first, Python for independent wire/network/load verification. No real relay access in automated gates. Record precise toolchain and dependency pins. Do not claim qualification before evidence. No private product material or raw evidence in public history. Review source, tests, docs, credentials and attribution before publishing. Develop on dev; main promotion requires qualification.

## Console output standard

All new build, test and qualification scripts use color on a TTY: green PASS, blue totals/metrics/zero leaks, red failures, yellow warnings, cyan headings, gray compilation. Support HB_GATE_COLOR=auto|always|never and NO_COLOR. Render only after tee, never put ANSI in evidence, disable nested renderers, preserve pipefail and real exit status. Test both successful and failing output.


## Shared Object Pascal standards (v0.2)

Before editing Object Pascal read [FORMATTING](docs/standards/FORMATTING.md) and [NAMING](docs/standards/NAMING.md); consult the relevant OOP, implementation, mORMot2, testing and documentation standards only on demand. See [source revision](docs/standards/SOURCE.md). Existing approved project contracts, ADRs, compiler profiles, conventions and mandatory gates take precedence. Apply the rules from the start to new code; no cosmetic refactoring or mechanical renaming. At task completion, if available, run `op-format-check` only on new or edited owned Pascal files. The check is advisory; do not reformat unrelated, dependency, historical fixture or concurrently edited files. Apply a reviewed diff only with explicit authorization, then compile and run normal tests. If the formatter is unavailable or blocked, report it without installing tools or blocking unrelated work. Written standards outrank JCF output. See [ADOPTION.md](docs/standards/ADOPTION.md).
