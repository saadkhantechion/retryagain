$version: "2"
namespace retryagain.smithy.api.purge

use alloy#simpleRestJson
use retryagain.smithy.api.receiver#StorageFailure
use retryagain.smithy.api.archive#ArchiveBusy
use retryagain.smithy.api.archive#ArchiveRun

@simpleRestJson
@httpBearerAuth
service PurgeApi {
    version: "1.0"
    operations: [GetPurgePolicy, SetPurgePolicy, PreviewPurge, StartPurge]
}

@error("client")
@httpError(400)
structure InvalidPurgeRequest {}

structure PurgePolicy {
    @required retentionDays: Integer
    @required enabled: Boolean
    @required scheduler: String
    @timestampFormat("date-time") nextRun: Timestamp
}

structure PurgePreview {
    @required @timestampFormat("date-time") cutoff: Timestamp
    @required eligible: Long
    @required attempts: Long
    @required publications: Long
    @required token: String
}

@readonly
@http(method: "GET", uri: "/management/archives/purge", code: 200)
operation GetPurgePolicy {
    output: PurgePolicy
    errors: [StorageFailure]
}

@idempotent
@http(method: "PUT", uri: "/management/archives/purge", code: 200)
operation SetPurgePolicy {
    input := {
        @required retentionDays: Integer
        @required enabled: Boolean
    }
    output: PurgePolicy
    errors: [InvalidPurgeRequest, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/archives/purge/preview", code: 200)
operation PreviewPurge {
    output: PurgePreview
    errors: [StorageFailure]
}

@http(method: "POST", uri: "/management/archives/purge/runs", code: 202)
operation StartPurge {
    input := {
        @required token: String
        @required confirmation: String
    }
    output: ArchiveRun
    errors: [InvalidPurgeRequest, ArchiveBusy, StorageFailure]
}
