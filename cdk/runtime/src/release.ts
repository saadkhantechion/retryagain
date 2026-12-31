import { execFileSync } from "node:child_process";
import { Runtime } from "../../common/config";
import { prefix } from "../../common/parameters";

export function images(c: Runtime, service?: string) {
  const list = Object.entries(c.services)
    .filter(([, s]) => s.enabled)
    .map(([name]) => ({ name, tag: c.version }));
  if (c.migration) list.push({ name: "migrator", tag: c.version });
  if (c.console.enabled) list.push({ name: "console", tag: c.version });
  list.push({ name: "archive", tag: c.version });
  const selected = list.filter((s) => !service || service === s.name);
  if (!selected.length) throw Error("No enabled image matches SERVICE");
  return selected;
}
function aws(c: Runtime, ...args: string[]) {
  return execFileSync(
    "aws",
    [
      ...args,
      "--region",
      c.aws.region,
      "--no-cli-pager",
      ...(args.includes("--output") ? [] : ["--output", "text"]),
    ],
    { encoding: "utf8" },
  ).trim();
}
function repository(c: Runtime, name: string) {
  const workload = name[0].toUpperCase() + name.slice(1);
  const uri = aws(
    c,
    "ssm",
    "get-parameter",
    "--name",
    prefix(c) + "/runtime/" + workload + "RepositoryUri",
    "--query",
    "Parameter.Value",
  );
  if (
    !uri.startsWith(
      c.aws.accountId +
        ".dkr.ecr." +
        c.aws.region +
        ".amazonaws.com/" +
        prefix(c).slice(1) +
        "-",
    )
  )
    throw Error("Unexpected ECR repository");
  return uri;
}
export function verifyKafka(c: Runtime) {
  const keys: Record<string, string> = {
    scheduler: "KafkaProducerSecretArn",
    executor: "KafkaConsumerSecretArn",
    kafkaReceiver: "KafkaReceiverKafkaSecretArn",
    bulkRetryWorker: "BulkRetryWorkerKafkaSecretArn",
    ...(c.ingressService ? { receiver: "ReceiverKafkaSecretArn" } : {}),
  };
  for (const [name, key] of Object.entries(keys)) {
    if (
      !Object.entries(c.services).some(
        ([id, svc]) => id === name && svc.enabled,
      )
    )
      continue;
    const arn = aws(
      c,
      "ssm",
      "get-parameter",
      "--name",
      prefix(c) + "/runtime/" + key,
      "--query",
      "Parameter.Value",
    );
    const stages: string[][] =
      JSON.parse(
        aws(
          c,
          "secretsmanager",
          "describe-secret",
          "--secret-id",
          arn,
          "--query",
          "VersionIdsToStages.*",
          "--output",
          "json",
        ),
      ) ?? [];
    if (!stages.some((s) => s.includes("AWSCURRENT")))
      throw Error(
        key +
          " has no AWSCURRENT version. Check foundation Kafka initialization before deploying runtime.",
      );
  }
}
export function verifyImages(c: Runtime) {
  for (const { name, tag } of images(c)) {
    const repo = repository(c, name).split("/")[1];
    aws(
      c,
      "ecr",
      "describe-images",
      "--repository-name",
      repo,
      "--image-ids",
      "imageTag=" + tag,
      "--query",
      "imageDetails[0].imageDigest",
    );
  }
}
export function verifyRuntime(c: Runtime, target: string) {
  const output = JSON.parse(
    aws(
      c,
      "cloudformation",
      "describe-stacks",
      "--stack-name",
      target,
      "--query",
      "Stacks[0].Outputs",
      "--output",
      "json",
    ),
  ) as { OutputKey: string; OutputValue: string }[];
  const values = Object.fromEntries(
    output.map((o) => [o.OutputKey, o.OutputValue]),
  );
  const services = output
    .filter((o) => o.OutputKey.endsWith("ServiceName"))
    .map((o) => o.OutputValue);
  if (
    services.length !==
    Object.values(c.services).filter((s) => s.enabled).length
  )
    throw Error("Missing deployed service outputs");
  if (services.length) {
    // CloudFormation can finish while ECS is still draining the previous tasks.
    const readStatus = () =>
      JSON.parse(
        aws(
          c,
          "ecs",
          "describe-services",
          "--cluster",
          values.ClusterName,
          "--services",
          ...services,
          "--query",
          "services[].{name:serviceName,desired:desiredCount,running:runningCount,rollout:deployments[0].rolloutState}",
          "--output",
          "json",
        ),
      );
    let status = readStatus();
    const deadline = Date.now() + 300_000;
    while (
      status.some((s: { rollout: string }) => s.rollout === "IN_PROGRESS") &&
      Date.now() < deadline
    ) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 10_000);
      status = readStatus();
    }
    if (status.length !== services.length) throw Error("Missing ECS service");
    for (const s of status) {
      if (s.desired < 1 || s.running !== s.desired || s.rollout !== "COMPLETED")
        throw Error("ECS rollout incomplete for " + s.name);
      console.log(s.name, s.running + "/" + s.desired, "running");
    }
  }
  const fn = aws(
    c,
    "lambda",
    "get-function",
    "--function-name",
    values.ArchiveFunctionArn,
    "--query",
    "[Configuration.State,Configuration.PackageType,Code.ImageUri]",
  ).split(/\s+/);
  if (
    fn[0] !== "Active" ||
    fn[1] !== "Image" ||
    !fn[2]?.endsWith(":" + c.version)
  )
    throw Error("Archive Lambda did not activate the expected image");
  console.log("Archive Lambda active", c.version);
}
