$version: "2"
namespace retryagain.smithy.api.archive

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure

@simpleRestJson
@httpBearerAuth
service ArchiveApi {
    version: "1.0"
    operations: [GetArchive, PreviewArchive, StartArchive, SetArchiveSchedule, PauseArchiveSchedule, ResumeArchiveSchedule, DisableArchiveSchedule]
}

@error("client")
@httpError(400)
structure InvalidArchiveRequest {}

@error("client")
@httpError(409)
structure ArchiveBusy {}

structure ArchivePreview {
    @required @timestampFormat("date-time") cutoff: Timestamp
    @required eligible: Long
}

structure ArchiveSchedule {
    @required ageDays: Integer
    @required everyHours: Integer
    @required paused: Boolean
    @timestampFormat("date-time") nextRun: Timestamp
}

structure ArchiveRun {
    @required operation: String
    retentionDays: Integer
    @required id: UUID
    @required trigger: String
    @required status: String
    @required @timestampFormat("date-time") requestedAt: Timestamp
    @required @timestampFormat("date-time") cutoff: Timestamp
    @required archived: Long
    @required attempts: Long
    @required publications: Long
    @timestampFormat("date-time") finishedAt: Timestamp
    failure: String
}

list ArchiveRuns { member: ArchiveRun }

structure ArchiveStatus {
    @required runs: ArchiveRuns
    schedule: ArchiveSchedule
}

@readonly
@http(method: "GET", uri: "/management/archives", code: 200)
operation GetArchive {
    output: ArchiveStatus
    errors: [StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/archives/preview", code: 200)
operation PreviewArchive {
    input := { @required @httpQuery("ageDays") ageDays: Integer }
    output: ArchivePreview
    errors: [InvalidArchiveRequest, StorageFailure]
}

@http(method: "POST", uri: "/management/archives/runs", code: 202)
operation StartArchive {
    input := { @required ageDays: Integer }
    output: ArchiveRun
    errors: [ArchiveBusy, InvalidArchiveRequest, StorageFailure]
}

@idempotent
@http(method: "PUT", uri: "/management/archives/schedule", code: 200)
operation SetArchiveSchedule {
    input := {
        @required ageDays: Integer
        @required everyHours: Integer
    }
    output: ArchiveSchedule
    errors: [InvalidArchiveRequest, StorageFailure]
}

@idempotent
@http(method: "DELETE", uri: "/management/archives/schedule", code: 204)
operation DisableArchiveSchedule {
    errors: [StorageFailure]
}

@error("client")
@httpError(404)
structure ArchiveScheduleMissing {}

structure ArchiveInvocation {
    @required source: String
    time: String
    ageDays: Integer
    runId: UUID
}

@idempotent
@http(method: "POST", uri: "/management/archives/schedule/pause", code: 200)
operation PauseArchiveSchedule {
    output: ArchiveSchedule
    errors: [ArchiveScheduleMissing, StorageFailure]
}

@idempotent
@http(method: "POST", uri: "/management/archives/schedule/resume", code: 200)
operation ResumeArchiveSchedule {
    output: ArchiveSchedule
    errors: [ArchiveScheduleMissing, StorageFailure]
}
