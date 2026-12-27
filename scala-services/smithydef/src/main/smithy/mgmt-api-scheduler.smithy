$version: "2"
namespace retryagain.smithy.api.scheduler

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#ScopeName
use retryagain.smithy.api.receiver#StorageFailure
use retryagain.smithy.api.policy#PolicyNotFound

@simpleRestJson
@httpBearerAuth
service SchedulerApi {
    version: "1.0"
    operations: [CreateScheduler, GetScheduler, ListSchedulers, UpdateScheduler, DeleteScheduler, SetSchedulerPolicies]
}

/// Persist the requested running state for polling workers.
@simpleRestJson
@httpBearerAuth
service SchedulerControlApi {
    version: "1.0"
    operations: [StartScheduler, StopScheduler]
}

structure SchedulerDefinition {
    @required
    name: String
}

structure PolicyReference {
    @required
    transactionServiceName: ScopeName
    @required
    transactionGroupName: ScopeName
}

list PolicyReferences {
    member: PolicyReference
}

structure SchedulerPolicies {
    @required
    policies: PolicyReferences
}

structure SchedulerResult {
    @required
    id: UUID
    @required
    name: String
    @required
    running: Boolean
    @required
    policies: PolicyReferences
}

list SchedulerList {
    member: SchedulerResult
}

structure ListSchedulersResult {
    @required
    schedulers: SchedulerList
}

@http(method: "POST", uri: "/management/schedulers", code: 201)
operation CreateScheduler {
    input := {
        @required
        @httpPayload
        definition: SchedulerDefinition
    }
    output: SchedulerResult
    errors: [InvalidScheduler, SchedulerConflict, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/schedulers/{id}", code: 200)
operation GetScheduler {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    output: SchedulerResult
    errors: [SchedulerNotFound, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/schedulers", code: 200)
operation ListSchedulers {
    output: ListSchedulersResult
    errors: [StorageFailure]
}

@idempotent
@http(method: "PUT", uri: "/management/schedulers/{id}", code: 200)
operation UpdateScheduler {
    input := {
        @required
        @httpLabel
        id: UUID
        @required
        @httpPayload
        definition: SchedulerDefinition
    }
    output: SchedulerResult
    errors: [InvalidScheduler, SchedulerNotFound, SchedulerConflict, StorageFailure]
}

@idempotent
@http(method: "DELETE", uri: "/management/schedulers/{id}", code: 204)
operation DeleteScheduler {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    errors: [SchedulerNotFound, StorageFailure]
}

/// Replace the entire assignment atomically. An empty list detaches all policies.
@idempotent
@http(method: "PUT", uri: "/management/schedulers/{id}/policies", code: 200)
operation SetSchedulerPolicies {
    input := {
        @required
        @httpLabel
        id: UUID
        @required
        @httpPayload
        definition: SchedulerPolicies
    }
    output: SchedulerResult
    errors: [InvalidScheduler, SchedulerNotFound, PolicyNotFound, SchedulerConflict, StorageFailure]
}

@http(method: "POST", uri: "/management/schedulers/{id}/start", code: 202)
operation StartScheduler {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    errors: [SchedulerNotFound, SchedulerConflict, StorageFailure]
}

@http(method: "POST", uri: "/management/schedulers/{id}/stop", code: 202)
operation StopScheduler {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    errors: [SchedulerNotFound, SchedulerConflict, StorageFailure]
}

@error("client")
@httpError(400)
structure InvalidScheduler {}

@error("client")
@httpError(404)
structure SchedulerNotFound {}

@error("client")
@httpError(409)
structure SchedulerConflict {}
