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
import { identity } from "../onprem/identity";
import { dashboard } from "./dashboard";
import { ingress } from "./ingress";
import { consoleAssets } from "./console";
import { Construct } from "constructs";
import { Runtime } from "./config";
import { prefix, props, tag, read, publish } from "./parameters";

export class RuntimeStack extends Stack {
  constructor(scope: Construct, id: string, c: Runtime, assets?: string) {
    super(scope, id, props(c));
    tag(this, c);
    const get = (key: string) => read(this, prefix(c) + "/" + key);
    const runtime = (key: string) => get("runtime/" + key);
    const cluster = new ecs.CfnCluster(this, "Cluster", { clusterName: id });
    new CfnOutput(this, "ClusterName", { value: cluster.ref });
    const subnets = Fn.split(",", get("network/TaskSubnetIds"));
    const group = (worker: boolean) => [
      get("network/" + (worker ? "Worker" : "Service") + "SecurityGroupId"),
      ...(c.component === "tenant"
        ? [get("network/DatabaseClientGroupId")]
        : []),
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
    const add = (
      name: string,
      task: NonNullable<Runtime["migration"]>,
      service?: Runtime["services"][string],
    ) => {
      const worker = name === "Scheduler" || name === "Executor";
      const login = runtime(
        name === "Migrator"
          ? "MigrationSecretArn"
          : name === "Platform"
            ? "PlatformSecretArn"
            : "ApplicationSecretArn",
      );
      const env: Record<string, string> = { POSTGRES_URL: dbUrl };
      const secrets: Record<string, string> = {
        POSTGRES_USER: login + ":username::",
        POSTGRES_PASSWORD: login + ":password::",
      };
      if (c.component !== "onprem" && name !== "Migrator")
        env.RETRYAGAIN_TENANT_DOMAIN = c.dns!.domainName;
      const port = (
        { Receiver: 8080, Management: 8081, Platform: 8083 } as Record<
          string,
          number
        >
      )[name];
      if (port)
        Object.assign(env, {
          RETRYAGAIN_AUTH_ISSUER: auth.issuer,
          RETRYAGAIN_AUTH_AUDIENCE: auth.audience,
          RETRYAGAIN_AUTH_JWKS: auth.jwks,
        });
      if ((name === "Platform" || name === "Management") && auth.cognito) {
        env.RETRYAGAIN_COGNITO_ISSUER = auth.cognito.issuer;
        env.RETRYAGAIN_COGNITO_DOMAIN = auth.cognito.domain;
        env.RETRYAGAIN_COGNITO_CLIENT_ID = clientId!;
      }
      if (name === "Receiver" && auth.sender)
        env.RETRYAGAIN_COGNITO_SENDER_SERVICE = auth.sender;
      if (worker) {
        env.KAFKA_BOOTSTRAP_SERVERS = runtime("KafkaBootstrapServers");
        env.KAFKA_EXECUTION_TOPIC = runtime("KafkaTopic");
        const auth = runtime(
          name === "Scheduler"
            ? "KafkaProducerSecretArn"
            : "KafkaConsumerSecretArn",
        );
        env.KAFKA_SECURITY_PROTOCOL = "SASL_SSL";
        secrets.KAFKA_CA_BASE64 = auth + ":ca::";
        secrets.KAFKA_USERNAME = auth + ":username::";
        secrets.KAFKA_PASSWORD = auth + ":password::";
      }
      const logGroupName = runtime(name + "LogGroupName");
      new logs.LogRetention(this, name + "Retention", {
        logGroupName,
        retention: c.logging.retentionDays,
        removalPolicy: RemovalPolicy.RETAIN,
      });
      const ui =
        c.console.enabled &&
        name === (c.component === "platform" ? "Platform" : "Management")
          ? consoleAssets(this, c, runtime(name + "TaskRoleArn"), assets)
          : undefined;
      const definition = new ecs.CfnTaskDefinition(this, name + "Task", {
        family: id + "-" + name,
        requiresCompatibilities: ["FARGATE"],
        networkMode: "awsvpc",
        cpu: String(task.cpu),
        memory: String(task.memoryMb),
        executionRoleArn: runtime(name + "ExecutionRoleArn"),
        taskRoleArn: runtime(name + "TaskRoleArn"),
        volumes: ui ? [{ name: "assets" }] : undefined,
        containerDefinitions: [
          {
            name,
            image: runtime(name + "RepositoryUri") + ":" + task.imageTag,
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
        new CfnOutput(this, "MigrationSecurityGroup", {
          value: group(false)[0],
        });
        new CfnOutput(this, "MigrationSubnets", {
          value: get("network/TaskSubnetIds"),
        });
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
        desiredCount: c.startServices ? service.desiredCount : 0,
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
      services[name] = resource.attrName;
      new CfnOutput(this, name + "ServiceName", { value: resource.attrName });
      routes.forEach((r) => r.attach(resource));
      ui?.attach(resource);
      if (c.startServices) {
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
          policyName: name + "Cpu",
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
    if (c.migration) add("Migrator", c.migration);
    for (const [key, s] of Object.entries(c.services))
      if (s.enabled) add(key[0].toUpperCase() + key.slice(1), s, s);
    publish(this, c, "routing/Hostname", edge.hostname);
    dashboard(this, cluster.ref, services, edge);
  }
}
