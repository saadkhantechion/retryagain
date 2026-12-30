import { resourcePrefix, applyNames } from "./names";
import {
  DefaultStackSynthesizer,
  Stack,
  Tags,
  aws_ssm as ssm,
} from "aws-cdk-lib";
import { Settings, Runtime } from "./config";
export const prefix = (c: Settings | Runtime) =>
  "/" + resourcePrefix(c.pod, "foundation");
export function props(c: Settings | Runtime) {
  return {
    ...(c.aws.bootstrapQualifier
      ? {
          synthesizer: new DefaultStackSynthesizer({
            qualifier: c.aws.bootstrapQualifier,
          }),
        }
      : {}),
    env: { account: c.aws.accountId, region: c.aws.region },
    terminationProtection: c.protectData,
  };
}
export function tag(stack: Stack, c: Settings | Runtime) {
  applyNames(stack, c);
  for (const [key, value] of Object.entries({
    ...c.tags,
    Application: c.application,
    Pod: c.pod,
    AccountName: c.aws.accountName,
  }))
    Tags.of(stack).add(key, value);
}
export function publish(
  stack: Stack,
  c: Settings | Runtime,
  key: string,
  value: string,
) {
  new ssm.StringParameter(stack, "Publish" + key.replaceAll("/", ""), {
    parameterName:
      "/" +
      resourcePrefix(c.pod, "network" in c ? "foundation" : "runtime") +
      "/" +
      key,
    stringValue: value,
  });
}
export function read(stack: Stack, path: string) {
  return ssm.StringParameter.valueForStringParameter(stack, path);
}
