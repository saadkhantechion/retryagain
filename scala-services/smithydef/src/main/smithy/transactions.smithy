$version: "2"
namespace retryagain.smithy.api.receiver

use alloy#UUID
use smithy4s.meta#unwrap

@unwrap
@pattern("^1[.]0$")
string ContractVersion

@length(min: 1)
string ScopeName

enum TransactionStatus {
    FAILED
    SUCCESS
}

/// A JSON object with sender-defined keys and JSON values.
map TransactionMetadata {
    key: String
    value: Document
}

/// The sender supplies a stable UUID scoped by service and group.
structure TransactionEnvelope {
    @required
    contractVersion: ContractVersion
    @required
    transactionUUID: UUID
    @required
    @timestampFormat("date-time")
    transactionTimestamp: Timestamp
    @required
    transactionServiceName: ScopeName
    @required
    transactionGroupName: ScopeName
    @required
    transactionStatus: TransactionStatus
    transactionCorrelationId: String
    transactionFailureCode: String
    transactionFailureMessage: String
    transactionMetadata: TransactionMetadata
    /// Opaque JSON value or string (including XML, plain text or Base64).
    /// Required for FAILED. A SUCCESS acknowledgment may omit it.
    transactionPayload: Document
}

/// Internal Kafka reference. Business data stays in PostgreSQL.
structure ExecutionRequest {
    @required
    tenantId: UUID
    @required
    executionUUID: UUID
    @required
    transactionUUID: UUID
    @required
    transactionServiceName: ScopeName
    @required
    transactionGroupName: ScopeName
    @required
    retryPolicyUUID: UUID
    @required
    retryPolicyVersion: Integer
    @required
    recordVersion: Long
}
