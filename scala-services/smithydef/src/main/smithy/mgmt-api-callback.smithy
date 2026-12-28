$version: "2"
namespace retryagain.smithy.api.callback

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure

@simpleRestJson
@httpBearerAuth
service CallbackApi {
    version: "1.0"
    operations: [CreateCallback, ListCallbacks, GetCallback, UpdateCallback, DeleteCallback, ListCallbackCredentials, TestCallbackConnection]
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

/// Configure either a deployment-managed alias or a comma-separated bootstrap list.
structure KafkaDestination {
    @required
    topic: String
    clusterRef: String
    bootstrapServers: String
    securityProtocol: String
    authRef: String
}

structure SqsDestination {
    @required
    queueUrl: String
    @required
    region: String
    roleRef: String
    messageGroupId: String
}

structure SnsDestination {
    @required
    topicArn: String
    @required
    region: String
    roleRef: String
    messageGroupId: String
}

structure NoopDestination {}

union CallbackEndpoint {
    noop: NoopDestination
    http: HttpDestination
    kinesis: KinesisDestination
    kafka: KafkaDestination
    sqs: SqsDestination
    sns: SnsDestination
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

structure CallbackCredential {
    @required
    alias: String
    @required
    transport: String
    @required
    mechanism: String
}

list CallbackCredentials {
    member: CallbackCredential
}

@readonly
@http(method: "GET", uri: "/management/callback-credentials", code: 200)
operation ListCallbackCredentials {
    output := {
        @required
        credentials: CallbackCredentials
    }
}

@http(method: "POST", uri: "/management/callbacks/{id}/test", code: 200)
operation TestCallbackConnection {
    input := {
        @required
        @httpLabel
        id: UUID
    }
    output := {
        @required
        connected: Boolean
        @required
        detail: String
    }
    errors: [CallbackNotFound, StorageFailure]
}
