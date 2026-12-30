import {
  Stack,
  FileSystem,
  RemovalPolicy,
  CfnOutput,
  aws_iam as iam,
  aws_logs as logs,
  aws_s3 as s3,
  aws_s3_deployment as deploy,
  aws_ecs as ecs,
} from "aws-cdk-lib";
import { Runtime } from "../../common/config";
import { existsSync } from "node:fs";

export function consoleAssets(
  stack: Stack,
  c: Runtime,
  roleArn: string,
  dir?: string,
) {
  const bucket = new s3.Bucket(stack, "ConsoleAssets", {
    blockPublicAccess: s3.BlockPublicAccess.BLOCK_ALL,
    enforceSSL: true,
    encryption: s3.BucketEncryption.S3_MANAGED,
    removalPolicy: c.protectData ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY,
    autoDeleteObjects: !c.protectData,
  });
  new CfnOutput(stack, "ConsoleBucket", { value: bucket.bucketName });
  if (!dir || !existsSync(dir + "/index.html"))
    throw Error("Missing console build");
  const revision = FileSystem.fingerprint(dir);
  const upload = new deploy.BucketDeployment(stack, "PublishConsole", {
    destinationBucket: bucket,
    logGroup: new logs.LogGroup(stack, "ConsoleUploadLogs", {
      retention: logs.RetentionDays.ONE_WEEK,
      removalPolicy: c.protectData
        ? RemovalPolicy.RETAIN
        : RemovalPolicy.DESTROY,
    }),
    destinationKeyPrefix: revision,
    sources: [deploy.Source.asset(dir)],
    retainOnDelete: true,
  });
  const role = iam.Role.fromRoleArn(stack, "ConsoleReader", roleArn);
  const grant = bucket.grantRead(role);
  const mount = {
    sourceVolume: "assets",
    containerPath: "/usr/share/nginx/html",
  };
  const containers: ecs.CfnTaskDefinition.ContainerDefinitionProperty[] = [
    {
      name: "Download",
      image:
        "public.ecr.aws/aws-cli/aws-cli@sha256:1c2d7a51b1ff4f460bc3f1e1ee46a6cef47c7429ad9089ef99012a95e472a1a5",
      essential: false,
      command: [
        "s3",
        "cp",
        "s3://" + bucket.bucketName + "/" + revision + "/",
        mount.containerPath + "/",
        "--recursive",
        "--only-show-errors",
      ],
      mountPoints: [mount],
    },
    {
      name: "Console",
      image:
        "public.ecr.aws/docker/library/nginx@sha256:5616878291a2eed594aee8db4dade5878cf7edcb475e59193904b198d9b830de",
      essential: true,
      dependsOn: [{ containerName: "Download", condition: "SUCCESS" }],
      mountPoints: [{ ...mount, readOnly: true }],
      portMappings: [{ containerPort: 80 }],
    },
  ];
  return {
    containers,
    attach(service: ecs.CfnService) {
      grant.applyBefore(service);
      service.node.addDependency(upload);
    },
  };
}
