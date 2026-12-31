import { Stack, RemovalPolicy, aws_secretsmanager as sm } from "aws-cdk-lib";
export function credentials(
  stack: Stack,
  id: string,
  username: string,
  protectData: boolean,
) {
  const value = new sm.Secret(stack, id, {
    generateSecretString: {
      secretStringTemplate: JSON.stringify({ username }),
      generateStringKey: "password",
      passwordLength: 36,
      excludePunctuation: true,
    },
  });
  value.applyRemovalPolicy(
    protectData ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY,
  );
  return value.secretArn;
}
