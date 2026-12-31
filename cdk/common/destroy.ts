import { execFileSync } from "node:child_process";
import { loadConfig } from "./config";
import { stackName } from "./names";

const layer = process.argv[2];
if (layer !== "foundation" && layer !== "runtime") throw Error("Unknown stack");

// Both layers use the same pod and AWS target. Teardown needs no release version.
const { pod, aws } = loadConfig("foundation");
const target = stackName(pod, layer);
const runtime = stackName(pod, "runtime");
const cloudformation = (...args: string[]) =>
  execFileSync("aws", ["cloudformation", ...args, "--region", aws.region, "--no-cli-pager"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "inherit"],
  });

type Summary = { StackName: string; StackId: string; StackStatus: string };
const stacks: Summary[] = JSON.parse(
  cloudformation("list-stacks", "--output", "json", "--query",
    `StackSummaries[?StackStatus!='DELETE_COMPLETE' && (StackName=='${target}' || StackName=='${runtime}')]`),
);
if (layer === "foundation" && stacks.some(s => s.StackName === runtime))
  throw Error(`Destroy ${runtime} first with make cdk-runtime-destroy POD_NAME=${pod}`);

const stack = stacks.find(s => s.StackName === target);
if (!stack) {
  console.log(target, "is already absent");
} else {
  const [, , service, region, account, resource, id] = stack.StackId.split(/[:/]/);
  if (service !== "cloudformation" || region !== aws.region || account !== aws.accountId ||
      account === "111122223333" || resource !== "stack" || id !== target)
    throw Error("Unexpected CloudFormation stack identity");

  console.log("Destroying", stack.StackId);
  if (stack.StackStatus !== "DELETE_IN_PROGRESS")
    cloudformation("delete-stack", "--stack-name", stack.StackId);
  cloudformation("wait", "stack-delete-complete", "--stack-name", stack.StackId);
  console.log("Deleted", target);
}
