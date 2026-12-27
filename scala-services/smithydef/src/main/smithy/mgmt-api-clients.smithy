$version: "2"
namespace retryagain.smithy.api.clients
use alloy#simpleRestJson

@simpleRestJson
@httpBearerAuth
service ApiClients {
    version: "1.0"
    operations: [ListApiClients, RegisterApiClient, ChangeApiClient]
}

@error("client") @httpError(400) structure InvalidClient {}
@error("client") @httpError(409) structure ClientConflict {}
@error("client") @httpError(404) structure ClientMissing {}
@error("server") @httpError(503) structure ProviderUnavailable {}

structure ClientRegistration {
    @required clientId: String
    @required transactionServiceName: String
}
enum ClientAction {
    ROTATE
    RETIRE
    ENABLE
    DISABLE
}
structure ClientChange {
    @required action: ClientAction
    @required revision: Long
}
structure ApiClient {
    @required clientId: String
    @required transactionServiceName: String
    @required enabled: Boolean
    @required revision: Long
    @required rotationPending: Boolean
    lastIssuedAt: String
}
structure ClientEvent {
    @required actor: String
    @required clientId: String
    @required action: String
    @required recordedAt: String
}
list ClientList { member: ApiClient }
list ClientEvents { member: ClientEvent }
structure ClientDirectory {
    @required clients: ClientList
    @required events: ClientEvents
}
@sensitive
string ClientSecret
structure ClientResult {
    @required client: ApiClient
    clientSecret: ClientSecret
}

@readonly
@http(method: "GET", uri: "/management/api-clients", code: 200)
operation ListApiClients {
    output: ClientDirectory
    errors: [ProviderUnavailable]
}
@http(method: "POST", uri: "/management/api-clients", code: 201)
operation RegisterApiClient {
    input := { @required @httpPayload registration: ClientRegistration }
    output: ClientResult
    errors: [InvalidClient, ClientConflict, ProviderUnavailable]
}
@http(method: "POST", uri: "/management/api-clients/{clientId}", code: 200)
operation ChangeApiClient {
    input := {
        @required @httpLabel clientId: String
        @required @httpPayload change: ClientChange
    }
    output: ClientResult
    errors: [InvalidClient, ClientConflict, ClientMissing, ProviderUnavailable]
}
