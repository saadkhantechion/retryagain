import { read } from "./parameters";
import {
  Stack,
  RemovalPolicy,
  aws_ec2 as ec2,
  aws_rds as rds,
} from "aws-cdk-lib";
import { credentials } from "./credentials";
import { Settings } from "./config";
import { Network } from "./network";

export function postgres(stack: Stack, c: Settings, n: Network) {
  const spec = c.postgres;
  if (spec.mode === "existing") return spec;
  if (spec.mode === "shared") {
    const reference = (key: string) =>
      read(stack, spec.parameterPrefix + "/" + key);
    return {
      host: reference("PostgresHost"),
      name: reference("PostgresDatabase"),
      port: reference("PostgresPort"),
      applicationSecretArn:
        spec.applicationSecretArn ??
        credentials(
          stack,
          "ApplicationLogin",
          "ra_app",
          c.environment === "prod",
        ),
    };
  }
  const prod = c.environment === "prod";
  const group = new ec2.SecurityGroup(stack, "PostgresGroup", {
    vpc: n.vpc,
    allowAllOutbound: false,
  });
  for (const client of [
    n.services,
    n.workers ??
      ec2.SecurityGroup.fromSecurityGroupId(
        stack,
        "DatabaseSource",
        n.dbClient!,
        { mutable: false },
      ),
  ])
    group.addIngressRule(client, ec2.Port.tcp(5432));
  const subnets = new rds.CfnDBSubnetGroup(stack, "DatabaseSubnets", {
    dbSubnetGroupDescription: "Isolated PostgreSQL subnets",
    subnetIds: n.vpc.isolatedSubnets.map((s) => s.subnetId),
  });
  const parameters = new rds.CfnDBParameterGroup(stack, "DatabaseParameters", {
    family: "postgres16",
    description: "Enforce encrypted connections",
    parameters: { "rds.force_ssl": "1" },
  });
  const db = new rds.CfnDBInstance(stack, "Postgres", {
    engine: "postgres",
    engineVersion: spec.engineVersion,
    dbInstanceClass: spec.instanceType,
    dbName: "retryagain",
    port: "5432",
    masterUsername: "ra_owner",
    manageMasterUserPassword: true,
    dbSubnetGroupName: subnets.ref,
    vpcSecurityGroups: [group.securityGroupId],
    dbParameterGroupName: parameters.ref,
    allocatedStorage: String(spec.allocatedStorageGb),
    maxAllocatedStorage: spec.maxAllocatedStorageGb,
    storageType: "gp3",
    storageEncrypted: true,
    publiclyAccessible: false,
    multiAz: spec.multiAz,
    backupRetentionPeriod: spec.backupRetentionDays,
    deletionProtection: spec.deletionProtection,
    copyTagsToSnapshot: true,
    enableCloudwatchLogsExports: ["postgresql"],
    autoMinorVersionUpgrade: true,
  });
  db.applyRemovalPolicy(prod ? RemovalPolicy.SNAPSHOT : RemovalPolicy.DESTROY);
  return {
    host: db.attrEndpointAddress,
    port: 5432,
    name: "retryagain",
    applicationSecretArn:
      c.component === "platform"
        ? undefined
        : credentials(stack, "ApplicationLogin", "ra_app", prod),
    migrationSecretArn: credentials(
      stack,
      "MigrationLogin",
      "ra_migrator",
      prod,
    ),
    platformSecretArn:
      c.component === "platform"
        ? credentials(stack, "PlatformLogin", "ra_platform", prod)
        : undefined,
    ownerSecretArn: db.attrMasterUserSecretSecretArn,
  };
}
