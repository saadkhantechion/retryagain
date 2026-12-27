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
    operations: [GetOperationalMetrics, GetDashboard, GetRecovery, SearchRecovery, GetRecoveryAudit, PauseGroup, ResumeGroup, ReplayTransaction]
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

structure RecoveryDetail {
    @required transaction: RecoverySummary
    @required history: Attempts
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


@readonly
@http(method: "GET", uri: "/management/dashboard", code: 200)
operation GetDashboard {
    input := {
        @httpQuery("service") service: String
        @httpQuery("group") group: String
        @httpQuery("search") search: String
        @httpQuery("state") state: String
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
