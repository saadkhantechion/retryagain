import { resourcePrefix } from "../../common/names";
import {
  Stack,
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
  return distribution.attrDomainName;
}
