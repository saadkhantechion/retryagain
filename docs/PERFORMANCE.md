# Local performance checks

Run from the project root with Docker and sbt available.

    make load-test
    make load-test LOAD_ROWS=10001
    make load-test LOAD_ROWS=10001 LOAD_SCHEDULER_BATCH=50 LOAD_BULK_BATCH=250

The target selects @load through CucumberTestRunner. Each invocation starts a fresh PostgreSQL container on a dynamic port, applies V001 and removes the test stack on exit. Scenarios run sequentially with independent fixtures. The local application stack can stay up.

| Setting | Full suite | Load target | Range |
| --- | ---: | ---: | ---: |
| LOAD_ROWS | 65 | 2001 | 1–50000 |
| LOAD_CONCURRENCY | 4 | 4 | 1–32 |
| LOAD_SCHEDULER_BATCH | 16 | 100 | 1–1000 |
| LOAD_BULK_BATCH | 16 | 500 | 1–1000 |

The test pool allows eight database connections. Higher concurrency includes pool contention. Each measured workload has a ten-minute timeout. Use row counts that leave a partial batch to exercise the tail.

## Reading the LOAD lines

- **Receiver** measures requests per second through a shared in-memory http4s application. Each UUID is submitted twice with the same payload. The scenario checks one registration and one exact replay per identity and verifies the database counts.
- **Scheduler** measures rows queued per second for one running scheduler. Concurrent polls include extra drain checks. Every poll must respect the batch limit. Each due row must advance one revision with a matching outbox record.
- **Bulk** measures rows processed per second through one worker consuming sequential generation references. The management preview and confirmation run before timing. The delay is zero to isolate processing cost. The test checks accepted counts, generation count, per-row revision and audit coverage, completion and outbox cleanup.

Elapsed time covers each workload. p50 and p95 are nearest-rank milliseconds per request, poll or generation. They include application and database work. Setup, final verification, HTTP networking, Kafka transport, configured inter-batch pauses and callback delivery are outside these measurements. Only interpret throughput when the scenario passes.

Repeat comparisons on the same host with similar background load. Compare like workloads and review both throughput and tail latency. Short runs include JVM warm-up and have few batch samples. Use deployment-specific traffic and end-to-end measurements before changing production defaults.

## MS33 local comparison

Each run used 10,001 unique identities, four concurrent requests or polls, one serial bulk worker and a fresh test database. The receiver processed 20,002 requests in each run. Rates are rounded to whole units per second.

| Workload | Batch | Calls | Units/s | p50 ms | p95 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Receiver, first run | 1 | 20002 | 1413 | 2.49 | 4.51 |
| Receiver, second run | 1 | 20002 | 1629 | 2.17 | 3.60 |
| Scheduler | 100 | 105 | 18094 | 17.18 | 42.98 |
| Scheduler | 50 | 205 | 13264 | 13.04 | 34.92 |
| Bulk | 500 | 21 | 16795 | 28.72 | 34.31 |
| Bulk | 250 | 41 | 18882 | 12.60 | 16.00 |

Keep the current defaults of 100 for scheduler polls and 500 for bulk work. The larger scheduler batch drained the backlog faster. The smaller bulk batch ran faster in this sample with zero delay, but required 20 more generations. At the default 250 ms delay those additional gaps alone would add five seconds. Receiver throughput varied even with identical receiver settings. These two local runs provide a reference for future local testing. Production capacity remains unmeasured.
