import {
  Stack,
  Fn,
  CfnOutput,
  aws_lambda as lambda,
  aws_iam as iam,
  CustomResource,
} from "aws-cdk-lib";
import { Runtime } from "../../common/config";
import { resourcePrefix } from "../../common/names";

export function archive(
  stack: Stack,
  c: Runtime,
  runtime: (key: string) => string,
  url: string,
  subnets: string[],
  groups: string[],
  gate: CustomResource,
) {
  const prefix = resourcePrefix(c.pod, "runtime");
  const schedule = prefix + "-archive";
  const secret = (key: string) =>
    Fn.join("", [
      "{{resolve:secretsmanager:",
      runtime("ApplicationSecretArn"),
      ":SecretString:",
      key,
      "}}",
    ]);
  const fn = new lambda.CfnFunction(stack, "Archive", {
    packageType: "Image",
    code: { imageUri: runtime("ArchiveRepositoryUri") + ":" + c.version },
    role: runtime("ArchiveExecutionRoleArn"),
    memorySize: c.archive.memoryMb,
    timeout: c.archive.timeoutSeconds,
    loggingConfig: { logGroup: runtime("ArchiveLogGroupName") },
    vpcConfig: { securityGroupIds: groups, subnetIds: subnets },
    environment: {
      variables: {
        POSTGRES_URL: url,
        POSTGRES_USER: secret("username"),
        POSTGRES_PASSWORD: secret("password"),
      },
    },
  });
  fn.node.addDependency(gate);
  new CfnOutput(stack, "ArchiveFunctionArn", { value: fn.attrArn });
  const scheduler = new iam.Role(stack, "ArchiveScheduler", {
    assumedBy: new iam.ServicePrincipal("scheduler.amazonaws.com"),
  });
  scheduler.addToPolicy(
    new iam.PolicyStatement({
      actions: ["lambda:InvokeFunction"],
      resources: [fn.attrArn],
    }),
  );
  const policy = new iam.Policy(stack, "ArchiveControl", {
    statements: [
      new iam.PolicyStatement({
        actions: [
          "scheduler:CreateSchedule",
          "scheduler:GetSchedule",
          "scheduler:UpdateSchedule",
          "scheduler:DeleteSchedule",
        ],
        resources: [
          ...[schedule, schedule + "-purge"].map((name) => stack.formatArn({
            service: "scheduler",
            resource: "schedule",
            resourceName: "default/" + name,
          })),
        ],
      }),
      new iam.PolicyStatement({
        actions: ["iam:PassRole"],
        resources: [scheduler.roleArn],
        conditions: {
          StringEquals: { "iam:PassedToService": "scheduler.amazonaws.com" },
        },
      }),
      new iam.PolicyStatement({
        actions: ["lambda:InvokeFunction"],
        resources: [fn.attrArn],
      }),
    ],
  });
  policy.attachToRole(
    iam.Role.fromRoleArn(
      stack,
      "ManagementRole",
      runtime("ManagementTaskRoleArn"),
    ),
  );
  return {
    policy,
    env: {
      ARCHIVE_EVENTBRIDGE: "true",
      ARCHIVE_SCHEDULE_NAME: schedule,
      ARCHIVE_LAMBDA_ARN: fn.attrArn,
      ARCHIVE_SCHEDULER_ROLE_ARN: scheduler.roleArn,
    },
  };
}
