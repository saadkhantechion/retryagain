$version: "2"
namespace retryagain.api

use alloy#simpleRestJson
use smithy4s.meta#unwrap

@unwrap
@mediaType("text/plain")
string ResponseText

@simpleRestJson
service ReceiverService {
    version: "1.0"
    operations: [Health, SubmitTransaction]
}

@readonly
@http(method: "GET", uri: "/health", code: 200)
operation Health {
    output := {
        @required
        @httpPayload
        body: ResponseText
    }
}

/// New failures return 202. Replays and acknowledgments return 200.
@http(method: "POST", uri: "/v1/transactions", code: 202)
operation SubmitTransaction {
    input := {
        @required
        @httpPayload
        transaction: TransactionEnvelope
    }
    output := {
        @httpResponseCode
        statusCode: Integer
        @required
        @httpPayload
        state: ResponseText
    }
    errors: [InvalidMessage, UnknownTransaction, PayloadConflict, TooLarge, UnknownPolicy, StorageFailure]
}

@error("client")
@httpError(400)
structure InvalidMessage {
    @httpPayload
    body: ResponseText = "INVALID"
}

@error("client")
@httpError(404)
structure UnknownTransaction {
    @httpPayload
    body: ResponseText = "UNKNOWN"
}

@error("client")
@httpError(409)
structure PayloadConflict {
    @httpPayload
    body: ResponseText = "CONFLICT"
}

@error("client")
@httpError(413)
structure TooLarge {
    @httpPayload
    body: ResponseText = "TOO_LARGE"
}

@error("client")
@httpError(422)
structure UnknownPolicy {
    @httpPayload
    body: ResponseText = "UNKNOWN_POLICY"
}

@error("server")
@httpError(500)
structure StorageFailure {
    @httpPayload
    body: ResponseText = "ERROR"
}
