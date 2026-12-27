import {
  DefaultStackSynthesizer,
  Stack,
  Tags,
  aws_ssm as ssm,
} from "aws-cdk-lib";
import { Settings, Runtime } from "./config";
export const prefix = (c: Settings | Runtime) =>
  "/retryagain/" + c.environment + "/" + c.component;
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
    terminationProtection: c.environment === "prod",
  };
}
export function tag(stack: Stack, c: Settings | Runtime) {
  for (const [key, value] of Object.entries({
    ...c.tags,
    Application: c.application,
    Stage: c.environment,
    Component: c.component,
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
    parameterName: prefix(c) + "/" + key,
    stringValue: value,
  });
}
export function read(stack: Stack, path: string) {
  return ssm.StringParameter.valueForStringParameter(stack, path);
}
