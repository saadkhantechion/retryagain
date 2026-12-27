$version: "2"
namespace retryagain.smithy.api.directory

use alloy#simpleRestJson
use alloy#UUID

@simpleRestJson
@httpBearerAuth
service DirectoryApi {
 version: "1.0"
 operations: [CallbackHistory, PolicyHistory, ListUsers, PutUser, CurrentPermissions]
}

structure Revision {
 @required entityId: UUID
 @required version: Integer
 @required @timestampFormat("date-time") recordedAt: Timestamp
 @required definition: Document
}
list Revisions { member: Revision }
structure History { @required entries: Revisions }

@readonly
@http(method:"GET",uri:"/management/callbacks/{id}/history",code:200)
operation CallbackHistory {
 input := { @required @httpLabel id: UUID }
 output: History
}
@readonly
@http(method:"GET",uri:"/management/services/{serviceName}/groups/{groupName}/policy/history",code:200)
operation PolicyHistory {
 input := {
  @required @httpLabel serviceName: String
  @required @httpLabel groupName: String
 }
 output: History
}

structure Member {
 @required subject: String
 @required role: String
 @required enabled: Boolean
}
list Members { member: Member }
structure Directory { @required users: Members }
@readonly
@http(method:"GET",uri:"/management/users",code:200)
operation ListUsers { output: Directory }

@error("client")
@httpError(400)
structure InvalidMember {}
@idempotent
@http(method:"PUT",uri:"/management/users",code:200)
operation PutUser {
 input: Member
 output: Member
 errors: [InvalidMember]
}

list Permissions { member: String }
structure Access { @required permissions: Permissions }
@readonly
@http(method: "GET", uri: "/management/me", code: 200)
operation CurrentPermissions { output: Access }
