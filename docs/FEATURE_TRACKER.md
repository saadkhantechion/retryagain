# Feature tracker
- RA-001 Submission and duplicate detection — drafted, untested
- RA-002 Atomic success acknowledgment — drafted, untested
- RA-003 PostgreSQL, HikariCP and Flyway OSS — drafted, untested
- RA-004 Policy administration — pending, local fixture only
- RA-005 Policy fibers, leases, SKIP LOCKED claims and transactional outbox — pending
- RA-006 Kafka executor, attempt history and callback delivery — pending
- RA-007 CDK prerequisite and runtime stacks, upgrade checks — pending
- RA-008 Authentication, authorization and retention — pending

Local only. Use synthetic data. The seeded pair is BillingService / InvoiceGeneration. Unknown success returns 404 and must be retried after registration. Duplicate failures return the current state without replacing the payload. A changed payload conflicts. No partitioning until benchmarked.