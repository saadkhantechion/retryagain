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
import { Settings } from "../../common/config";
import { network } from "./network";
import { postgres } from "./postgres";
import { kafka } from "./kafka";

import { read, publish, props, tag } from "../../common/parameters";
export class FoundationStack extends Stack {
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
    const protectData = c.protectData;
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
    out("network", "ServiceSecurityGroupId", n.services.securityGroupId);
    if (n.workers)
      out("network", "WorkerSecurityGroupId", n.workers.securityGroupId);
    out("postgres", "PostgresHost", db.host);
    out("postgres", "PostgresDatabase", db.name);
    out("postgres", "PostgresPort", String(db.port));
    if (db.applicationSecretArn)
      runtime("ApplicationSecretArn", db.applicationSecretArn);
    if (db.migrationSecretArn)
      runtime("MigrationSecretArn", db.migrationSecretArn);
    if (db.ownerSecretArn) runtime("DatabaseOwnerSecretArn", db.ownerSecretArn);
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
    const logins: Record<string, string> =
      queue && "workerLogins" in queue ? (queue.workerLogins ?? {}) : {};
    for (const [key, arn] of Object.entries(logins))
      runtime(key + "KafkaSecretArn", arn);
    const removal = protectData ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY;
    const components = [
      "Migrator",
      "Receiver",
      "Management",
      "Archive",
      "Scheduler",
      "Executor",
      ...Object.keys(logins).filter((k) => k !== "Receiver"),
    ];
    const createRepository = (name: string) => {
      const repository = new ecr.Repository(this, name + "Images", {
        imageScanOnPush: true,
        imageTagMutability: ecr.TagMutability.IMMUTABLE,
        removalPolicy: removal,
        emptyOnDelete: !protectData,
      });
      runtime(name + "RepositoryUri", repository.repositoryUri);
      return repository;
    };
    const consoleRepository = createRepository("Console");
    for (const name of components) {
      const repository = createRepository(name);
      const group = new logs.LogGroup(this, name + "Logs", {
        retention: protectData
          ? logs.RetentionDays.THREE_MONTHS
          : logs.RetentionDays.ONE_WEEK,
        removalPolicy: removal,
      });
      runtime(name + "LogGroupName", group.logGroupName);
      if (name === "Archive") {
        const role = new iam.Role(this, "ArchiveExecution", {
          assumedBy: new iam.ServicePrincipal("lambda.amazonaws.com"),
        });
        role.addToPolicy(
          new iam.PolicyStatement({
            actions: [
              "ec2:CreateNetworkInterface",
              "ec2:DescribeNetworkInterfaces",
              "ec2:DescribeSubnets",
              "ec2:DeleteNetworkInterface",
              "ec2:AssignPrivateIpAddresses",
              "ec2:UnassignPrivateIpAddresses",
            ],
            resources: ["*"],
          }),
        );
        group.grantWrite(role);
        runtime("ArchiveExecutionRoleArn", role.roleArn);
        continue;
      }
      const tasks = new iam.ServicePrincipal("ecs-tasks.amazonaws.com");
      const execution = new iam.Role(this, name + "Execution", {
        assumedBy: tasks,
      });
      const task = new iam.Role(this, name + "Task", { assumedBy: tasks });
      repository.grantPull(execution);
      if (name === "Management") consoleRepository.grantPull(execution);
      execution.addToPolicy(
        new iam.PolicyStatement({
          actions: ["logs:CreateLogStream", "logs:PutLogEvents"],
          resources: [group.logGroupArn],
        }),
      );
      const secrets: string[] = [
        name === "Migrator" ? db.migrationSecretArn! : db.applicationSecretArn!,
      ];
      if (logins[name]) secrets.push(logins[name]);
      if (name === "Scheduler") secrets.push(queue!.producerSecretArn);
      if (name === "Executor") secrets.push(queue!.consumerSecretArn);
      execution.addToPolicy(
        new iam.PolicyStatement({
          actions: ["secretsmanager:GetSecretValue"],
          resources: secrets,
        }),
      );
      if (name === "Migrator" && db.ownerSecretArn) {
        const setup = new iam.Role(this, "DatabaseSetupExecution", {
          assumedBy: tasks,
        });
        repository.grantPull(setup);
        group.grantWrite(setup);
        setup.addToPolicy(
          new iam.PolicyStatement({
            actions: ["secretsmanager:GetSecretValue"],
            resources: [
              db.ownerSecretArn,
              db.applicationSecretArn!,
              db.migrationSecretArn!,
            ],
          }),
        );
        runtime("DatabaseSetupExecutionRoleArn", setup.roleArn);
      }
      runtime(name + "ExecutionRoleArn", execution.roleArn);
      runtime(name + "TaskRoleArn", task.roleArn);
    }
  }
}
