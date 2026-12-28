$version: "2"
namespace retryagain.smithy.api.alert

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure
use retryagain.smithy.api.callback#CallbackNotFound

@simpleRestJson
@httpBearerAuth
service AlertApi {
    version: "1.0"
    operations: [CreateAlertRule, GetAlertRule, UpdateAlertRule, DeleteAlertRule, ListAlertRules, ListAlertEvents]
}

@error("client")
@httpError(400)
structure InvalidAlertRule {}

@error("client")
@httpError(404)
structure AlertRuleNotFound {}

enum AlertMetric {
    OLDEST_DUE_LAG_SECONDS
    CALLBACK_FAILURES_5M
    EXHAUSTED
    UNRESOLVED_SECONDS
}

structure AlertDefinition {
    @required name: String
    @required metric: AlertMetric
    @required threshold: Integer
    @required callbackId: UUID
    @required enabled: Boolean
    transactionServiceName: String
    transactionGroupName: String
    escalationAfterSeconds: Integer
    escalationCallbackId: UUID
}

structure AlertRule {
    @required id: UUID
    @required definition: AlertDefinition
    observed: Long
    @timestampFormat("date-time") checkedAt: Timestamp
    @timestampFormat("date-time") openedAt: Timestamp
    @timestampFormat("date-time") escalatedAt: Timestamp
}

/// Metadata only. Retries of the same notification keep their eventId.
structure AlertNotification {
    @required eventId: UUID
    @required incidentId: UUID
    @required ruleId: UUID
    @required name: String
    @required metric: AlertMetric
    @required kind: String
    @required threshold: Integer
    @required observed: Long
    @required @timestampFormat("date-time") occurredAt: Timestamp
    transactionServiceName: String
    transactionGroupName: String
}

structure AlertEvent {
    @required message: AlertNotification
    @required destinationId: UUID
    @required status: String
    @required attempts: Integer
}

list AlertRules { member: AlertRule }
list AlertEvents { member: AlertEvent }

@http(method: "POST", uri: "/management/alerts", code: 201)
operation CreateAlertRule {
    input := { @required @httpPayload definition: AlertDefinition }
    output: AlertRule
    errors: [InvalidAlertRule, CallbackNotFound, StorageFailure]
}
@readonly
@http(method: "GET", uri: "/management/alerts/{id}", code: 200)
operation GetAlertRule {
    input := { @required @httpLabel id: UUID }
    output: AlertRule
    errors: [AlertRuleNotFound, StorageFailure]
}
@idempotent
@http(method: "PUT", uri: "/management/alerts/{id}", code: 200)
operation UpdateAlertRule {
    input := {
        @required @httpLabel id: UUID
        @required @httpPayload definition: AlertDefinition
    }
    output: AlertRule
    errors: [InvalidAlertRule, CallbackNotFound, AlertRuleNotFound, StorageFailure]
}
@idempotent
@http(method: "DELETE", uri: "/management/alerts/{id}", code: 204)
operation DeleteAlertRule {
    input := { @required @httpLabel id: UUID }
    errors: [AlertRuleNotFound, StorageFailure]
}
@readonly
@http(method: "GET", uri: "/management/alerts", code: 200)
operation ListAlertRules {
    output := { @required rules: AlertRules }
    errors: [StorageFailure]
}
@readonly
@http(method: "GET", uri: "/management/alert-events", code: 200)
operation ListAlertEvents {
    output := { @required events: AlertEvents }
    errors: [StorageFailure]
}
