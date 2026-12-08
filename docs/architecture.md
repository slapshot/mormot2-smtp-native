# Architecture — extraction baseline

Status: standalone baseline qualified; see [evidence](evidence-SMTP-01AB.md). Unit namespace mormot.ext.smtp.* follows the community naming convention discussed by flydev at https://synopse.info/forum/viewtopic.php?id=7572.

| Unit suffix | Responsibility |
| --- | --- |
| channel | ISmtpChannel and monotonic deadline helper |
| channel.mormot | TCP/TLS channel adapter and peer/identity checks |
| client | TSmtpClient, one-shot orchestration and typed results |
| dns | IPv4 resolution |
| endpoint | Host and IPv4 validation |
| mime | Bounded deterministic MIME construction |
| reply | Bounded incremental reply parser |
| session | ESMTP state machine and acceptance boundary |

~~~mermaid
classDiagram
  TSmtpClient --> ISmtpChannel : retained interface
  ISmtpChannel <|.. TMormotSmtpChannel
  TMormotSmtpChannel *-- TSmtpCrtSocket
  TSmtpClient *-- TSmtpSession
  TSmtpClient *-- TSmtpReplyParser
  TSmtpClient ..> TMimeComposer
~~~

One client owns its parser and session and retains the channel interface. The channel owns one socket; concurrent access to the same session/channel is unsupported. Inject a channel at construction. Do not add a facade or new abstraction merely for naming symmetry.

SRP separates parsing, MIME, state and transport. DIP/Protected Variations isolate I/O behind ISmtpChannel. The adapter reuses mORMot2 sockets rather than implementing a second networking stack. The session is Information Expert for the protocol state; the client coordinates the attempt and owns its collaborators.

SendEmail in mORMot2 already supports SMTP and TLS; the independent component provides a typed attempt contract, explicit uncertain acceptance and separate testable protocol/MIME boundaries. No comparative performance advantage is claimed.

~~~mermaid
sequenceDiagram
  participant C as Client
  participant R as Relay
  C->>R: connect and secure EHLO (TLS implicit or STARTTLS)
  C->>R: AUTH if configured
  C->>R: MAIL FROM / RCPT TO / DATA
  R-->>C: 354
  C->>R: MIME body
  Note over C: Arm uncertainty before terminator write
  C->>R: DATA terminator
  R-->>C: final 250 or rejection
  C->>R: QUIT best effort
~~~

See [contracts](contracts.md) for acceptance and retry boundaries.
