import {
  Stack,
  Fn,
  CfnOutput,
  aws_ec2 as ec2,
  aws_elasticloadbalancingv2 as alb,
  aws_route53 as dns,
  aws_ecs as ecs,
} from "aws-cdk-lib";
import { cloudfront, originPrefixList } from "./cloudfront";
import { Runtime } from "./config";

const paths: Record<string, string[]> = {
  Platform: ["/platform/*"],
  Management: ["/management/*"],
  Receiver: ["/transactions"],
  Console: ["/", "/assets/*", "/index.html"],
};

export function ingress(
  stack: Stack,
  c: Runtime,
  get: (k: string) => string,
  loginDomain?: string,
) {
  const cfg = c.ingress;
  const viaCloudFront = cfg.mode === "cloudfront";
  const scheme = viaCloudFront ? "internal" : cfg.scheme;
  const vpcId = get("network/VpcId");
  const group = new ec2.CfnSecurityGroup(stack, "IngressGroup", {
    vpcId,
    groupDescription: "HTTPS entry point",
    securityGroupIngress: viaCloudFront
      ? [
          {
            ipProtocol: "tcp",
            fromPort: 80,
            toPort: 80,
            sourcePrefixListId: originPrefixList,
          },
        ]
      : cfg.allowedCidrs.map((cidrIp) => ({
          ipProtocol: "tcp",
          fromPort: 443,
          toPort: 443,
          cidrIp,
        })),
  });
  const lb = new alb.CfnLoadBalancer(stack, "Ingress", {
    type: "application",
    scheme,
    securityGroups: [group.attrGroupId],
    subnets:
      (!viaCloudFront && cfg.subnetIds) ||
      Fn.split(
        ",",
        get(
          "network/" +
            (scheme === "internal" ? "TaskSubnetIds" : "PublicSubnetIds"),
        ),
        c.environment === "prod" ? 3 : 2,
      ),
    loadBalancerAttributes: [
      { key: "routing.http.preserve_host_header.enabled", value: "true" },
      { key: "routing.http.drop_invalid_header_fields.enabled", value: "true" },
    ],
  });
  const reject = {
    type: "fixed-response",
    fixedResponseConfig: { statusCode: "404" },
  };
  const listener = new alb.CfnListener(
    stack,
    viaCloudFront ? "PrivateHttp" : "Https",
    {
      loadBalancerArn: lb.ref,
      ...(viaCloudFront
        ? { port: 80, protocol: "HTTP" }
        : {
            port: 443,
            protocol: "HTTPS",
            sslPolicy: "ELBSecurityPolicy-TLS13-1-2-2021-06",
            certificates: [{ certificateArn: cfg.certificateArn }],
          }),
      listenerAttributes: [
        {
          key: "routing.http.response.x_content_type_options.header_value",
          value: "nosniff",
        },
        {
          key: "routing.http.response.x_frame_options.header_value",
          value: "DENY",
        },
        {
          key: "routing.http.response.content_security_policy.header_value",
          value:
            "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'" +
            (loginDomain ? "; connect-src 'self' " + loginDomain : ""),
        },
      ],
      defaultActions: [reject],
    },
  );
  const hostname = viaCloudFront
    ? cloudfront(stack, lb, listener, cfg.allowedCidrs)
    : (c.dns!.wildcard ? "*." : c.component === "platform" ? "admin." : "") +
      c.dns!.domainName;
  if (c.component === "tenant")
    new alb.CfnListenerRule(stack, "ReserveAdmin", {
      listenerArn: listener.ref,
      priority: 1,
      conditions: [
        { field: "host-header", values: ["admin." + c.dns!.domainName] },
      ],
      actions: [reject],
    });
  if (!viaCloudFront)
    new dns.CfnRecordSet(stack, "Endpoint", {
      type: "A",
      name: hostname,
      hostedZoneId: cfg.hostedZoneId,
      aliasTarget: {
        dnsName: lb.attrDnsName,
        hostedZoneId: lb.attrCanonicalHostedZoneId,
      },
    });
  new CfnOutput(stack, "Hostname", { value: hostname });
  if (c.component === "onprem" && c.console.enabled)
    new CfnOutput(stack, "ConsoleUrl", { value: "https://" + hostname + "/" });
  const targets: Record<string, string> = {};
  function bind(name: string, port: number) {
    const target = new alb.CfnTargetGroup(stack, name + "Target", {
      vpcId,
      port,
      protocol: "HTTP",
      targetType: "ip",
      healthCheckPath: name === "Console" ? "/index.html" : "/health",
      healthCheckIntervalSeconds: 20,
      healthyThresholdCount: 2,
      unhealthyThresholdCount: 3,
      matcher: { httpCode: "200" },
      targetGroupAttributes: [
        { key: "deregistration_delay.timeout_seconds", value: "30" },
      ],
    });
    targets[name] = target.attrTargetGroupFullName;
    const rule = new alb.CfnListenerRule(stack, name + "Route", {
      listenerArn: listener.ref,
      priority: 10 + Object.keys(paths).indexOf(name),
      conditions: [
        {
          field: "host-header",
          hostHeaderConfig: {
            values: [viaCloudFront ? lb.attrDnsName : hostname],
          },
        },
        { field: "path-pattern", pathPatternConfig: { values: paths[name] } },
      ],
      actions: [{ type: "forward", targetGroupArn: target.ref }],
    });
    const grant = new ec2.CfnSecurityGroupIngress(stack, name + "Ingress", {
      groupId: get("network/ServiceSecurityGroupId"),
      sourceSecurityGroupId: group.attrGroupId,
      ipProtocol: "tcp",
      fromPort: port,
      toPort: port,
    });
    return {
      binding: {
        containerName: name,
        containerPort: port,
        targetGroupArn: target.ref,
      },
      attach(service: ecs.CfnService) {
        service.addResourceDependency(rule);
        service.addResourceDependency(grant);
      },
    };
  }
  return { hostname, bind, targets, lb: lb.attrLoadBalancerFullName };
}
