import { readFileSync } from "node:fs";
const fixtures = {
  existing: {
    network: {
      mode: "existing",
      vpcId: "vpc-11111111",
      zones: [
        {
          az: "us-east-1a",
          privateSubnet: "subnet-10000000",
          isolatedSubnet: "subnet-20000000",
          privateRouteTable: "rtb-10000000",
          isolatedRouteTable: "rtb-20000000",
        },
        {
          az: "us-east-1b",
          privateSubnet: "subnet-10000001",
          isolatedSubnet: "subnet-20000001",
          privateRouteTable: "rtb-10000001",
          isolatedRouteTable: "rtb-20000001",
        },
        {
          az: "us-east-1c",
          privateSubnet: "subnet-10000002",
          isolatedSubnet: "subnet-20000002",
          privateRouteTable: "rtb-10000002",
          isolatedRouteTable: "rtb-20000002",
        },
      ],
    },
    postgres: {
      mode: "existing",
      host: "postgres.customer.internal",
      name: "retryagain",
      applicationSecretArn:
        "arn:aws:secretsmanager:us-east-1:111122223333:secret:db-app-Ab1234",
      migrationSecretArn:
        "arn:aws:secretsmanager:us-east-1:111122223333:secret:db-migration-Ab1234",
    },
    kafka: {
      mode: "existing",
      brokers: [
        { host: "broker1.customer.internal", port: 9094 },
        { host: "broker2.customer.internal", port: 9094 },
        { host: "broker3.customer.internal", port: 9094 },
      ],
      producerSecretArn:
        "arn:aws:secretsmanager:us-east-1:111122223333:secret:kafka-scheduler-Ab1234",
      consumerSecretArn:
        "arn:aws:secretsmanager:us-east-1:111122223333:secret:kafka-executor-Ab1234",
    },
  },
  resilient: {
    network: {
      mode: "create",
      cidr: "10.42.0.0/16",
      availabilityZones: 3,
      natGateways: 3,
    },
    postgres: {
      mode: "create",
      engineVersion: "16",
      instanceType: "db.t4g.medium",
      allocatedStorageGb: 100,
      maxAllocatedStorageGb: 500,
      multiAz: true,
      backupRetentionDays: 14,
      deletionProtection: true,
    },
    kafka: {
      mode: "create",
      provider: "ec2",
      instanceType: "m6i.large",
      brokerCount: 3,
      storageGb: 200,
      storageType: "gp3",
      replicationFactor: 3,
      partitions: 6,
      retentionHours: 168,
    },
  },
  pilot: {
    auth: {
      issuer: "https://issuer.example.com",
      audience: "retryagain",
      jwks: "https://issuer.example.com/keys",
    },
    migration: { cpu: 512, memoryMb: 1024 },

    ingress: {
      mode: "cloudfront",
      allowedCidrs: ["192.0.2.10/32"],
      enableWaf: true,
    },
  },
  alb: {
    dns: { domainName: "dev.retryagain.example.com", wildcard: false },
    ingress: {
      mode: "internal-alb",
      allowedCidrs: ["10.42.0.0/16"],
      hostedZoneId: "ZEXAMPLE000001",
      certificateArn:
        "arn:aws:acm:us-east-1:111122223333:certificate/00000000-0000-0000-0000-000000000001",
    },
    auth: {
      issuer: "https://issuer.example.com",
      audience: "retryagain",
      jwks: "https://issuer.example.com/keys",
    },
  },
};

export const existing = fixtures.existing;
export function config(layer: string, stage = "small") {
  const file = JSON.parse(readFileSync("config.json", "utf8"));
  const ha = stage === "resilient";
  return structuredClone({
    ...file.shared,
    pod: stage,
    ...(layer === "foundation"
      ? {}
      : { version: "20261230_1430_a1b2c3d", managedDatabase: true }),
    protectData: ha,
    highAvailability: ha,
    aws: { ...file.shared.aws, accountId: "111122223333" },
    ...(layer === "foundation"
      ? ha
        ? fixtures.resilient
        : file.foundation
      : layer === "pilot"
        ? { ...file.runtime, ...fixtures.pilot }
        : { ...file.runtime, ...fixtures.alb }),
  });
}
