import { Stack, RemovalPolicy, aws_secretsmanager as sm } from "aws-cdk-lib";
export function credentials(
  stack: Stack,
  id: string,
  username: string,
  prod: boolean,
) {
  const value = new sm.Secret(stack, id, {
    generateSecretString: {
      secretStringTemplate: JSON.stringify({ username }),
      generateStringKey: "password",
      passwordLength: 36,
      excludePunctuation: true,
    },
  });
  value.applyRemovalPolicy(prod ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY);
  return value.secretArn;
}
