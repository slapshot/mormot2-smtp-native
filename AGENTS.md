# Agent instructions

Read actual source and tests first. Maintain OOP, GRASP, SOLID, explicit ownership and lifecycle. Prefer composition and existing contracts. No additional facade, hierarchy or feature without a demonstrated requirement. Preserve one-shot semantics, bounded parsing, mandatory TLS and uncertain acceptance handling. Use native mORMot2 tests first, Python for independent wire/network/load verification. No real relay access in automated gates. Record precise toolchain and dependency pins. Do not claim qualification before evidence. No private product material or raw evidence in public history. Review source, tests, docs, credentials and attribution before publishing. Develop on dev; main promotion requires qualification.

## Console output standard

All new build, test and qualification scripts use color on a TTY: green PASS, blue totals/metrics/zero leaks, red failures, yellow warnings, cyan headings, gray compilation. Support HB_GATE_COLOR=auto|always|never and NO_COLOR. Render only after tee, never put ANSI in evidence, disable nested renderers, preserve pipefail and real exit status. Test both successful and failing output.
