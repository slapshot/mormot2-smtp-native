# SMTP-01C — independent consumer qualification

2026-12-08. PASS. Generator commit b6acc3baedbc299310c219b43f6d2339b7706481. Component gitlink 3885b7762d47dac31295d4c5970d045732ca3371. FPC 3.2.5, mORMot2 18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff, Linux x86-64. Separate clean Git consumer, public API only. Compiled 145,070 lines in 2.7 s.

| Scenario | Implicit TLS | STARTTLS |
| --- | --- | --- |
| Invalid MIME rejected before I/O | PASS | PASS |
| Secure probe | PASS | PASS |
| Authenticated submission with HTML/attachment | PASS | PASS |
| Lost final reply classified uncertain | PASS | PASS |

Eight HeapTrc reports, all zero unfreed blocks. All synthetic fixtures. No real relay, delivery, Debian 13 or independent security review claimed. Raw evidence kept private; this is the aggregate report.
