$version: "2"
namespace retryagain.api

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
    transactionMetadata: Document
    /// Required for FAILED. A SUCCESS acknowledgment may omit it.
    transactionPayload: Document
}

/// Internal Kafka reference. Business data stays in PostgreSQL.
structure ExecutionRequest {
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
