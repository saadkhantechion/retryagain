import { loadConfig, Runtime, Settings } from "./common/config";

export function firstInstall(p: Settings, r: Runtime) {
  const issues: string[] = [];
  if (
    p.environment !== r.environment ||
    p.aws.bootstrapQualifier !== r.aws.bootstrapQualifier ||
    p.aws.accountId !== r.aws.accountId ||
    p.aws.region !== r.aws.region ||
    p.aws.accountName !== r.aws.accountName
  )
    issues.push(
      "Align the environment, account name, ID and region across both profiles.",
    );
  if (
    p.aws.accountId === "111122223333" ||
    p.aws.accountName.startsWith("example-")
  )
    issues.push("Replace the sample AWS account.");
  if (r.ingressService && (p.kafka.mode !== "create" || !p.kafka.enableWorkers))
    issues.push(
      "Enable Kafka workers in the prerequisite profile before configuring ingressService.",
    );
  if (r.startServices)
    issues.push(
      "Set startServices=false until migration and grants are verified.",
    );
  if (
    r.ingress.mode !== "cloudfront" &&
    (r.ingress.hostedZoneId.includes("EXAMPLE") ||
      r.ingress.certificateArn.endsWith("00000000-0000-0000-0000-000000000001"))
  )
    issues.push("Replace the sample hosted zone and ACM certificate.");
  if (
    r.ingress.mode === "cloudfront" &&
    r.ingress.allowedCidrs.some((c) => c.startsWith("192.0.2."))
  )
    issues.push("Replace the documentation IP with your public IPv4 CIDR.");
  const hosts = [
    r.dns?.domainName ?? "",
    ...("managedPool" in r.auth
      ? []
      : [new URL(r.auth.issuer).hostname, new URL(r.auth.jwks).hostname]),
  ];
  if ("cognito" in r.auth && r.auth.cognito)
    hosts.push(new URL(r.auth.cognito.domain).hostname);
  if (hosts.some((h) => /(^|\.)example\.com$/i.test(h)))
    issues.push("Replace example DNS and identity provider hosts.");
  return issues;
}

if (require.main === module) {
  const p = loadConfig("onprem", "prerequisite", process.argv[2]);
  const r = loadConfig("onprem", "runtime", process.argv[3]);
  const issues = firstInstall(p, r);
  for (const issue of issues) console.error(issue);
  if (issues.length) process.exitCode = 1;
  else
    console.log(
      "Offline first-install checks passed for",
      p.aws.accountName,
      p.aws.accountId,
      p.aws.region,
      p.environment,
    );
}
