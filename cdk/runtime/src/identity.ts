import { resourcePrefix } from "../../common/names";
import {
  Stack,
  CfnOutput,
  RemovalPolicy,
  aws_cognito as cognito,
} from "aws-cdk-lib";
import { Runtime } from "../../common/config";

export function identity(stack: Stack, c: Runtime) {
  if (!("managedPool" in c.auth)) return { ...c.auth, sender: undefined };
  const spec = c.auth.managedPool;
  const pool = new cognito.CfnUserPool(stack, "PilotPool", {
    userPoolName: resourcePrefix(c.pod, "runtime") + "-users",
    adminCreateUserConfig: { allowAdminCreateUserOnly: true },
    usernameConfiguration: { caseSensitive: false },
    mfaConfiguration: "ON",
    enabledMfas: ["SOFTWARE_TOKEN_MFA"],
    accountRecoverySetting: {
      recoveryMechanisms: [{ name: "admin_only", priority: 1 }],
    },
    policies: {
      passwordPolicy: {
        minimumLength: 14,
        requireUppercase: true,
        requireLowercase: true,
        requireNumbers: true,
        requireSymbols: true,
        temporaryPasswordValidityDays: 3,
      },
    },
  });
  pool.applyRemovalPolicy(RemovalPolicy.RETAIN);
  const issuer =
    "https://cognito-idp." + c.aws.region + ".amazonaws.com/" + pool.ref;
  const domainPrefix = [
    resourcePrefix(c.pod, "runtime"),
    spec.prefix,
    stack.account,
  ].join("-");
  const domain = `https://${domainPrefix}.auth.${c.aws.region}.amazoncognito.com`;
  new cognito.CfnUserPoolDomain(stack, "LoginDomain", {
    userPoolId: pool.ref,
    domain: domainPrefix,
  });
  for (const role of ["bootstrap", "member"])
    new cognito.CfnUserPoolGroup(stack, "UserGroup" + role, {
      userPoolId: pool.ref,
      groupName: "retryagain:" + role,
    });
  const server = new cognito.CfnUserPoolResourceServer(stack, "SubmissionApi", {
    userPoolId: pool.ref,
    identifier: "retryagain",
    name: "RetryAgain",
    scopes: [
      { scopeName: "submit", scopeDescription: "Submit failed transactions" },
    ],
  });
  const sender = new cognito.CfnUserPoolClient(stack, "SenderClient", {
    userPoolId: pool.ref,
    clientName: spec.service,
    generateSecret: true,
    allowedOAuthFlowsUserPoolClient: true,
    allowedOAuthFlows: ["client_credentials"],
    allowedOAuthScopes: ["retryagain/submit"],
    accessTokenValidity: 15,
    tokenValidityUnits: { accessToken: "minutes" },
    explicitAuthFlows: ["ALLOW_REFRESH_TOKEN_AUTH"],
  });
  sender.addResourceDependency(server);
  new CfnOutput(stack, "UserPoolId", { value: pool.ref });
  new CfnOutput(stack, "SenderClientId", { value: sender.ref });
  new CfnOutput(stack, "TokenEndpoint", { value: domain + "/oauth2/token" });
  return {
    issuer,
    jwks: issuer + "/.well-known/jwks.json",
    audience: sender.ref,
    sender: spec.service,
    cognito: { issuer, domain, createClient: true, clientId: undefined },
  };
}
