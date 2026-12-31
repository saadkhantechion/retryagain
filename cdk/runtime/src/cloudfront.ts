import { resourcePrefix } from "../../common/names";
import {
  Stack,
  CustomResource,
  Duration,
  custom_resources,
  aws_lambda as lambda,
  aws_iam as iam,
  aws_cloudfront as cf,
  aws_wafv2 as waf,
  aws_elasticloadbalancingv2 as alb,
} from "aws-cdk-lib";

// AWS-managed com.amazonaws.global.cloudfront.origin-facing in us-east-1.
export const originPrefixList = "pl-3b927c52";

export function cloudfront(
  stack: Stack,
  pod: string,
  lb: alb.CfnLoadBalancer,
  listener: alb.CfnListener,
  addresses: string[],
) {
  const allow = new waf.CfnIPSet(stack, "ViewerAddresses", {
    scope: "CLOUDFRONT",
    ipAddressVersion: "IPV4",
    addresses,
  });
  const visibility = (metricName: string) => ({
    metricName,
    sampledRequestsEnabled: false,
    cloudWatchMetricsEnabled: true,
  });
  const acl = new waf.CfnWebACL(stack, "ViewerFirewall", {
    scope: "CLOUDFRONT",
    defaultAction: { block: {} },
    visibilityConfig: visibility("RetryAgainViewerFirewall"),
    rules: [
      {
        name: "AllowPilotNetworks",
        priority: 0,
        action: { allow: {} },
        statement: { ipSetReferenceStatement: { arn: allow.attrArn } },
        visibilityConfig: visibility("AllowPilotNetworks"),
      },
    ],
  });
  const origin = new cf.CfnVpcOrigin(stack, "PrivateOrigin", {
    vpcOriginEndpointConfig: {
      name: resourcePrefix(pod, "runtime") + "-origin",
      arn: lb.ref,
      httpPort: 80,
      httpsPort: 443,
      originProtocolPolicy: "http-only",
    },
  });
  origin.addResourceDependency(listener);
  // CloudFormation can return the ID while CloudFront still rejects associations.
  const poll = new lambda.Function(stack, "OriginStatus", {
    runtime: lambda.Runtime.NODEJS_22_X,
    handler: "index.handler",
    timeout: Duration.seconds(30),
    code: lambda.Code.fromInline(`
const {CloudFrontClient,GetVpcOriginCommand}=require("@aws-sdk/client-cloudfront");
const client=new CloudFrontClient({});
exports.handler=async event=>{
  try {
    const {VpcOrigin}=await client.send(new GetVpcOriginCommand({Id:event.ResourceProperties.Id}));
    if(VpcOrigin.Status==="Failed") throw Error("CloudFront VPC origin failed");
    return {IsComplete:VpcOrigin.Status==="Deployed"};
  } catch(error) {
    if(error.$metadata?.httpStatusCode!==404) throw error;
    return {IsComplete:event.RequestType==="Delete"};
  }
};`),
  });
  poll.addToRolePolicy(
    new iam.PolicyStatement({
      actions: ["cloudfront:GetVpcOrigin"],
      resources: [origin.attrArn],
    }),
  );
  const provider = new custom_resources.Provider(stack, "OriginProvider", {
    onEventHandler: new lambda.Function(stack, "OriginEvent", {
      runtime: lambda.Runtime.NODEJS_22_X,
      handler: "index.handler",
      code: lambda.Code.fromInline(
        "exports.handler=async e=>({PhysicalResourceId:e.ResourceProperties.Id});",
      ),
    }),
    isCompleteHandler: poll,
    queryInterval: Duration.seconds(20),
    totalTimeout: Duration.minutes(30),
  });
  const ready = new CustomResource(stack, "OriginReady", {
    serviceToken: provider.serviceToken,
    properties: { Id: origin.attrId, Endpoint: origin.vpcOriginEndpointConfig },
  });
  const distribution = new cf.CfnDistribution(stack, "ConsoleDistribution", {
    distributionConfig: {
      enabled: true,
      ipv6Enabled: false,
      webAclId: acl.attrArn,
      viewerCertificate: { cloudFrontDefaultCertificate: true },
      origins: [
        {
          id: "private-alb",
          domainName: lb.attrDnsName,
          vpcOriginConfig: { vpcOriginId: origin.attrId },
        },
      ],
      defaultCacheBehavior: {
        targetOriginId: "private-alb",
        viewerProtocolPolicy: "https-only",
        allowedMethods: [
          "GET",
          "HEAD",
          "OPTIONS",
          "PUT",
          "POST",
          "PATCH",
          "DELETE",
        ],
        cachePolicyId: cf.CachePolicy.CACHING_DISABLED.cachePolicyId,
        originRequestPolicyId:
          cf.OriginRequestPolicy.ALL_VIEWER_EXCEPT_HOST_HEADER
            .originRequestPolicyId,
      },
    },
  });
  distribution.node.addDependency(ready);
  return distribution.attrDomainName;
}
