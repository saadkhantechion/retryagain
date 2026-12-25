$version: "2"
namespace retryagain.smithy.api.policy

use alloy#simpleRestJson
use alloy#UUID
use retryagain.api#StorageFailure
use retryagain.api#ScopeName
use retryagain.smithy.api.callback#CallbackNotFound

@simpleRestJson
service PolicyApi {
    version: "1.0"
    operations: [CreatePolicy, GetPolicy, UpdatePolicy, DeletePolicy]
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

union RetryInterval {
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
}

structure PolicyResult {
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
