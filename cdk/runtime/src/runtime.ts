import { migrations } from "./migrations";
import { archive } from "./archive";
import { resourcePrefix } from "../../common/names";
import {
  Stack,
  Fn,
  CfnOutput,
  RemovalPolicy,
  aws_ecs as ecs,
  aws_cognito as cognito,
  aws_applicationautoscaling as scaling,
  aws_logs as logs,
} from "aws-cdk-lib";
import { identity } from "./identity";
import { dashboard } from "./dashboard";
import { ingress } from "./ingress";
import { consoleAssets } from "./console";
import { Construct } from "constructs";
import { Runtime } from "../../common/config";
import { prefix, props, tag, read, publish } from "../../common/parameters";

export class RuntimeStack extends Stack {
  constructor(scope: Construct, id: string, c: Runtime, assets?: string) {
    super(scope, id, props(c));
    tag(this, c);
    const get = (key: string) => read(this, prefix(c) + "/" + key);
    const runtime = (key: string) => get("runtime/" + key);
    const cluster = new ecs.CfnCluster(this, "Cluster", {
      clusterName: resourcePrefix(c.pod, "runtime") + "-cluster",
    });
    new CfnOutput(this, "ClusterName", { value: cluster.ref });
    const subnets = Fn.split(",", get("network/TaskSubnetIds"));
    const group = (worker: boolean) => [
      get("network/" + (worker ? "Worker" : "Service") + "SecurityGroupId"),
    ];
    const auth = identity(this, c);
    const login = auth.cognito;
    const edge = ingress(this, c, get, login?.domain);
    const consoleUrl = "https://" + edge.hostname + "/";
    const clientId = login?.createClient
      ? new cognito.CfnUserPoolClient(this, "ConsoleClient", {
          userPoolId: login.issuer.split("/").pop()!,
          clientName: id + "-console",
          generateSecret: false,
          allowedOAuthFlowsUserPoolClient: true,
          allowedOAuthFlows: ["code"],
          allowedOAuthScopes: ["openid"],
          supportedIdentityProviders: ["COGNITO"],
          callbackUrLs: [consoleUrl],
          logoutUrLs: [consoleUrl],
          preventUserExistenceErrors: "ENABLED",
          enableTokenRevocation: true,
        }).ref
      : login?.clientId;
    const services: Record<string, string> = {};
    const dbUrl =
      "jdbc:postgresql://" +
      get("postgres/PostgresHost") +
      ":" +
      get("postgres/PostgresPort") +
      "/" +
      get("postgres/PostgresDatabase") +
      "?sslmode=verify-full&sslrootcert=/opt/docker/conf/postgres-ca.pem";
    const jobs: ecs.CfnTaskDefinition[] = [];
    const passRoles: string[] = [];
    let gate: ReturnType<typeof migrations>;
    let controller: ReturnType<typeof archive>;
    const add = (
      name: string,
      task: NonNullable<Runtime["migration"]>,
      service?: Runtime["services"][string],
    ) => {
      const extra = name === "KafkaReceiver" || name === "BulkRetryWorker";
      const worker = name === "Scheduler" || name === "Executor" || extra;
      const publish = name === "Receiver" && !!c.ingressService;
      const setup = name === "DatabaseSetup";
      const workload = setup ? "Migrator" : name;
      const login = runtime(
        setup
          ? "DatabaseOwnerSecretArn"
          : name === "Migrator"
            ? "MigrationSecretArn"
            : "ApplicationSecretArn",
      );
      const env: Record<string, string> = { POSTGRES_URL: dbUrl };
      const secrets: Record<string, string> = {
        POSTGRES_USER: login + ":username::",
        POSTGRES_PASSWORD: login + ":password::",
      };
      if (setup) {
        env.BOOTSTRAP_DATABASE = "true";
        secrets.APP_PASSWORD = runtime("ApplicationSecretArn") + ":password::";
        secrets.MIGRATION_PASSWORD =
          runtime("MigrationSecretArn") + ":password::";
      }
      if (name === "Migrator" && c.managedDatabase)
        env.APPLY_APP_GRANTS = "true";
      if (name === "Management") Object.assign(env, controller.env);
      const port = (
        { Receiver: 8080, Management: 8081 } as Record<string, number>
      )[name];
      if (port)
        Object.assign(env, {
          RETRYAGAIN_AUTH_ISSUER: auth.issuer,
          RETRYAGAIN_AUTH_AUDIENCE: auth.audience,
          RETRYAGAIN_AUTH_JWKS: auth.jwks,
        });
      if (name === "Management" && auth.cognito) {
        env.RETRYAGAIN_COGNITO_ISSUER = auth.cognito.issuer;
        env.RETRYAGAIN_COGNITO_DOMAIN = auth.cognito.domain;
        env.RETRYAGAIN_COGNITO_CLIENT_ID = clientId!;
      }
      if (name === "Receiver" && auth.sender)
        env.RETRYAGAIN_COGNITO_SENDER_SERVICE = auth.sender;
      if (worker || publish) {
        if (extra || publish) env.KAFKA_INGRESS_SERVICE = c.ingressService!;
        if (publish) env.KAFKA_INGRESS_ENABLED = "true";
        env.KAFKA_BOOTSTRAP_SERVERS = runtime("KafkaBootstrapServers");
        env.KAFKA_EXECUTION_TOPIC = runtime("KafkaTopic");
        const auth = runtime(
          extra || publish
            ? name + "KafkaSecretArn"
            : name === "Scheduler"
              ? "KafkaProducerSecretArn"
              : "KafkaConsumerSecretArn",
        );
        env.KAFKA_SECURITY_PROTOCOL = "SASL_SSL";
        secrets.KAFKA_CA_BASE64 = auth + ":ca::";
        secrets.KAFKA_USERNAME = auth + ":username::";
        secrets.KAFKA_PASSWORD = auth + ":password::";
      }
      const logGroupName = runtime(workload + "LogGroupName");
      if (!setup)
        new logs.LogRetention(this, name + "Retention", {
          logGroupName,
          retention: c.logging.retentionDays,
          removalPolicy: RemovalPolicy.RETAIN,
        });
      const ui =
        c.console.enabled && name === "Management"
          ? consoleAssets(this, c, runtime(workload + "TaskRoleArn"), assets)
          : undefined;
      const definition = new ecs.CfnTaskDefinition(this, name + "Task", {
        family: resourcePrefix(c.pod, "runtime") + "-" + name.toLowerCase(),
        requiresCompatibilities: ["FARGATE"],
        networkMode: "awsvpc",
        cpu: String(task.cpu),
        memory: String(task.memoryMb),
        executionRoleArn: runtime(name + "ExecutionRoleArn"),
        taskRoleArn: runtime(workload + "TaskRoleArn"),
        volumes: ui ? [{ name: "assets" }] : undefined,
        containerDefinitions: [
          {
            name,
            image: runtime(workload + "RepositoryUri") + ":" + c.version,
            essential: true,
            portMappings: port ? [{ containerPort: port }] : undefined,
            environment: Object.entries(env).map(([name, value]) => ({
              name,
              value,
            })),
            secrets: Object.entries(secrets).map(([name, valueFrom]) => ({
              name,
              valueFrom,
            })),
            logConfiguration: {
              logDriver: "awslogs",
              options: {
                "awslogs-region": this.region,
                "awslogs-group": logGroupName,
                "awslogs-stream-prefix": name,
              },
            },
          },
          ...(ui?.containers ?? []).map((container) => ({
            ...container,
            logConfiguration: {
              logDriver: "awslogs",
              options: {
                "awslogs-region": this.region,
                "awslogs-group": logGroupName,
                "awslogs-stream-prefix": name,
              },
            },
          })),
        ],
      });
      new CfnOutput(this, name + "TaskDefinition", { value: definition.ref });
      if (!service) {
        jobs.push(definition);
        passRoles.push(definition.executionRoleArn!, definition.taskRoleArn!);
        return;
      }
      const routes = port ? [edge.bind(name, port)] : [];
      if (ui) routes.push(edge.bind("Console", 80));
      const resource = new ecs.CfnService(this, name + "Service", {
        cluster: cluster.ref,
        launchType: "FARGATE",
        loadBalancers: routes.length ? routes.map((r) => r.binding) : undefined,
        healthCheckGracePeriodSeconds: port ? 90 : undefined,
        taskDefinition: definition.ref,
        desiredCount: service.desiredCount,
        deploymentConfiguration: {
          deploymentCircuitBreaker: { enable: true, rollback: true },
        },
        networkConfiguration: {
          awsvpcConfiguration: {
            assignPublicIp: "DISABLED",
            subnets,
            securityGroups: group(worker),
          },
        },
      });
      resource.node.addDependency(gate);
      if (name === "Management") resource.node.addDependency(controller.policy);
      services[name] = resource.attrName;
      new CfnOutput(this, name + "ServiceName", { value: resource.attrName });
      routes.forEach((r) => r.attach(resource));
      ui?.attach(resource);
      {
        const target = new scaling.CfnScalableTarget(this, name + "Scale", {
          resourceId: "service/" + cluster.ref + "/" + resource.attrName,
          serviceNamespace: "ecs",
          scalableDimension: "ecs:service:DesiredCount",
          minCapacity: service.minCount,
          maxCapacity: service.maxCount,
          roleArn:
            "arn:" +
            this.partition +
            ":iam::" +
            this.account +
            ":role/aws-service-role/ecs.application-autoscaling.amazonaws.com/AWSServiceRoleForApplicationAutoScaling_ECSService",
        });
        new scaling.CfnScalingPolicy(this, name + "Cpu", {
          policyName: resourcePrefix(c.pod, "runtime") + "-" + name + "Cpu",
          policyType: "TargetTrackingScaling",
          scalingTargetId: target.ref,
          targetTrackingScalingPolicyConfiguration: {
            targetValue: 65,
            predefinedMetricSpecification: {
              predefinedMetricType: "ECSServiceAverageCPUUtilization",
            },
          },
        });
      }
    };
    if (c.managedDatabase) add("DatabaseSetup", c.migration!);
    add("Migrator", c.migration!);
    gate = migrations(
      this,
      cluster,
      jobs,
      passRoles,
      get("network/TaskSubnetIds"),
      group(false)[0],
    );
    controller = archive(this, c, runtime, dbUrl, subnets, group(false), gate);
    for (const [key, s] of Object.entries(c.services))
      if (s.enabled) add(key[0].toUpperCase() + key.slice(1), s, s);
    publish(this, c, "routing/Hostname", edge.hostname);
    dashboard(this, c.pod, cluster.ref, services, edge);
  }
}
