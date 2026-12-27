import { z } from "zod";
import { readFileSync } from "node:fs";

const secret = z
  .string()
  .regex(
    /^arn:aws(?:-us-gov|-cn)?:secretsmanager:[a-z0-9-]+:\d{12}:secret:[a-zA-Z0-9/_+=.@-]+-[A-Za-z0-9]{6}$/,
  );
const host = z
  .string()
  .max(253)
  .regex(
    /^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?)*$/,
  );
const subnet = z.string().regex(/^subnet-(?:[a-f0-9]{8}|[a-f0-9]{17})$/);
const routeTable = z.string().regex(/^rtb-(?:[a-f0-9]{8}|[a-f0-9]{17})$/);
const network = z.strictObject({
  mode: z.literal("existing"),
  vpcId: z.string().regex(/^vpc-(?:[a-f0-9]{8}|[a-f0-9]{17})$/),
  zones: z
    .array(
      z.strictObject({
        az: z.string().regex(/^[a-z]{2}(-[a-z]+)+-\d[a-z]$/),
        privateSubnet: subnet,
        privateRouteTable: routeTable,
        isolatedRouteTable: routeTable,
        isolatedSubnet: subnet,
      }),
    )
    .min(2),
});
const database = z.strictObject({
  mode: z.literal("existing"),
  host,
  port: z.number().int().min(1).max(65535).default(5432),
  name: z.string().regex(/^[a-zA-Z][a-zA-Z0-9_]{0,62}$/),
  applicationSecretArn: secret.optional(),
  migrationSecretArn: secret,
  platformSecretArn: secret.optional(),
});
const kafka = z.strictObject({
  mode: z.literal("existing"),
  brokers: z
    .array(z.strictObject({ host, port: z.number().int().min(1).max(65535) }))
    .min(1),
  producerSecretArn: secret,
  consumerSecretArn: secret,
});
const count = z.number().int().positive();
const shared = z.strictObject({
  mode: z.literal("shared"),
  parameterPrefix: z.string(),
});
const newNetwork = z.strictObject({
  mode: z.literal("create"),
  cidr: z
    .string()
    .regex(
      /^10\.(?:25[0-5]|2[0-4]\d|1?\d?\d)\.0\.0\/16$|^172\.(?:1[6-9]|2\d|3[01])\.0\.0\/16$|^192\.168\.0\.0\/16$/,
    ),
  availabilityZones: count.min(2).max(6),
  natGateways: count,
});
const newDatabase = z.strictObject({
  mode: z.literal("create"),
  engineVersion: z.literal("16"),
  instanceType: z.string().regex(/^db\.[a-z0-9]+\.[a-z0-9]+$/),
  allocatedStorageGb: count.min(20).max(65536),
  maxAllocatedStorageGb: count.max(65536),
  multiAz: z.boolean(),
  backupRetentionDays: count.max(35),
  deletionProtection: z.boolean(),
});
const newKafka = z.strictObject({
  mode: z.literal("create"),
  provider: z.literal("ec2"),
  instanceType: z
    .string()
    .regex(/^(?:t3a?|m[567]i?|c[567]i?|r[567]i?)\.[a-z0-9]+$/),
  brokerCount: count,
  storageGb: count.max(16384),
  storageType: z.literal("gp3"),
  replicationFactor: count,
  partitions: count,
  retentionHours: count,
});
const base = z
  .strictObject({
    application: z.literal("retryagain"),
    environment: z.enum(["dev", "prod"]),
    deploymentType: z.enum(["saas", "onprem"]),
    component: z.enum(["tenant", "platform", "onprem"]),
    aws: z.strictObject({
      bootstrapQualifier: z
        .string()
        .regex(/^[a-z0-9]{9}$/)
        .optional(),
      accountName: z.string().trim().min(1).max(100),
      accountId: z.string().regex(/^\d{12}$/),
      region: z.string().regex(/^[a-z]{2}(-[a-z]+)+-\d$/),
    }),
    tags: z
      .record(
        z.string().regex(/^(?!aws:)[A-Za-z0-9_.-]{1,128}$/i),
        z.string().max(256),
      )
      .default({}),
  })
  .refine(
    (c) => (c.component === "onprem") === (c.deploymentType === "onprem"),
    "Deployment and component disagree",
  );
const prereq = base
  .safeExtend({
    network: z.discriminatedUnion("mode", [
      network,
      newNetwork,
      shared.extend({
        availabilityZones: count.min(2).max(6),
        sharePublicSubnets: z.boolean().default(true),
      }),
    ]),
    postgres: z.discriminatedUnion("mode", [
      database,
      newDatabase,
      shared.extend({ applicationSecretArn: secret.optional() }),
    ]),
    kafka: z.discriminatedUnion("mode", [kafka, newKafka]).optional(),
  })
  .superRefine((c, ctx) => {
    const fail = (message: string) => ctx.addIssue({ code: "custom", message });
    const prod = c.environment === "prod",
      tenant = c.component === "tenant",
      platform = c.component === "platform";
    const n = c.network,
      d = c.postgres,
      k = c.kafka;
    if (tenant !== (n.mode === "shared") || tenant !== (d.mode === "shared"))
      fail("Only SaaS tenant must use shared networking and PostgreSQL");
    for (const [key, resource] of [
      ["network", n],
      ["postgres", d],
    ] as const) {
      if (
        resource.mode === "shared" &&
        resource.parameterPrefix !==
          "/retryagain/" + c.environment + "/platform/" + key
      )
        fail("Wrong platform namespace");
    }
    if (platform === !!k) fail("Kafka belongs to tenant and OnPrem only");
    const zones = n.mode === "existing" ? n.zones.length : n.availabilityZones;
    if (prod && zones < 3) fail("Production needs three zones");
    if (
      n.mode === "create" &&
      (n.natGateways > zones || (prod && n.natGateways !== zones))
    )
      fail("Invalid NAT coverage");
    if (
      n.mode === "existing" &&
      (new Set(n.zones.map((z) => z.az)).size !== zones ||
        new Set(n.zones.flatMap((z) => [z.privateSubnet, z.isolatedSubnet]))
          .size !==
          2 * zones ||
        n.zones.some((z) => z.az.slice(0, -1) !== c.aws.region))
    )
      fail("Use distinct zones and subnets in the target region");
    if (d.mode === "create") {
      if (d.maxAllocatedStorageGb < Math.ceil(d.allocatedStorageGb * 1.1))
        fail("Allow at least 10% storage growth");
      if (
        prod &&
        (!d.multiAz || !d.deletionProtection || d.backupRetentionDays < 7)
      )
        fail(
          "Production needs Multi-AZ, deletion protection and at least seven backup days",
        );
    }
    if (
      k?.mode === "create" &&
      (k.replicationFactor > k.brokerCount ||
        k.brokerCount > zones ||
        ![1, 3, 5].includes(k.brokerCount) ||
        (prod && k.replicationFactor < 3))
    )
      fail("Use one broker per zone and a feasible replication factor");
    if (
      k?.mode === "existing" &&
      prod &&
      new Set(k.brokers.map((b) => b.host.toLowerCase())).size < 3
    )
      fail("Supply three production broker hosts");
    if (
      d.mode === "existing" &&
      (platform !== !!d.platformSecretArn ||
        platform === !!d.applicationSecretArn)
    )
      fail("Only the SaaS platform requires platformSecretArn");
    const refs = [
      ...(d.mode === "existing"
        ? [d.migrationSecretArn, d.applicationSecretArn, d.platformSecretArn]
        : d.mode === "shared"
          ? [d.applicationSecretArn]
          : []),
      ...(k?.mode === "existing"
        ? [k.consumerSecretArn, k.producerSecretArn]
        : []),
    ].filter((a): a is string => !!a);
    if (
      new Set(refs).size !== refs.length ||
      refs.some(
        (a) =>
          a.split(":")[3] !== c.aws.region ||
          a.split(":")[4] !== c.aws.accountId,
      )
    )
      fail("Use distinct secret ARNs in the target account and region");
  });
const sizes: Record<number, [number, number, number]> = {
  256: [512, 2048, 512],
  512: [1024, 4096, 1024],
  1024: [2048, 8192, 1024],
  2048: [4096, 16384, 1024],
  4096: [8192, 30720, 1024],
  8192: [16384, 61440, 4096],
  16384: [32768, 122880, 8192],
};
const task = z
  .strictObject({
    cpu: count,
    memoryMb: count,
    imageTag: z.string().regex(/^[\w][\w.-]{0,127}$/),
  })
  .refine(({ cpu, memoryMb: m }) => {
    const bounds = sizes[cpu];
    return (
      !!bounds &&
      m >= bounds[0] &&
      m <= bounds[1] &&
      m % bounds[2] === 0 &&
      !(cpu === 256 && m === 1536)
    );
  }, "Unsupported Fargate CPU/memory pair");
const service = task
  .safeExtend({
    enabled: z.boolean(),
    desiredCount: count,
    minCount: count,
    maxCount: count,
  })
  .refine(
    (v) => v.minCount <= v.desiredCount && v.desiredCount <= v.maxCount,
    "Invalid service counts",
  );
const https = z
  .url({ protocol: /^https$/ })
  .refine((v) => !new URL(v).username && !new URL(v).password);
const runtime = base
  .safeExtend({
    startServices: z.boolean().default(false),
    compute: z.strictObject({ provider: z.literal("fargate") }),
    services: z.record(z.string(), service),
    migration: task.optional(),
    ingress: z.union([
      z.strictObject({
        mode: z.literal("cloudfront"),
        enableWaf: z.literal(true),
        allowedCidrs: z
          .array(
            z
              .cidrv4()
              .refine(
                (v) => Number(v.split("/")[1]) > 0,
                "WAF requires a nonzero prefix",
              ),
          )
          .min(1)
          .max(20),
      }),
      z
        .strictObject({
          mode: z.enum(["internal-alb", "public-alb"]).optional(),
          scheme: z.enum(["internal", "internet-facing"]).optional(),
          allowedCidrs: z.array(z.cidrv4()).min(1).max(20),
          hostedZoneId: z.string().regex(/^Z[A-Z0-9]+$/),
          certificateArn: z
            .string()
            .regex(
              /^arn:aws:acm:[a-z0-9-]+:\d{12}:certificate\/[0-9a-f-]{36}$/,
            ),
          subnetIds: z
            .array(subnet)
            .min(2)
            .refine((a) => new Set(a).size === a.length)
            .optional(),
        })
        .transform((v, ctx) => {
          const scheme = v.mode
            ? v.mode === "internal-alb"
              ? "internal"
              : "internet-facing"
            : (v.scheme ?? "internal");
          if (v.scheme && v.scheme !== scheme)
            ctx.addIssue({
              code: "custom",
              message: "Conflicting ALB scheme and mode",
            });
          return {
            ...v,
            scheme,
            mode:
              scheme === "internal"
                ? ("internal-alb" as const)
                : ("public-alb" as const),
          };
        }),
    ]),
    console: z.strictObject({ enabled: z.boolean() }),
    dns: z.strictObject({ domainName: host, wildcard: z.boolean() }).optional(),
    logging: z.strictObject({
      retentionDays: count.refine((n) =>
        [
          1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096,
          1827, 2192, 2557, 2922, 3288, 3653,
        ].includes(n),
      ),
    }),
    auth: z.union([
      z.strictObject({
        managedPool: z.strictObject({
          prefix: z
            .string()
            .regex(/^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$/)
            .refine((v) => !/(amazon|aws|cognito)/.test(v)),
          service: z.string().regex(/^[A-Za-z][A-Za-z0-9_-]{0,127}$/),
        }),
      }),
      z.strictObject({
        cognito: z
          .strictObject({
            issuer: z
              .string()
              .regex(
                /^https:\/\/cognito-idp[.][a-z0-9-]+[.]amazonaws[.]com\/[a-z0-9-]+_[a-zA-Z0-9]+$/,
              ),
            domain: z
              .string()
              .regex(/^https:\/\/[a-zA-Z0-9-]+([.][a-zA-Z0-9-]+)+$/),
            clientId: z
              .string()
              .regex(/^[a-zA-Z0-9]+$/)
              .optional(),
            createClient: z.literal(true).optional(),
          })
          .optional(),
        issuer: https,
        audience: z.string().min(1),
        jwks: https,
      }),
    ]),
  })
  .superRefine((c, ctx) => {
    if (
      "managedPool" in c.auth &&
      (c.component !== "onprem" ||
        !c.console.enabled ||
        !c.services.receiver?.enabled)
    )
      ctx.addIssue({
        code: "custom",
        message: "Dedicated pool requires OnPrem console and receiver",
      });
    const login = "managedPool" in c.auth ? undefined : c.auth.cognito;
    if (
      login &&
      (Boolean(login.clientId) === Boolean(login.createClient) ||
        (login.createClient &&
          (c.component !== "onprem" ||
            !c.console.enabled ||
            !login.issuer.startsWith(
              "https://cognito-idp." +
                c.aws.region +
                ".amazonaws.com/" +
                c.aws.region +
                "_",
            ))))
    )
      ctx.addIssue({
        code: "custom",
        message:
          "Supply clientId or select createClient for an OnPrem console with a regional user pool",
      });
    if (c.ingress.mode === "cloudfront") {
      if (c.component !== "onprem" || c.aws.region !== "us-east-1" || c.dns)
        ctx.addIssue({
          code: "custom",
          message: "CloudFront requires OnPrem in us-east-1 without custom DNS",
        });
    } else if (
      !c.dns ||
      !c.ingress.certificateArn.startsWith(
        "arn:aws:acm:" + c.aws.region + ":" + c.aws.accountId + ":certificate/",
      )
    )
      ctx.addIssue({
        code: "custom",
        message: "HTTPS certificate must match target account and region",
      });
    if (
      c.console.enabled &&
      !c.services[c.component === "platform" ? "platform" : "management"]
        ?.enabled
    )
      ctx.addIssue({
        code: "custom",
        message: "Console requires its administration service",
      });
    const valid =
      c.component === "platform"
        ? ["platform"]
        : ["receiver", "management", "scheduler", "executor"];
    if (
      Object.keys(c.services).length !== valid.length ||
      valid.some((name) => !Object.hasOwn(c.services, name))
    )
      ctx.addIssue({ code: "custom", message: "Service ownership mismatch" });
    if (
      !!c.migration !== (c.component !== "tenant") ||
      (c.dns?.wildcard ?? false) !== (c.component === "tenant")
    )
      ctx.addIssue({
        code: "custom",
        message: "Migration or DNS ownership mismatch",
      });
  });
export type Settings = z.infer<typeof prereq>;
export type Runtime = z.infer<typeof runtime>;
export type Component = Settings["component"];
export type Layer = "prerequisite" | "runtime";
export function parse<T extends Layer>(
  component: Component,
  layer: T,
  input: unknown,
): T extends "runtime" ? Runtime : Settings {
  const parsed = (layer === "runtime" ? runtime : prereq).parse(input);
  if (parsed.component !== component)
    throw Error("Wrong configuration for " + component);
  return parsed as T extends "runtime" ? Runtime : Settings;
}
export function loadConfig<T extends Layer>(
  component: Component,
  layer: T,
  path: string,
) {
  return parse(component, layer, JSON.parse(readFileSync(path, "utf8")));
}
