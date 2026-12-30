import { execFileSync } from "node:child_process";
import {
  mkdtempSync,
  symlinkSync,
  mkdirSync,
  copyFileSync,
  cpSync,
  rmSync,
  readFileSync,
  existsSync,
} from "node:fs";
import { tmpdir, homedir } from "node:os";
import { resolve } from "node:path";
import { loadConfig, Runtime } from "../../common/config";
import { prefix } from "../../common/parameters";

export function images(c: Runtime, service?: string) {
  const list = Object.entries(c.services)
    .filter(([, s]) => s.enabled)
    .map(([name]) => ({ name, tag: c.version }));
  if (c.migration) list.push({ name: "migrator", tag: c.version });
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
if (require.main === module) build(loadConfig("runtime"));
function build(c: Runtime) {
  if (
    aws(c, "sts", "get-caller-identity", "--query", "Account") !==
    c.aws.accountId
  )
    throw Error("Unexpected AWS account");
  const dir = mkdtempSync(resolve(tmpdir(), "retryagain-release-"));
  try {
    const bundle = process.env.POSTGRES_CA || dir + "/rds.pem";
    if (!process.env.POSTGRES_CA)
      execFileSync("curl", [
        "--fail",
        "--silent",
        "--show-error",
        "--proto",
        "=https",
        "--output",
        bundle,
        "https://truststore.pki.rds.amazonaws.com/" +
          c.aws.region +
          "/" +
          c.aws.region +
          "-bundle.pem",
      ]);
    const plugins = resolve(
      process.env.DOCKER_CONFIG || resolve(homedir(), ".docker"),
      "cli-plugins",
    );
    if (existsSync(plugins)) symlinkSync(plugins, dir + "/cli-plugins", "dir");
    if (
      !bundle ||
      !readFileSync(bundle, "utf8").includes("BEGIN CERTIFICATE") ||
      readFileSync(bundle, "utf8").includes("PRIVATE KEY")
    )
      throw Error("Set POSTGRES_CA to a public PEM trust bundle");
    const registry =
      c.aws.accountId + ".dkr.ecr." + c.aws.region + ".amazonaws.com";
    mkdirSync(dir + "/files/conf", { recursive: true });
    copyFileSync(bundle, dir + "/files/conf/postgres-ca.pem");
    const socket =
      process.env.DOCKER_HOST ??
      execFileSync(
        "docker",
        ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
        { encoding: "utf8" },
      ).trim();
    const env = {
      ...process.env,
      DOCKER_CONFIG: dir,
      DOCKER_HOST: socket,
      DOCKER_CONTEXT: "",
    };
    const selected = images(c);
    execFileSync(
      "docker",
      ["login", "--username", "AWS", "--password-stdin", registry],
      { env, input: aws(c, "ecr", "get-login-password") },
    );
    for (const { name, tag } of selected) {
      const repo = repository(c, name);
      console.log("Publishing", repo + ":" + tag);
      let stage: string | undefined;
      if (existsSync("../VERSION")) {
        if (tag !== readFileSync("../RUNTIME_VERSION", "utf8").trim())
          throw Error("Image tag must match the packaged release");
        stage = resolve(dir, "stage-" + name);
        cpSync(
          resolve(
            "../images",
            name.replace(/[A-Z]/g, (x) => "-" + x.toLowerCase()),
          ),
          stage,
          { recursive: true },
        );
        const layer = readFileSync(stage + "/Dockerfile", "utf8").match(
          /^COPY (\d+\/opt) /m,
        )?.[1];
        if (!layer) throw Error("Unrecognized native package");
        const conf = resolve(stage, layer, "docker/conf");
        mkdirSync(conf, { recursive: true });
        copyFileSync(bundle, conf + "/postgres-ca.pem");
      } else {
        const project = name + "Service";
        const result = execFileSync(
          "sbt",
          [
            "--server",
            "show " + project + "/Docker/version",
            "set " +
              project +
              " / Universal / sourceDirectory := file(" +
              JSON.stringify(dir + "/files") +
              ")",
            "show " + project + "/Docker/stage",
          ],
          {
            cwd: "../scala-services",
            env: { ...process.env, ARCHIVE_LAMBDA_IMAGE: "true", VERSION: tag },
            encoding: "utf8",
            maxBuffer: 1024 * 1024 * 16,
          },
        );
        if (!result.includes("[info] " + tag + "\n"))
          throw Error("Unexpected sbt version for " + name);
        stage = result.match(/^\[info\] (\/.*\/docker\/stage)$/m)?.[1];
      }
      if (!stage || !existsSync(stage + "/Dockerfile"))
        throw Error("Missing native packager stage for " + name);
      if (
        name === "archive" &&
        !readFileSync(stage + "/Dockerfile", "utf8").includes(
          "ArchiveLambda::handle",
        )
      )
        throw Error("Missing archive Lambda stage");
      execFileSync(
        "docker",
        [
          "buildx",
          "build",
          "--platform",
          "linux/amd64",
          "--provenance=false",
          "--sbom=false",
          "--push",
          "-t",
          repo + ":" + tag,
          stage,
        ],
        { stdio: "inherit", env },
      );
    }
    verifyImages(c);
  } finally {
    rmSync(dir, { recursive: true, force: true });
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
    const status = JSON.parse(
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
