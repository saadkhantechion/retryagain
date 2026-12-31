$version: "2"
namespace retryagain.smithy.api.recovery

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#ScopeName
use retryagain.smithy.api.receiver#StorageFailure

@simpleRestJson
@httpBearerAuth
service RecoveryApi {
    version: "1.0"
    operations: [ListBulkOperations, GetBulkOperation, ControlBulkOperation, ListDeadLetters, RedriveDeadLetter, PreviewBulkRetry, ConfirmBulkRetry, GetOperationalMetrics, GetRecoveryReport, GetDashboard, GetRecovery, SearchRecovery, GetRecoveryAudit, PauseGroup, ResumeGroup, ReplayTransaction, QuarantineTransaction, ReleaseTransaction, OverrideExpiryTransaction]
}

@error("client")
@httpError(400)
structure InvalidRecoveryRequest {}

@error("client")
@httpError(404)
structure RecoveryNotFound {}

@error("client")
@httpError(409)
structure RecoveryConflict {}

structure RecoverySummary {
    @required transactionUUID: UUID
    @required status: String
    @required state: String
    @required revision: Long
    @required attempts: Integer
    @required retryLimit: Integer
    @required paused: Boolean
    correlationId: String
    @timestampFormat("date-time")
    due: Timestamp
    @timestampFormat("date-time")
    expiresAt: Timestamp
}

structure Attempt {
    @required executionUUID: UUID
    @required attemptNumber: Integer
    @required callbackType: String
    @required outcome: String
    @required @timestampFormat("date-time") startedAt: Timestamp
    @timestampFormat("date-time") completedAt: Timestamp
    httpStatus: Integer
}

structure AuditEntry {
    @required action: String
    @required actor: String
    @required reason: String
    @required @timestampFormat("date-time") recordedAt: Timestamp
    transactionUUID: UUID
    revision: Long
}

list Attempts { member: Attempt }
list Transactions { member: RecoverySummary }
list AuditEntries { member: AuditEntry }

@sensitive
structure RecoveryDetail {
    @timestampFormat("date-time") purgedAt: Timestamp
    @required transaction: RecoverySummary
    @required history: Attempts
    /// Original payload text, omitted unless requested by an operator and retained.
    transactionPayload: String
    payloadIsJson: Boolean
}

structure RecoveryMatches {
    @required transactions: Transactions
}

structure AuditHistory {
    @required entries: AuditEntries
}

@readonly
@http(method: "GET", uri: "/management/recovery/{serviceName}/{groupName}/transactions/{id}", code: 200)
operation GetRecovery {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpLabel id: UUID
        @httpQuery("includePayload") includePayload: Boolean
    }
    output: RecoveryDetail
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/recovery/{serviceName}/{groupName}/transactions", code: 200)
operation SearchRecovery {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpQuery("correlationId") correlationId: String
    }
    output: RecoveryMatches
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/recovery/{serviceName}/{groupName}/audit", code: 200)
operation GetRecoveryAudit {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
    }
    output: AuditHistory
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}

@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/pause", code: 204)
operation PauseGroup {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required reason: String
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}

@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/resume", code: 204)
operation ResumeGroup {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required reason: String
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}

@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/transactions/{id}/replay", code: 202)
operation ReplayTransaction {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpLabel id: UUID
        @required reason: String
        @required expectedRevision: Long
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}


@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/transactions/{id}/quarantine", code: 202)
operation QuarantineTransaction {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpLabel id: UUID
        @required reason: String
        @required expectedRevision: Long
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}


@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/transactions/{id}/release", code: 202)
operation ReleaseTransaction {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpLabel id: UUID
        @required reason: String
        @required expectedRevision: Long
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}


@http(method: "POST", uri: "/management/recovery/{serviceName}/{groupName}/transactions/{id}/override-expiry", code: 202)
operation OverrideExpiryTransaction {
    input := {
        @required @httpLabel serviceName: ScopeName
        @required @httpLabel groupName: ScopeName
        @required @httpLabel id: UUID
        @required reason: String
        @required expectedRevision: Long
    }
    errors: [InvalidRecoveryRequest, RecoveryNotFound, RecoveryConflict, StorageFailure]
}


@readonly
@http(method: "GET", uri: "/management/dashboard", code: 200)
operation GetDashboard {
    input := {
        @httpQuery("service") service: String
        @httpQuery("group") group: String
        @httpQuery("search") search: String
        @httpQuery("state") state: String
        @httpQuery("failureCode") failureCode: String
        @httpQuery("dateField") dateField: String
        @httpQuery("fromTime") fromTime: String
        @httpQuery("toTime") toTime: String
        @httpQuery("minAttempts") minAttempts: Integer
        @httpQuery("maxAttempts") maxAttempts: Integer
        @httpQuery("offset") offset: Integer
    }
    output: Dashboard
    errors: [InvalidRecoveryRequest, StorageFailure]
}

structure DashboardRow {
    @required service: String
    @required group: String
    @required transaction: RecoverySummary
    @required @timestampFormat("date-time") updatedAt: Timestamp
}

list DashboardRows { member: DashboardRow }

structure Dashboard {
    @required backlog: Long
    @required exhausted: Long
    @required expired: Long
    @required resolved: Long
    @required total: Long
    @required rows: DashboardRows
}

@readonly
@http(method: "GET", uri: "/management/metrics", code: 200)
operation GetOperationalMetrics {
    output: OperationalMetrics
    errors: [StorageFailure]
}

structure OperationalMetrics {
    @required overdue: Long
    @required oldestDueLagSeconds: Long
    @required queued: Long
    @required callbackFailuresLast5m: Long
    @required exhausted: Long
}

structure RecoveryFilter {
    service: String
    group: String
    search: String
    state: String
    failureCode: String
    dateField: String
    fromTime: String
    toTime: String
    minAttempts: Integer
    maxAttempts: Integer
}

structure SelectedRetry {
    @required service: String
    @required group: String
    @required transactionUUID: UUID
    @required revision: Long
}

list SelectedRetries { member: SelectedRetry }

@http(method: "POST", uri: "/management/bulk-retries/preview", code: 200)
operation PreviewBulkRetry {
    input := {
        @required filters: RecoveryFilter
        @required allMatching: Boolean
        selected: SelectedRetries
    }
    output: BulkPreview
    errors: [InvalidRecoveryRequest, StorageFailure]
}

structure BulkPreview {
    @required previewId: UUID
    @required matched: Long
    @required eligible: Long
    @required pending: Long
    @required exhausted: Long
    @required @timestampFormat("date-time") expiresAt: Timestamp
}

@http(method: "POST", uri: "/management/bulk-retries/{previewId}/confirm", code: 202)
operation ConfirmBulkRetry {
    input := {
        @required @httpLabel previewId: UUID
        @required reason: String
        batchSize: Integer
        delayMillis: Integer
    }
    output: BulkResult
    errors: [InvalidRecoveryRequest, RecoveryConflict, RecoveryNotFound, StorageFailure]
}

structure BulkResult {
    @required operationId: UUID
    @required status: String
}

/// Kafka notification. No transaction payloads or client credentials.
structure BulkRetryRequest {
    @required contractVersion: String
    @required operationId: UUID
    @required generation: Long
}

structure BulkOperation {
    @required operationId: UUID
    @required status: String
    @required actor: String
    @required reason: String
    @required @timestampFormat("date-time") requestedAt: Timestamp
    @required matched: Long
    @required eligible: Long
    @required processed: Long
    @required scheduled: Long
    @required batchSize: Integer
    @required delayMillis: Integer
    @required filters: RecoveryFilter
    @required revision: Long
}

list BulkOperations { member: BulkOperation }
structure BulkPage { @required items: BulkOperations }

structure BulkItem {
    @required service: String
    @required group: String
    @required transactionUUID: UUID
    @required outcome: String
}
list BulkItems { member: BulkItem }
structure BulkDetail {
    @required operation: BulkOperation
    @required items: BulkItems
}

structure DeadLetter {
    @required letterId: UUID
    @required source: String
    @required reason: String
    @required status: String
    @required @timestampFormat("date-time") receivedAt: Timestamp
    replayedBy: String
    replayReason: String
}
list DeadLetters { member: DeadLetter }
structure DeadLetterPage { @required items: DeadLetters }

@readonly
@http(method: "GET", uri: "/management/bulk-retries", code: 200)
operation ListBulkOperations {
    input := { @httpQuery("offset") offset: Integer }
    output: BulkPage
    errors: [InvalidRecoveryRequest, StorageFailure]
}
@readonly
@http(method: "GET", uri: "/management/bulk-retries/{operationId}", code: 200)
operation GetBulkOperation {
    input := {
        @required @httpLabel operationId: UUID
        @httpQuery("offset") offset: Integer
    }
    output: BulkDetail
    errors: [InvalidRecoveryRequest, RecoveryNotFound, StorageFailure]
}
@http(method: "POST", uri: "/management/bulk-retries/{operationId}/control", code: 200)
operation ControlBulkOperation {
    input := {
        @required @httpLabel operationId: UUID
        @required command: String
        @required revision: Long
        @required reason: String
    }
    output: BulkResult
    errors: [InvalidRecoveryRequest, RecoveryConflict, RecoveryNotFound, StorageFailure]
}
@readonly
@http(method: "GET", uri: "/management/dead-letters", code: 200)
operation ListDeadLetters {
    input := { @httpQuery("offset") offset: Integer }
    output: DeadLetterPage
    errors: [InvalidRecoveryRequest, StorageFailure]
}
@http(method: "POST", uri: "/management/dead-letters/{letterId}/redrive", code: 202)
operation RedriveDeadLetter {
    input := {
        @required @httpLabel letterId: UUID
        @required reason: String
    }
    errors: [InvalidRecoveryRequest, RecoveryConflict, RecoveryNotFound, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/reports/recovery", code: 200)
operation GetRecoveryReport {
    input := {
        @required @httpQuery("from") fromDate: String
        @required @httpQuery("until") untilDate: String
        @httpQuery("service") service: String
        @httpQuery("group") group: String
    }
    output: RecoveryReport
    errors: [InvalidRecoveryRequest, StorageFailure]
}

structure RecoveryReport {
    @required totals: RecoveryMetrics
    @required days: RecoveryDays
}
list RecoveryDays { member: RecoveryDay }
structure RecoveryDay {
    @required date: String
    @required metrics: RecoveryMetrics
}
structure RecoveryMetrics {
    @required registered: Long
    @required resolved: Long
    @required outstanding: Long
    @required exhausted: Long
    @required expired: Long
    @required quarantined: Long
    @required attempts: Long
    @required delivered: Long
    @required unsuccessful: Long
    meanRecoverySeconds: Long
}
