$version: "2"
namespace retryagain.smithy.api.policy

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure
use retryagain.smithy.api.receiver#ScopeName
use retryagain.smithy.api.callback#CallbackNotFound

@simpleRestJson
@httpBearerAuth
service PolicyApi {
    version: "1.0"
    operations: [CreatePolicy, ListPolicies, GetPolicy, UpdatePolicy, DeletePolicy]
}

structure FixedInterval {
    @required
    intervalSeconds: Integer
}

structure BackoffInterval {
    @required
    initialDelaySeconds: Integer
    @required
    multiplier: Integer
    @required
    maxDelaySeconds: Integer
}

list DelayList { member: Integer }
structure SequenceInterval {
    @required
    delaysSeconds: DelayList
}
structure ManualInterval {}

list Weekdays { member: Integer }
list HolidayDates { member: String }

structure BusinessCalendar {
    @required
    timeZone: String
    /// ISO weekday numbers, Monday = 1 through Sunday = 7.
    @required
    weekdays: Weekdays
    @required
    opensAt: String
    @required
    closesAt: String
    holidays: HolidayDates
}

union RetryInterval {
    sequence: SequenceInterval
    manual: ManualInterval
    fixed: FixedInterval
    backoff: BackoffInterval
}

structure PolicyDefinition {
    @required
    transactionServiceName: ScopeName
    @required
    transactionGroupName: ScopeName
    @required
    retryCount: Integer
    @required
    retryInterval: RetryInterval
    @required
    callbackId: UUID
    /// Optional lifetime measured from registration, in seconds.
    @range(min: 1)
    retryExpirySeconds: Integer
    businessCalendar: BusinessCalendar
}

structure PolicyResult {
    @required paused: Boolean
    @required
    version: Integer
    @required
    definition: PolicyDefinition
}

@http(method: "POST", uri: "/management/policies", code: 201)
operation CreatePolicy {
    input := {
        @required
        @httpPayload
        definition: PolicyDefinition
    }
    output: PolicyResult
    errors: [InvalidConfiguration, CallbackNotFound, PolicyConflict, StorageFailure]
}

list PolicyList {
    member: PolicyResult
}

structure ListPoliciesResult {
    @required
    policies: PolicyList
}

@readonly
@http(method: "GET", uri: "/management/policies", code: 200)
operation ListPolicies {
    output: ListPoliciesResult
    errors: [StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/services/{serviceName}/groups/{groupName}/policy", code: 200)
operation GetPolicy {
    input := {
        @required
        @httpLabel
        serviceName: ScopeName
        @required
        @httpLabel
        groupName: ScopeName
    }
    output: PolicyResult
    errors: [PolicyNotFound, StorageFailure]
}

@idempotent
@http(method: "PUT", uri: "/management/services/{serviceName}/groups/{groupName}/policy", code: 200)
operation UpdatePolicy {
    input := {
        @required
        @httpLabel
        serviceName: ScopeName
        @required
        @httpLabel
        groupName: ScopeName
        @required
        @httpPayload
        definition: PolicyDefinition
    }
    output: PolicyResult
    errors: [InvalidConfiguration, CallbackNotFound, PolicyNotFound, StorageFailure]
}

@idempotent
@http(method: "DELETE", uri: "/management/services/{serviceName}/groups/{groupName}/policy", code: 204)
operation DeletePolicy {
    input := {
        @required
        @httpLabel
        serviceName: ScopeName
        @required
        @httpLabel
        groupName: ScopeName
    }
    errors: [PolicyNotFound, PolicyConflict, StorageFailure]
}

@error("client")
@httpError(400)
structure InvalidConfiguration {}

@error("client")
@httpError(404)
structure PolicyNotFound {}

@error("client")
@httpError(409)
structure PolicyConflict {}
