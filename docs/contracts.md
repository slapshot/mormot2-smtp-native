# Contracts and invariants

- Each client is one-shot. Do not call concurrently or reuse after an operation.
- Keep TLS mandatory. Do not substitute cleartext after failed STARTTLS. Relay identity and numeric peer are separate.
- The calling application owns endpoint approval, secret handling, retries and persistence.
- A complete final 250 confirms relay acceptance only. QUIT cannot undo acceptance.
- BeginTerminator arms uncertainty before the write. Loss of the final response after this boundary can produce soUncertain; do not retry automatically.
- soRetryableNotAccepted is not an instruction to retry without caller policy. soRejected is a rejection; soUnknown does not prove acceptance or safe retry.
- Parser limits: 512 bytes per line including CRLF, 64 lines, 1024-byte chunks. Reset for each response; handle residual bytes explicitly.
- No exactly-once guarantee. No hard absolute bound is claimed for all DNS, TLS or socket shutdown internals.

~~~mermaid
stateDiagram-v2
  [*] --> BeforeData
  BeforeData --> Body: DATA 354
  Body --> FinalPending: arm terminator uncertainty
  FinalPending --> Accepted: final 250
  FinalPending --> Rejected: final 5xx
  FinalPending --> RetryableNotAccepted: final 4xx
  FinalPending --> Uncertain: lost or invalid final reply
  Accepted --> [*]: cleanup
~~~
