$version: "2"
namespace retryagain.smithy.api.callback

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure

@simpleRestJson
@httpBearerAuth
service CallbackApi {
    version: "1.0"
    operations: [CreateCallback, ListCallbacks, GetCallback, UpdateCallback, DeleteCallback]
}

structure HttpDestination {
    @required
    url: String
    authRef: String
}

structure KinesisDestination {
    @required
    streamName: String
    @required
    region: String
    roleRef: String
}

structure KafkaDestination {
    @required
    clusterRef: String
    @required
    topic: String
}

union CallbackEndpoint {
    http: HttpDestination
    kinesis: KinesisDestination
    kafka: KafkaDestination
}

structure CallbackDefinition {
    @required
    name: String
    @required
    endpoint: CallbackEndpoint
}

structure CallbackResult {
    @required
    id: UUID
    @required
    callback: CallbackDefinition
}

@http(method: "POST", uri: "/management/callbacks", code: 201)
operation CreateCallback {
    input := {
        @required
        @httpPayload
        definition: CallbackDefinition
    }
    output: CallbackResult
    errors: [InvalidConfiguration, StorageFailure]
}

list CallbackList {
    member: CallbackResult
}

structure ListCallbacksResult {
    @required
    callbacks: CallbackList
}

@readonly
@http(method: "GET", uri: "/management/callbacks", code: 200)
operation ListCallbacks {
    output: ListCallbacksResult
    errors: [StorageFailure]
}

@readonly
@http(method: "GET", uri: "/management/callbacks/{id}", code: 200)
operation GetCallback {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    output: CallbackResult
    errors: [CallbackNotFound, StorageFailure]
}

@idempotent
@http(method: "PUT", uri: "/management/callbacks/{id}", code: 200)
operation UpdateCallback {
    input := {
        @required
        @httpLabel
        id: UUID
        @required
        @httpPayload
        definition: CallbackDefinition
    }
    output: CallbackResult
    errors: [InvalidConfiguration, CallbackNotFound, StorageFailure]
}

@idempotent
@http(method: "DELETE", uri: "/management/callbacks/{id}", code: 204)
operation DeleteCallback {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    errors: [CallbackNotFound, CallbackConflict, StorageFailure]
}

@error("client")
@httpError(400)
structure InvalidConfiguration {}

@error("client")
@httpError(404)
structure CallbackNotFound {}

@error("client")
@httpError(409)
structure CallbackConflict {}
