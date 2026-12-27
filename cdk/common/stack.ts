import {
  CfnOutput,
  Fn,
  Stack,
  RemovalPolicy,
  aws_ecr as ecr,
  aws_iam as iam,
  aws_logs as logs,
} from "aws-cdk-lib";
import { Construct } from "constructs";
import { Settings } from "./config";
import { network } from "./network";
import { postgres } from "./postgres";
import { kafka } from "./kafka";

import { read, publish, props, tag } from "./parameters";
export class PrerequisiteStack extends Stack {
  // Resolve AZs in CloudFormation, even for account-bound stacks synthesized offline.
  private readonly placement: Settings["network"];
  override get availabilityZones(): string[] {
    const spec = this.placement;
    if (spec.mode === "existing") return spec.zones.map((z) => z.az);
    return Array.from({ length: spec.availabilityZones }, (_, i) =>
      Fn.select(i, Fn.getAzs()),
    );
  }
  constructor(scope: Construct, id: string, c: Settings) {
    super(scope, id, props(c));
    this.placement = c.network;
    tag(this, c);
    const prod = c.environment === "prod";
    const out = (group: string, key: string, value: string) => {
      new CfnOutput(this, key, { value });
      publish(this, c, group + "/" + key, value);
    };
    const runtime = (key: string, value: string) => out("runtime", key, value);
    const n = network(this, c);
    const db: {
      host: string;
      port: string | number;
      name: string;
      applicationSecretArn?: string;
      migrationSecretArn?: string;
      platformSecretArn?: string;
      ownerSecretArn?: string;
    } = postgres(this, c, n);
    const queue = c.kafka ? kafka(this, c, n) : undefined;
    runtime("ContractVersion", "1");
    out("network", "VpcId", n.vpc.vpcId);
    out(
      "network",
      "TaskSubnetIds",
      n.vpc.privateSubnets.map((s) => s.subnetId).join(","),
    );
    if (c.network.mode === "create")
      out(
        "network",
        "PublicSubnetIds",
        n.vpc.publicSubnets.map((s) => s.subnetId).join(","),
      );
    if (c.network.mode === "shared" && c.network.sharePublicSubnets)
      out(
        "network",
        "PublicSubnetIds",
        read(this, c.network.parameterPrefix + "/PublicSubnetIds"),
      );
    if (c.component !== "onprem") {
      out(
        "network",
        "Zones",
        n.vpc.privateSubnets.map((s) => s.availabilityZone).join(","),
      );
      out(
        "network",
        "PrivateRouteTables",
        n.vpc.privateSubnets.map((s) => s.routeTable.routeTableId).join(","),
      );
    }
    if (n.dbClient) out("network", "DatabaseClientGroupId", n.dbClient);
    out("network", "ServiceSecurityGroupId", n.services.securityGroupId);
    if (n.workers)
      out("network", "WorkerSecurityGroupId", n.workers.securityGroupId);
    out("postgres", "PostgresHost", db.host);
    out("postgres", "PostgresDatabase", db.name);
    out("postgres", "PostgresPort", String(db.port));
    if (db.applicationSecretArn)
      runtime("ApplicationSecretArn", db.applicationSecretArn);
    if (db.platformSecretArn)
      runtime("PlatformSecretArn", db.platformSecretArn);
    if (db.migrationSecretArn)
      runtime("MigrationSecretArn", db.migrationSecretArn);
    if (db.ownerSecretArn)
      new CfnOutput(this, "DatabaseOwnerSecretArn", {
        value: db.ownerSecretArn,
      });
    if (queue) {
      runtime(
        "KafkaBootstrapServers",
        queue.brokers.map((b) => b.host + ":" + b.port).join(","),
      );
      runtime("KafkaProducerSecretArn", queue.producerSecretArn);
      runtime("KafkaConsumerSecretArn", queue.consumerSecretArn);
      runtime("KafkaTopic", "retryagain.execution.v1");
      if (c.kafka?.mode === "create") {
        const { partitions, replicationFactor, retentionHours } = c.kafka;
        publish(
          this,
          c,
          "kafka/TopicSettings",
          JSON.stringify({ partitions, replicationFactor, retentionHours }),
        );
      }
    }
    const removal = prod ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY;
    const components =
      c.component === "platform"
        ? ["Migrator", "Platform"]
        : [
            ...(c.component === "onprem" ? ["Migrator"] : []),
            "Receiver",
            "Management",
            "Scheduler",
            "Executor",
          ];
    for (const name of components) {
      const repository = new ecr.Repository(this, name + "Images", {
        imageScanOnPush: true,
        imageTagMutability: ecr.TagMutability.IMMUTABLE,
        removalPolicy: removal,
        emptyOnDelete: !prod,
      });
      const group = new logs.LogGroup(this, name + "Logs", {
        retention: prod
          ? logs.RetentionDays.THREE_MONTHS
          : logs.RetentionDays.ONE_WEEK,
        removalPolicy: removal,
      });
      const tasks = new iam.ServicePrincipal("ecs-tasks.amazonaws.com");
      const execution = new iam.Role(this, name + "Execution", {
        assumedBy: tasks,
      });
      const task = new iam.Role(this, name + "Task", { assumedBy: tasks });
      repository.grantPull(execution);
      execution.addToPolicy(
        new iam.PolicyStatement({
          actions: ["logs:CreateLogStream", "logs:PutLogEvents"],
          resources: [group.logGroupArn],
        }),
      );
      const secrets: string[] = [
        name === "Migrator"
          ? db.migrationSecretArn!
          : name === "Platform"
            ? db.platformSecretArn!
            : db.applicationSecretArn!,
      ];
      if (name === "Scheduler") secrets.push(queue!.producerSecretArn);
      if (name === "Executor") secrets.push(queue!.consumerSecretArn);
      execution.addToPolicy(
        new iam.PolicyStatement({
          actions: ["secretsmanager:GetSecretValue"],
          resources: secrets,
        }),
      );
      runtime(name + "RepositoryUri", repository.repositoryUri);
      runtime(name + "LogGroupName", group.logGroupName);
      runtime(name + "ExecutionRoleArn", execution.roleArn);
      runtime(name + "TaskRoleArn", task.roleArn);
    }
  }
}
