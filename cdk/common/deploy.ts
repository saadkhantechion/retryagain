import { stackName } from "./names";
import { verifyImages, verifyKafka, verifyRuntime } from "../runtime/src/release";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { Layer, loadConfig } from "./config";
import { resolve } from "node:path";
export function verify(
  target: string,
  account: string,
  region: string,
  caller: string,
  artifacts: Record<
    string,
    { type: string; environment?: string; properties?: { stackName?: string } }
  >,
) {
  if (account === "111122223333" || caller.trim() !== account)
    throw Error("AWS caller does not match account or example ID was supplied");
  const stacks = Object.entries(artifacts).filter(
    ([, a]) => a.type === "aws:cloudformation:stack",
  );
  if (
    stacks.length !== 1 ||
    stacks[0][0] !== target ||
    (stacks[0][1].properties?.stackName ?? target) !== target ||
    stacks[0][1].environment !== "aws://" + account + "/" + region
  )
    throw Error("Assembly does not match configuration");
}
if (require.main === module) main();
function main() {
  const [layer, assembly, action = "deploy"] = process.argv.slice(2);
  const c = loadConfig(layer as Layer);
  const { accountId, accountName, region } = c.aws;
  if (accountId === "111122223333")
    throw Error("Replace the example account ID before deploying");
  const target = stackName(c.pod, layer as Layer);
  const env = {
    ...process.env,
    AWS_REGION: region,
    AWS_DEFAULT_REGION: region,
  };
  const caller = execFileSync(
    "aws",
    [
      "sts",
      "get-caller-identity",
      "--query",
      "Account",
      "--output",
      "text",
      "--region",
      region,
    ],
    { env, encoding: "utf8" },
  );
  verify(
    target,
    accountId,
    region,
    caller,
    JSON.parse(readFileSync(resolve(assembly, "manifest.json"), "utf8"))
      .artifacts,
  );
  if (action !== "deploy") throw Error("Unexpected action");
  if ("services" in c) {
    verifyKafka(c);
    verifyImages(c);
  }
  console.log("Deploying", target, "to", accountName, accountId, region);
  execFileSync(
    process.execPath,
    [
      resolve("node_modules/aws-cdk/bin/cdk"),
      "deploy",
      "--app",
      assembly,
      target,
      "--require-approval",
      process.env.CDK_REQUIRE_APPROVAL ?? "broadening",
    ],
    { env, stdio: "inherit" },
  );
  if ("services" in c) verifyRuntime(c, target);
}
