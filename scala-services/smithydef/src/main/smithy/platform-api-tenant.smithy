$version: "2"
namespace retryagain.smithy.api.tenant

use alloy#simpleRestJson
use alloy#UUID
use retryagain.smithy.api.receiver#StorageFailure

@simpleRestJson
@httpBearerAuth
service TenantApi {
    version: "1.0"
    operations: [CreateTenant, GetTenant, ListTenants, UpdateTenant, DeleteTenant, ActivateTenant, SuspendTenant]
}

structure TenantDefinition {
    @required tenantName: String
    @required subdomain: String
}

enum TenantStatus {
    PENDING
    ACTIVE
    SUSPENDED
}

structure TenantResult {
    @required tenantId: UUID
    @required tenantName: String
    @required subdomain: String
    @required schemaName: String
    @required status: TenantStatus
    /// Returned by GetTenant. True when the latest versioned migration succeeded.
    provisioned: Boolean
    @required @timestampFormat("date-time") createdAt: Timestamp
}

list TenantList { member: TenantResult }
structure ListTenantsResult { @required tenants: TenantList }

@error("client") @httpError(400) structure InvalidTenant {}
@error("client") @httpError(404) structure TenantNotFound {}
@error("client") @httpError(409) structure TenantConflict {}

@http(method: "POST", uri: "/platform/tenants", code: 201)
operation CreateTenant {
    input := { @required @httpPayload definition: TenantDefinition }
    output: TenantResult
    errors: [InvalidTenant, TenantConflict, StorageFailure]
}

@readonly
@http(method: "GET", uri: "/platform/tenants", code: 200)
operation ListTenants {
    output: ListTenantsResult
    errors: [StorageFailure]
}

@readonly
@http(method: "GET", uri: "/platform/tenants/{id}", code: 200)
operation GetTenant {
    input := { @required @httpLabel id: UUID }
    output: TenantResult
    errors: [TenantNotFound, StorageFailure]
}

@http(method: "PUT", uri: "/platform/tenants/{id}", code: 200)
operation UpdateTenant {
    input := {
        @required @httpLabel id: UUID
        @required @httpPayload definition: TenantDefinition
    }
    output: TenantResult
    errors: [InvalidTenant, TenantNotFound, TenantConflict, StorageFailure]
}

/// Cancel a pending registration. Never drop a tenant schema.
@http(method: "DELETE", uri: "/platform/tenants/{id}", code: 204)
operation DeleteTenant {
    input := { @required @httpLabel id: UUID }
    errors: [TenantNotFound, TenantConflict, StorageFailure]
}

@http(method: "POST", uri: "/platform/tenants/{id}/activate", code: 200)
operation ActivateTenant {
    input := { @required @httpLabel id: UUID }
    output: TenantResult
    errors: [TenantNotFound, TenantConflict, StorageFailure]
}

@http(method: "POST", uri: "/platform/tenants/{id}/suspend", code: 200)
operation SuspendTenant {
    input := { @required @httpLabel id: UUID }
    output: TenantResult
    errors: [TenantNotFound, TenantConflict, StorageFailure]
}
