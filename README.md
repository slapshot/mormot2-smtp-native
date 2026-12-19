# mORMot2 SMTP Native

A native, object-oriented SMTP submission client for Object Pascal and mORMot2, with secure TLS, structured outcomes and MIME composition.

**Status:** standalone full gate passed on Linux x86-64; independent consumer passed; independent review pending. Independent community component, not an official Synopse extension. [Italiano](README.it.md).

One synchronous attempt, mandatory implicit TLS or STARTTLS, one ASCII recipient, bounded MIME and reply parser, typed outcomes. No retry, storage, scheduler or application policy. A final SMTP 250 is relay acceptance, not proof of final delivery. An ambiguous attempt must not be automatically repeated.

## Build and tests

Linux x86-64, FPC 3.2.5, Bash, Git, GNU utilities, xz, flock, awk, and a local mORMot2 checkout at the exact revision in scripts/mormot-pin.env. Python 3 standard library and OpenSSL are additionally required by the comparative gate and its retained independent oracles, not by the zero-Python native gate. Native objects required by mORMot2 must already be installed separately. No dependency download or real relay send is performed by the gate.

    export MORMOT_DIR=/path/to/mORMot2
    export FPC_BIN=fpc
    bash scripts/gate.sh
    SMTP_PROFILE=full bash scripts/gate.sh
    bash scripts/gate-native.sh

`scripts/gate.sh` is the comparative gate: it runs the native suite plus the three retained independent Python oracles (wire, TLS/MIME, load). `scripts/gate-native.sh` is the zero-Python gate: it builds and self-qualifies the native preflight (`scripts/smtp-preflight.lpr`), runs the source and native-log completeness checks natively, executes the native suite including the isolated-process wire parity case, and verifies every HeapTrc report. It requires FPC, Bash, Git, GNU utilities, tar, xz, flock and awk, and no Python. Console colour follows `HB_GATE_COLOR=auto|always|never` and `NO_COLOR`; evidence logs never contain ANSI. See [test migration](docs/test-migration.md) §5–§6.

See [consumer evidence](docs/evidence-SMTP-01C.md), [qualification evidence](docs/evidence-SMTP-01AB.md), [test migration](docs/test-migration.md), [architecture](docs/architecture.md), [API](docs/api.md), [contracts](docs/contracts.md), [testing](docs/testing.md), [technical manual](docs/TECHNICAL-MANUAL.md), [qualification checklist](docs/QUALIFICATION-CHECKLIST.md) and [license](LICENSE.md).
