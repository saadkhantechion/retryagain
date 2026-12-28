$version: "2"
namespace retryagain.smithy.api.receiver

use alloy#simpleRestJson
use smithy4s.meta#unwrap

@unwrap
@mediaType("text/plain")
string ResponseText

@simpleRestJson
@httpBearerAuth
service ReceiverService {
    version: "1.0"
    operations: [Health, SubmitTransaction, PublishTransaction]
}

@readonly
@auth([])
@http(method: "GET", uri: "/health", code: 200)
operation Health {
    output := {
        @required
        @httpPayload
        body: ResponseText
    }
}

/// Requires Content-Type: application/json; version=1.0.
/// New failures return 202. Replays and acknowledgments return 200.
@http(method: "POST", uri: "/transactions", code: 202)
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
    errors: [ServiceForbidden, InvalidMessage, UnknownTransaction, PayloadConflict, TooLarge, UnknownPolicy, StorageFailure]
}

@error("client")
@httpError(403)
structure ServiceForbidden {
    @httpPayload
    body: ResponseText = "FORBIDDEN"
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

/// Authenticated console bridge. Acceptance means Kafka acknowledged the record.
@http(method: "POST", uri: "/transactions/kafka", code: 202)
operation PublishTransaction {
    input := {
        @required @httpPayload transaction: TransactionEnvelope
    }
    output := {
        @required @httpPayload state: ResponseText
    }
    errors: [ServiceForbidden, InvalidMessage, TooLarge, IngressNotConfigured, BrokerUnavailable]
}

@error("client")
@httpError(422)
structure IngressNotConfigured {
    @httpPayload body: ResponseText = "INGRESS_NOT_CONFIGURED"
}

@error("server")
@httpError(503)
structure BrokerUnavailable {
    @httpPayload body: ResponseText = "BROKER_UNAVAILABLE"
}
