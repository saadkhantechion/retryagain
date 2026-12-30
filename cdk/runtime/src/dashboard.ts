import { resourcePrefix } from "../../common/names";
import { Stack, CfnOutput, aws_cloudwatch as cw } from "aws-cdk-lib";
import type { ingress } from "./ingress";

export function dashboard(
  stack: Stack,
  pod: string,
  cluster: string,
  services: Record<string, string>,
  edge: ReturnType<typeof ingress>,
) {
  const name = resourcePrefix(pod, "runtime") + "-" + stack.region;
  const widgets: object[] = [];
  function graph(title: string, metrics: string[][], stat = "Average") {
    if (!metrics.length) return;
    const i = widgets.length;
    widgets.push({
      type: "metric",
      x: (i % 2) * 12,
      y: Math.floor(i / 2) * 6,
      width: 12,
      height: 6,
      properties: {
        region: stack.region,
        period: 60,
        view: "timeSeries",
        stat,
        title,
        metrics,
      },
    });
  }
  for (const [metric, title] of [
    ["CPUUtilization", "Service CPU (%)"],
    ["MemoryUtilization", "Service memory (%)"],
  ]) {
    graph(
      title,
      Object.values(services).map((s) => [
        "AWS/ECS",
        metric,
        "ClusterName",
        cluster,
        "ServiceName",
        s,
      ]),
    );
  }
  const alb = "AWS/ApplicationELB";
  graph(
    "Requests and errors",
    ["RequestCount", "HTTPCode_Target_5XX_Count", "HTTPCode_ELB_5XX_Count"].map(
      (metric) => [alb, metric, "LoadBalancer", edge.lb],
    ),
    "Sum",
  );
  graph(
    "Response time (seconds)",
    [[alb, "TargetResponseTime", "LoadBalancer", edge.lb]],
    "p95",
  );
  for (const metric of ["HealthyHostCount", "UnHealthyHostCount"]) {
    graph(
      metric,
      Object.values(edge.targets).map((t) => [
        alb,
        metric,
        "LoadBalancer",
        edge.lb,
        "TargetGroup",
        t,
      ]),
      metric === "HealthyHostCount" ? "Minimum" : "Maximum",
    );
  }
  new cw.CfnDashboard(stack, "Operations", {
    dashboardName: name,
    dashboardBody: stack.toJsonString({ widgets }),
  });
  new CfnOutput(stack, "DashboardName", { value: name });
}
