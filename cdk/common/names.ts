import {
  Aspects,
  CfnResource,
  Stack,
  TagManager,
  RemovalPolicy,
} from "aws-cdk-lib";
import type { Layer, Settings, Runtime } from "./config";

export const stackName = (pod: string, layer: Layer) => `qtxl-${pod}-${layer}`;
export const resourcePrefix = (pod: string, layer: Layer) =>
  `qtxl-${pod}-${layer === "foundation" ? "fdt" : "rt"}`;

// Name generated resources too, including the CDK providers used by console uploads.
const properties: Record<string, string> = {
  "AWS::IAM::Role": "RoleName",
  "AWS::IAM::Policy": "PolicyName",
  "AWS::IAM::InstanceProfile": "InstanceProfileName",
  "AWS::Logs::LogGroup": "LogGroupName",
  "AWS::ECR::Repository": "RepositoryName",
  "AWS::SecretsManager::Secret": "Name",
  "AWS::EC2::SecurityGroup": "GroupName",
  "AWS::RDS::DBInstance": "DBInstanceIdentifier",
  "AWS::RDS::DBSubnetGroup": "DBSubnetGroupName",
  "AWS::RDS::DBParameterGroup": "DBParameterGroupName",
  "AWS::CloudWatch::Alarm": "AlarmName",
  "AWS::Lambda::Function": "FunctionName",
  "AWS::Lambda::LayerVersion": "LayerName",
  "AWS::S3::Bucket": "BucketName",
  "AWS::ElasticLoadBalancingV2::LoadBalancer": "Name",
  "AWS::ElasticLoadBalancingV2::TargetGroup": "Name",
  "AWS::WAFv2::IPSet": "Name",
  "AWS::WAFv2::WebACL": "Name",
  "AWS::ECS::Service": "ServiceName",
  "AWS::Cognito::UserPoolClient": "ClientName",
};
export function applyNames(stack: Stack, c: Settings | Runtime) {
  const prefix = resourcePrefix(
    c.pod,
    "network" in c ? "foundation" : "runtime",
  );
  Aspects.of(stack).add(
    {
      visit(node) {
        if (!(node instanceof CfnResource)) return;
        const type = node.cfnResourceType;
        if (type === "AWS::Logs::LogGroup" && !c.protectData)
          node.applyRemovalPolicy(RemovalPolicy.DESTROY);
        const id = stack
          .getLogicalId(node)
          .replace(/[A-F0-9]{8}$/, "")
          .toLowerCase();
        let suffix = id.replace(/[^a-z0-9]/g, "");
        if (type === "AWS::RDS::DBInstance") suffix = "postgres";
        if (type === "AWS::ECS::Service")
          suffix = suffix.replace(/service$/, "");
        if (type === "AWS::ElasticLoadBalancingV2::TargetGroup")
          suffix = suffix
            .replace(/target(group)?$/, "")
            .replace("management", "mgmt");
        if (type === "AWS::S3::Bucket")
          suffix = "console-" + stack.account + "-" + stack.region;
        if (suffix.length > 38)
          suffix = suffix.slice(0, 26) + suffix.slice(-12);
        const name = prefix + "-" + suffix;
        TagManager.of(node)?.setTag("Name", name, 500);
        const key = properties[type];
        if (key) node.addPropertyOverride(key, name);
      },
    },
    { priority: 100 },
  );
}
