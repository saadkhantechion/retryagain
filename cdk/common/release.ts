import { execFileSync } from "node:child_process";
import {
  mkdtempSync,
  mkdirSync,
  copyFileSync,
  cpSync,
  rmSync,
  readFileSync,
  existsSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { resolve } from "node:path";
import { Runtime } from "./config";
import { prefix } from "./parameters";

export function images(c: Runtime, service?: string) {
  const list = Object.entries(c.services)
    .filter(([, s]) => s.enabled)
    .map(([name, s]) => ({ name, tag: s.imageTag }));
  if (c.migration) list.push({ name: "migrator", tag: c.migration.imageTag });
  const selected = list.filter((s) => !service || service === s.name);
  if (!selected.length) throw Error("No enabled image matches SERVICE");
  return selected;
}
export function migrationNetwork(outputs: Record<string, string>) {
  const subnets = outputs.MigrationSubnets?.split(",");
  if (
    !subnets?.length ||
    !subnets.every((s) => /^subnet-[0-9a-f]+$/.test(s)) ||
    !/^sg-[0-9a-f]+$/.test(outputs.MigrationSecurityGroup ?? "")
  )
    throw Error("Missing migration network");
  return {
    awsvpcConfiguration: {
      subnets,
      securityGroups: [outputs.MigrationSecurityGroup],
      assignPublicIp: "DISABLED",
    },
  };
}
export function verifyExit(
  tasks: { containers?: { name: string; exitCode?: number }[] }[],
) {
  if (
    tasks.length !== 1 ||
    tasks[0].containers?.find((c) => c.name === "Migrator")?.exitCode !== 0
  )
    throw Error(
      "Flyway failed or exited without a status. Check the Migrator log stream.",
    );
}
export function release(c: Runtime, target: string, action: string) {
  const aws = (...args: string[]) =>
    execFileSync("aws", [...args, "--region", c.aws.region, "--no-cli-pager"], {
      encoding: "utf8",
    }).trim();
  const json = (...args: string[]) =>
    JSON.parse(aws(...args, "--output", "json"));
  if (action === "migrate") {
    if (!c.migration) throw Error("Migration settings required");
    const stack = json(
      "cloudformation",
      "describe-stacks",
      "--stack-name",
      target,
    ).Stacks[0];
    const out = Object.fromEntries(
      stack.Outputs.map((v: any) => [v.OutputKey, v.OutputValue]),
    );
    const def = json(
      "ecs",
      "describe-task-definition",
      "--task-definition",
      out.MigratorTaskDefinition,
    ).taskDefinition;
    if (
      !def.containerDefinitions.some(
        (d: any) =>
          d.name === "Migrator" &&
          d.image.endsWith(":" + c.migration!.imageTag),
      )
    )
      throw Error("Deploy the matching migration revision first");
    const opts = ["--cluster", out.ClusterName];
    const run = json(
      "ecs",
      "run-task",
      ...opts,
      "--launch-type",
      "FARGATE",
      "--task-definition",
      out.MigratorTaskDefinition,
      "--network-configuration",
      JSON.stringify(migrationNetwork(out)),
    );
    if (run.failures?.length || run.tasks?.length !== 1)
      throw Error("Could not launch migration");
    const task = run.tasks[0].taskArn;
    console.log("Waiting for", task);
    aws("ecs", "wait", "tasks-stopped", ...opts, "--tasks", task);
    verifyExit(json("ecs", "describe-tasks", ...opts, "--tasks", task).tasks);
    console.log("Migration succeeded");
    return;
  }
  if (action !== "publish") throw Error("Unknown release action");
  const bundle = process.env.POSTGRES_CA;
  if (
    !bundle ||
    !readFileSync(bundle, "utf8").includes("BEGIN CERTIFICATE") ||
    readFileSync(bundle, "utf8").includes("PRIVATE KEY")
  )
    throw Error("Set POSTGRES_CA to a public PEM trust bundle");
  const registry =
    c.aws.accountId + ".dkr.ecr." + c.aws.region + ".amazonaws.com";
  const dir = mkdtempSync(resolve(tmpdir(), "retryagain-release-"));
  try {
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
    const selected = images(c, process.env.SERVICE);
    execFileSync(
      "docker",
      ["login", "--username", "AWS", "--password-stdin", registry],
      { env, input: aws("ecr", "get-login-password") },
    );
    for (const { name, tag } of selected) {
      const workload = name[0].toUpperCase() + name.slice(1);
      const repo = json(
        "ssm",
        "get-parameter",
        "--name",
        prefix(c) + "/runtime/" + workload + "RepositoryUri",
      ).Parameter.Value;
      if (!repo.startsWith(registry + "/"))
        throw Error("Unexpected ECR registry");
      let stage: string | undefined;
      if (existsSync("../VERSION") && c.component === "onprem") {
        if (tag !== readFileSync("../VERSION", "utf8").trim())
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
            "set " +
              project +
              " / Universal / sourceDirectory := file(" +
              JSON.stringify(dir + "/files") +
              ")",
            "show " + project + "/Docker/stage",
          ],
          {
            cwd: "../scala-services",
            encoding: "utf8",
            maxBuffer: 1024 * 1024 * 16,
          },
        );
        stage = result.match(/^\[info\] (\/.*\/docker\/stage)$/m)?.[1];
      }
      if (!stage || !existsSync(stage + "/Dockerfile"))
        throw Error("Missing native packager stage for " + name);
      execFileSync(
        "docker",
        [
          "buildx",
          "build",
          "--platform",
          "linux/amd64",
          "--push",
          "-t",
          repo + ":" + tag,
          stage,
        ],
        { stdio: "inherit", env },
      );
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
