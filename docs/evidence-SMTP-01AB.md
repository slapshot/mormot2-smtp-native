# SMTP-01A/B — standalone full qualification (2026-12-08)

Qualified source commit: 3885b7762d47dac31295d4c5970d045732ca3371. Official mORMot2: 18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff. Linux x86-64 (Omarchy), FPC 3.2.5, OpenSSL 4.1.1, Python 3.14.10. Private evidence archive SHA-256: b2c787073891cc8c1895f2f557ad4a30f9c67e882cec340cd5d3ccafcc5a4da7. Only aggregated synthetic test results are published; original logs remain private.

- Clean build: 312,174 lines, 6.1 s; 50 warnings attributable to upstream units, no warnings in component or lab Pascal units.
- Native: 461/461 assertions; TCP oracle: 6/6; TLS/MIME oracle: 3 unittest methods including 30 matrix subcases, invalid header and DNS mismatch before connect.
- Full load: 18 workloads, 18,000/18,000 accepted synthetic messages; NODELAY experiment: 32 workloads, 2,048/2,048 accepted.
- 89 HeapTrc reports with zero unfreed blocks; all 50 load processes report FD 6 -> 6 and threads 1 -> 1.
- Compiled unit inventory: no SQLite, ORM, REST, SOA or product units.
- No live delivery, Debian 13, absolute DNS/TLS/close deadline or independent security review claimed.

## Benchmark summary

Medians of three runs of 1,000 submissions with NODELAY on both ends. p50 and p99 are medians of per-run percentiles, not pooled percentiles. Local synthetic TLS relay; FPC -O1 with HeapTrc.

| TLS | Workers | Messages/s | p50 ms | p99 ms |
| --- | ---: | ---: | ---: | ---: |
| Implicit | 1 | 344.60 | 2.788 | 3.906 |
| Implicit | 4 | 999.27 | 3.611 | 5.682 |
| Implicit | 8 | 999.00 | 7.663 | 11.352 |
| STARTTLS | 1 | 322.36 | 2.980 | 4.079 |
| STARTTLS | 4 | 908.43 | 3.880 | 6.291 |
| STARTTLS | 8 | 907.92 | 7.987 | 11.389 |

NODELAY A/B, one worker, medians of two 64-message repetitions: implicit p50 88.368 ms (both off), 46.998 ms (client off), 46.482 ms (server off), 3.964 ms (both on). STARTTLS 88.585, 47.222, 47.227, 4.122 ms respectively. The Python fixture, TCP delayed acknowledgments and workload timing affect results; this is not a production throughput or comparative SendEmail benchmark. Four workers are a reasonable starting configuration for this fixture, not a universal optimum.
