# Independent SMTP CLI consumer — SMTP-01C

This generator creates a separate local Git repository with a submodule pinned to the qualified source commit 3885b7762d47dac31295d4c5970d045732ca3371. It uses only public component units, not the lab runner. Synthetic fixture credentials and messages only; do not use this sample for real delivery.

    bash examples/consumer/create-project.sh /path/to/new/smtp-consumer
    cd /path/to/new/smtp-consumer
    export MORMOT_DIR=/path/to/pinned/mORMot2
    export FPC_BIN=fpc
    bash scripts/gate.sh

Checks: MIME validation before I/O, implicit TLS and STARTTLS secure probe and authenticated submission including HTML and a binary attachment, uncertain final reply, HeapTrc, separate repository and pinned gitlink. Qualification PASS on Linux x86-64: all eight scenarios and all eight HeapTrc reports with zero unfreed blocks; see ../../docs/evidence-SMTP-01C.md.
