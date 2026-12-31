import { test } from "node:test";
import assert from "node:assert/strict";
import { App } from "aws-cdk-lib";
import { Template } from "aws-cdk-lib/assertions";
import { readFileSync } from "node:fs";
import { Layer, parse, platform } from "../common/config";
import { config } from "./fixtures";
import { FoundationStack } from "../foundation/src/stack";
import { RuntimeStack } from "../runtime/src/runtime";
import { verify } from "../common/deploy";
import { images } from "../runtime/src/release";
import { verifyExit } from "../runtime/src/migrations";
import { firstInstall } from "../preflight";
import { stackName } from "../common/names";
const context = JSON.parse(readFileSync("cdk.json", "utf8")).context;
function synth(layer: Layer, data: unknown) {
  const c = parse(layer, data);
  const app = new App({ context });
  const stack =
    "network" in c
      ? new FoundationStack(app, "Test", c)
      : new RuntimeStack(app, "Test", c);
  assert.equal(stack.account, c.aws.accountId);
  assert.equal(stack.region, c.aws.region);
  const template = Template.fromStack(stack);
  assert.deepEqual(app.synth().manifest.missing ?? [], []);
  return template;
}
function published(t: Template): string[] {
  return Object.values(t.findResources("AWS::SSM::Parameter")).map(
    (r) => r.Properties.Name,
  );
}
function references(t: Template): string[] {
  return Object.values<{ Type: string; Default?: string }>(
    t.toJSON().Parameters ?? {},
  )
    .filter((p) => p.Type === "AWS::SSM::Parameter::Value<String>")
    .map((r) => r.Default)
    .filter((s): s is string => !!s?.startsWith("/qtxl-"));
}
for (const stage of ["small", "resilient"]) {
  test("Self-contained infrastructure " + stage, () => {
    const p = synth("foundation", config("foundation", stage));
    const r = synth("runtime", config("runtime", stage));
    p.resourceCountIs("AWS::EC2::VPC", 1);
    p.resourceCountIs("AWS::RDS::DBInstance", 1);
    p.resourceCountIs("AWS::EC2::Instance", stage === "resilient" ? 3 : 1);
    p.resourceCountIs("AWS::ECR::Repository", 7);
    r.resourceCountIs("AWS::ECS::Service", 4);
    r.resourceCountIs("AWS::ECS::TaskDefinition", 6);
    assert.deepEqual(references(p), []);
    for (const key of references(r)) assert.ok(published(p).includes(key));
  });
}
test("runtime uses configured sizing and a supplied build version", () => {
  const c = config("runtime");
  c.version = "20261231_1234_abcdeff";
  c.services.scheduler.enabled = false;
  c.console.enabled = false;
  Object.assign(c.services.executor, {
    cpu: 2048,
    memoryMb: 6144,

    desiredCount: 3,
    maxCount: 7,
  });
  const t = synth("runtime", c);
  t.resourceCountIs("AWS::ECS::Service", 3);
  t.resourceCountIs("AWS::S3::Bucket", 0);
  t.hasResourceProperties("AWS::ECS::TaskDefinition", {
    Cpu: "2048",
    Memory: "6144",
  });
  t.hasResourceProperties("AWS::ECS::Service", { DesiredCount: 3 });
  t.hasResourceProperties("AWS::ApplicationAutoScaling::ScalableTarget", {
    MaxCapacity: 7,
  });
  assert.match(JSON.stringify(t.toJSON()), /:20261231_1234_abcdeff/);
});
test("custom instance sizes, storage and topic settings take effect", () => {
  const c = config("foundation");
  Object.assign(c.postgres, {
    instanceType: "db.m6g.large",
    allocatedStorageGb: 60,
  });
  Object.assign(c.kafka, {
    instanceType: "m6i.xlarge",
    storageGb: 121,
    partitions: 9,
  });
  const t = synth("foundation", c);
  t.hasResourceProperties("AWS::RDS::DBInstance", {
    DBInstanceClass: "db.m6g.large",
    AllocatedStorage: "60",
  });
  t.hasResourceProperties("AWS::EC2::Instance", { InstanceType: "m6i.xlarge" });
  t.hasResourceProperties("AWS::EC2::Volume", { Size: 121 });
  assert.match(JSON.stringify(t.toJSON()), /partitions.*9/);
});
test("reject incomplete profiles", () => {
  const p = config("foundation"),
    r = config("runtime");
  assert.throws(() => parse("foundation", { ...p, kafka: undefined }));
  assert.throws(() => parse("runtime", { ...r, migration: undefined }));
  assert.throws(() => parse("runtime", { ...r, services: {} }));
  assert.throws(() => parse("runtime", { ...r, component: "other" }));
});
test("deployment guard checks account, region and assembly identity", () => {
  const account = "123456789012",
    region = "us-east-1";
  const artifacts = {
    Example: {
      type: "aws:cloudformation:stack",
      environment: "aws://" + account + "/" + region,
    },
  };
  verify("Example", account, region, account, artifacts);
  for (const args of [
    ["Example", account, region, "000000000000"],
    ["Example", account, "us-east-2", account],
    ["Wrong", account, region, account],
    ["Example", "111122223333", region, "111122223333"],
  ]) {
    assert.throws(() => verify(args[0], args[1], args[2], args[3], artifacts));
  }
});
for (const stage of ["small", "resilient"]) {
  test(
    "Kafka bootstrap binds each " +
      stage +
      " node to its own EBS volume and quorum",
    () => {
      const data = config("foundation", stage);
      const t = synth("foundation", data);
      const nodes = Object.values(t.findResources("AWS::EC2::Instance"));
      const count = data.kafka.brokerCount;
      assert.equal(nodes.length, count);
      const alarms = Object.values(
        t.findResources("AWS::CloudWatch::Alarm"),
      ).filter((a) => a.Properties.MetricName === "Ready");
      assert.equal(alarms.length, count);
      for (const alarm of alarms)
        assert.equal(alarm.Properties.TreatMissingData, "breaching");
      const seen = new Set();
      for (const node of nodes) {
        const parts = node.Properties.UserData["Fn::Base64"]["Fn::Join"][1];
        const script = parts
          .map((v: any) => (typeof v === "string" ? v : v.Ref))
          .join("");
        const id = Number(script.match(/NODE=(\d+)/)[1]);
        seen.add(id);
        assert.ok(script.includes("DISK_ID=Broker" + id + "Data"));
        assert.ok(script.includes("cloudformation signal-resource"));
        assert.equal(t.toJSON().Resources.KafkaReady.CreationPolicy.ResourceSignal.Count, 1);
        assert.ok(script.includes("VOLUME=Broker" + id + "Data"));
        assert.ok(
          script.includes(
            "HOST=broker" +
              id +
              ".qtxl-" +
              stage +
              "-fdt-kafka.retryagain.internal",
          ),
        );
        assert.ok(
          script.includes(
            "RF=" + count + "\nISR=" + (stage === "resilient" ? 2 : 1),
          ),
        );
        assert.ok(
          script.includes(
            "PARTITIONS=" +
              data.kafka.partitions +
              "\nRETENTION=" +
              data.kafka.retentionHours * 3600000,
          ),
        );
        assert.ok(script.includes("IDENTITY=BrokerIdentity"));
        assert.ok(script.includes("retryagain-health.timer"));
        assert.ok(Buffer.byteLength(script) < 15000);
        assert.doesNotMatch(script, /PRIVATE KEY|password=/);
        for (let i = 1; i <= count; i++)
          assert.ok(
            script.includes(
              i +
                "@broker" +
                i +
                ".qtxl-" +
                stage +
                "-fdt-kafka.retryagain.internal:9095",
            ),
          );
      }
      assert.equal(seen.size, count);
    },
  );
}
test("only the two execution workers receive SASL credentials and TLS trust", () => {
  const t = synth("runtime", config("runtime"));
  let workers = 0;
  for (const [id, task] of Object.entries(
    t.findResources("AWS::ECS::TaskDefinition"),
  )) {
    const container = task.Properties.ContainerDefinitions[0];
    const keys = container.Secrets.map((s: any) => s.Name)
      .filter((k: string) => k.startsWith("KAFKA_"))
      .sort();
    if (!/^(Executor|Scheduler)/.test(id)) {
      assert.deepEqual(keys, []);
      continue;
    }
    workers++;
    assert.deepEqual(keys, [
      "KAFKA_CA_BASE64",
      "KAFKA_PASSWORD",
      "KAFKA_USERNAME",
    ]);
    assert.ok(
      container.Environment.some(
        (e: any) =>
          e.Name === "KAFKA_SECURITY_PROTOCOL" && e.Value === "SASL_SSL",
      ),
    );
  }
  assert.equal(workers, 2);
});
test("Runtime dashboard, host isolation and HTTPS routing", () => {
  const c = config("runtime");
  const t = synth("runtime", c);
  t.resourceCountIs("AWS::CloudWatch::Dashboard", 1);
  t.resourceCountIs("Custom::CDKBucketDeployment", 0);
  t.resourceCountIs("AWS::S3::Bucket", 0);
  const task = t.toJSON().Resources.ManagementTask.Properties;
  assert.deepEqual(task.ContainerDefinitions.map((v: { Name: string }) => v.Name), [
    "Management", "Console",
  ]);
  assert.equal(task.Volumes, undefined);
  assert.match(JSON.stringify(task.ContainerDefinitions[1].Image), /ConsoleRepositoryUri/);
  assert.ok(JSON.stringify(task.ContainerDefinitions[1].Image).includes(":" + c.version));
  t.hasResourceProperties("AWS::ElasticLoadBalancingV2::Listener", {
    Protocol: "HTTPS",
    Port: 443,
  });
  t.hasResourceProperties("AWS::ElasticLoadBalancingV2::LoadBalancer", {
    Scheme: "internal",
  });
  const widgets = JSON.stringify(t.findResources("AWS::CloudWatch::Dashboard"));
  for (const metric of [
    "MemoryUtilization",
    "CPUUtilization",
    "TargetResponseTime",
    "UnHealthyHostCount",
    "HTTPCode_Target_5XX_Count",
  ])
    assert.ok(widgets.includes(metric));
  const rules = JSON.stringify(
    t.findResources("AWS::ElasticLoadBalancingV2::ListenerRule"),
  );
  assert.equal(rules.includes("/platform/*"), false);
  assert.equal(rules.includes("/transactions"), true);
  assert.equal(rules.includes("/management/*"), true);
  assert.equal(rules.includes("admin."), false);
  assert.ok(rules.includes("/assets/*"));
  for (const s of Object.values(t.findResources("AWS::ECS::Service"))) {
    assert.equal(
      s.Properties.DeploymentConfiguration.DeploymentCircuitBreaker.Rollback,
      true,
    );
    assert.equal(
      s.Properties.NetworkConfiguration.AwsvpcConfiguration.AssignPublicIp,
      "DISABLED",
    );
  }
  const r = parse("runtime", c);
  assert.equal(
    images(r).some((i) => i.name === "migrator"),
    true,
  );
  assert.throws(() => images(r, "bogus"));
  c.aws.accountId = "222233334444";
  assert.throws(() => parse("runtime", c));
});
test("migration task fails closed on placement and exit status", () => {
  assert.throws(() => verifyExit([], "Migrator"));
  assert.throws(() =>
    verifyExit(
      [{ containers: [{ name: "Migrator", exitCode: 1 }] }],
      "Migrator",
    ),
  );
  verifyExit([{ containers: [{ name: "Migrator", exitCode: 0 }] }], "Migrator");
  const t = synth("runtime", config("runtime"));
  t.hasResourceProperties("AWS::Lambda::Function", { PackageType: "Image" });
  for (const svc of Object.values(t.findResources("AWS::ECS::Service"))) {
    assert.equal(svc.Properties.DesiredCount, 1);
    assert.ok(
      svc.DependsOn.some((id: string) => id.startsWith("ApplyMigrations")),
    );
  }
});

test("Cognito settings reach only the console API for each runtime", () => {
  const c = config("runtime");
  c.auth.cognito = {
    issuer: "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Example",
    domain: "https://login.example.com",
    clientId: "example",
  };
  const t = synth("runtime", c);
  let found = 0;
  for (const task of Object.values(
    t.findResources("AWS::ECS::TaskDefinition"),
  )) {
    for (const container of task.Properties.ContainerDefinitions) {
      const vars = (container.Environment ?? []).filter((e: any) =>
        e.Name.startsWith("RETRYAGAIN_COGNITO_"),
      );
      if (vars.length) {
        found++;
        assert.equal(container.Name, "Management");
        assert.equal(vars.length, 3);
      }
    }
  }
  assert.equal(found, 1);
  assert.ok(
    JSON.stringify(t.toJSON()).includes(
      "connect-src 'self' https://login.example.com",
    ),
  );
  c.auth.cognito.domain = "https://login.example.com; unsafe";
  assert.throws(() => parse("runtime", c));
});

test("platform first install rejects samples, mismatched settings", () => {
  const p = parse("foundation", config("foundation"));
  const r = parse("runtime", config("runtime"));
  assert.equal(firstInstall(p, r).length, 3);
  for (const c of [p, r]) {
    c.aws.accountId = "123456789012";
    c.aws.accountName = "pilot";
  }
  if (r.ingress.mode === "cloudfront" || !r.dns)
    throw Error("Expected ALB fixture");
  r.ingress.hostedZoneId = "Z123456789012";
  r.ingress.certificateArn =
    "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012";
  r.dns.domainName = "retry.pilot.test";
  if ("managedPool" in r.auth) throw Error("Expected external auth");
  r.auth.issuer = "https://id.pilot.test";
  r.auth.jwks = r.auth.issuer + "/keys";
  assert.deepEqual(firstInstall(p, r), []);

  r.aws.accountName = "another";
  assert.equal(firstInstall(p, r).length, 1);
});
function pilot() {
  return config("pilot");
}
test("Domain-free pilot restricts viewers and routes authenticated requests to the private ALB", () => {
  const c = pilot();
  const t = synth("runtime", c);
  const one = (kind: string) => {
    const resources = Object.values(t.findResources("AWS::" + kind));
    assert.equal(resources.length, 1, kind);
    return resources[0].Properties;
  };
  t.resourceCountIs("AWS::Route53::RecordSet", 0);
  assert.equal(one("ElasticLoadBalancingV2::LoadBalancer").Scheme, "internal");
  assert.equal(one("ElasticLoadBalancingV2::Listener").Protocol, "HTTP");
  assert.deepEqual(one("EC2::SecurityGroup").SecurityGroupIngress, [
    {
      FromPort: 80,
      ToPort: 80,
      IpProtocol: "tcp",
      SourcePrefixListId: "pl-3b927c52",
    },
  ]);
  const acl = one("WAFv2::WebACL");
  assert.deepEqual(acl.DefaultAction, { Block: {} });
  assert.equal(acl.Scope, "CLOUDFRONT");
  assert.deepEqual(acl.Rules[0].Action, { Allow: {} });
  assert.deepEqual(one("WAFv2::IPSet").Addresses, c.ingress.allowedCidrs);
  const resources = t.toJSON().Resources;
  assert.ok(resources.ConsoleDistribution.DependsOn.includes("OriginReady"));
  assert.deepEqual(resources.OriginReady.Properties.Id, { "Fn::GetAtt": ["PrivateOrigin", "Id"] });
  const dist = one("CloudFront::Distribution").DistributionConfig;
  assert.ok(dist.WebACLId);
  assert.equal(dist.ViewerCertificate.CloudFrontDefaultCertificate, true);
  assert.ok(dist.Origins[0].VpcOriginConfig.VpcOriginId);
  assert.equal(
    one("CloudFront::VpcOrigin").VpcOriginEndpointConfig.OriginProtocolPolicy,
    "http-only",
  );
  const behavior = dist.DefaultCacheBehavior;
  assert.equal(behavior.ViewerProtocolPolicy, "https-only");
  assert.equal(behavior.AllowedMethods.length, 7);
  assert.equal(behavior.CachePolicyId, "4135ea2d-6df8-44a3-9df3-4b5a84be39ad");
  assert.equal(
    behavior.OriginRequestPolicyId,
    "b689b0a8-53d0-40ab-baf2-68738e2966ac",
  );
  assert.ok(t.toJSON().Outputs.ConsoleUrl);
  assert.ok(!JSON.stringify(t.toJSON()).includes("PublicSubnetIds"));
});
test("CloudFront rejects missing protection, custom DNS, unsupported regions", () => {
  const c = pilot();
  const invalid = (x: any) => assert.throws(() => parse("runtime", x));
  for (const override of [
    { enableWaf: false },
    { enableWaf: undefined },
    { allowedCidrs: [] },
    { allowedCidrs: ["0.0.0.0/0"] },
    { scheme: "internet-facing" },
  ])
    invalid({ ...c, ingress: { ...c.ingress, ...override } });
  invalid({ ...c, dns: { domainName: "pilot.test", wildcard: false } });
  invalid({ ...c, aws: { ...c.aws, region: "us-west-2" } });
});
test("Direct ALB defaults to internal and supports explicit public or legacy scheme", () => {
  const c = config("runtime");
  delete c.ingress.mode;
  for (const [choice, scheme] of [
    [{}, "internal"],
    [{ mode: "public-alb" }, "internet-facing"],
    [{ scheme: "internet-facing" }, "internet-facing"],
  ] as const) {
    const t = synth("runtime", {
      ...c,
      ingress: { ...c.ingress, ...choice },
    });
    t.hasResourceProperties("AWS::ElasticLoadBalancingV2::LoadBalancer", {
      Scheme: scheme,
    });
    t.hasResourceProperties("AWS::ElasticLoadBalancingV2::Listener", {
      Protocol: "HTTPS",
    });
    t.resourceCountIs("AWS::Route53::RecordSet", 1);
    t.resourceCountIs("AWS::CloudFront::Distribution", 0);
  }
  assert.throws(() =>
    parse("runtime", {
      ...c,
      ingress: { ...c.ingress, mode: "public-alb", scheme: "internal" },
    }),
  );
});
test("Generated console URL binds both login and logout to a public Cognito client", () => {
  const c = pilot();
  c.auth.cognito = {
    issuer: "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Example",
    domain: "https://login.example.com",
    createClient: true,
  };
  const t = synth("runtime", c);
  const url = t.toJSON().Outputs.ConsoleUrl.Value;
  const client = Object.values(
    t.findResources("AWS::Cognito::UserPoolClient"),
  )[0].Properties;
  assert.deepEqual(client.CallbackURLs, [url]);
  assert.deepEqual(client.LogoutURLs, [url]);
  assert.equal(client.GenerateSecret, false);
  assert.deepEqual(client.AllowedOAuthFlows, ["code"]);
  c.auth.cognito.clientId = "existing";
  assert.throws(() => parse("runtime", c));
});
test("Pilot preflight requires a real viewer address without requiring a hosted zone", () => {
  const issues = firstInstall(
    parse("foundation", config("foundation")),
    parse("runtime", pilot()),
  );
  assert.ok(issues.some((s) => s.includes("documentation IP")));
  assert.ok(!issues.some((s) => s.includes("hosted zone")));
});
test("Managed platform identity separates administrators from submitters", () => {
  const c = pilot();
  c.auth = {
    managedPool: { prefix: "retryagain-pilot-test", service: "BillingService" },
  };
  c.aws.bootstrapQualifier = "custom123";
  const t = synth("runtime", c);
  t.hasResourceProperties("AWS::Cognito::UserPool", {
    AdminCreateUserConfig: { AllowAdminCreateUserOnly: true },
    MfaConfiguration: "ON",
  });
  t.resourceCountIs("AWS::Cognito::UserPoolGroup", 2);
  t.resourceCountIs("AWS::Cognito::UserPoolClient", 2);
  t.hasResourceProperties("AWS::Cognito::UserPoolClient", {
    GenerateSecret: true,
    AllowedOAuthFlows: ["client_credentials"],
    AllowedOAuthScopes: ["retryagain/submit"],
  });
  t.hasResourceProperties("AWS::Cognito::UserPoolClient", {
    GenerateSecret: false,
    AllowedOAuthFlows: ["code"],
    CallbackURLs: [t.toJSON().Outputs.ConsoleUrl.Value],
  });
  const tasks = Object.values(
    t.findResources("AWS::ECS::TaskDefinition"),
  ).flatMap((t) => t.Properties.ContainerDefinitions);
  assert.deepEqual(
    tasks
      .filter((t) =>
        t.Environment?.some(
          (v: any) => v.Name === "RETRYAGAIN_COGNITO_SENDER_SERVICE",
        ),
      )
      .map((t) => t.Name),
    ["Receiver"],
  );
  assert.deepEqual(
    tasks
      .filter((t) =>
        t.Environment?.some(
          (v: any) => v.Name === "RETRYAGAIN_COGNITO_CLIENT_ID",
        ),
      )
      .map((t) => t.Name),
    ["Management"],
  );
  assert.ok(
    JSON.stringify(t.toJSON()).includes("/cdk-bootstrap/custom123/version"),
  );
  assert.ok(!JSON.stringify(t.toJSON().Outputs).includes("ClientSecret"));
  const p = config("foundation");
  assert.ok(
    firstInstall(parse("foundation", p), parse("runtime", c)).some((i) =>
      i.includes("Align"),
    ),
  );
});

test("Optional ingestion and bulk services have dedicated logins and matching repositories", () => {
  const p = config("foundation");
  p.kafka.enableWorkers = true;
  const r = config("runtime");
  r.ingressService = "BillingService";
  for (const key of ["kafkaReceiver", "bulkRetryWorker"])
    r.services[key] = { ...r.services.executor, enabled: true };
  const base = synth("foundation", p);
  const app = synth("runtime", r);
  base.resourceCountIs("AWS::ECR::Repository", 9);
  app.resourceCountIs("AWS::ECS::Service", 6);
  const keys = published(base);
  for (const key of references(app)) assert.ok(keys.includes(key), key);
  for (const name of ["Receiver", "KafkaReceiver", "BulkRetryWorker"]) {
    const task =
      app.toJSON().Resources[name + "Task"].Properties.ContainerDefinitions;
    const env = task[0].Environment;
    assert.ok(
      env.some(
        (e: any) =>
          e.Name === "KAFKA_SECURITY_PROTOCOL" && e.Value === "SASL_SSL",
      ),
    );
    assert.ok(
      env.some(
        (e: any) =>
          e.Name === "KAFKA_INGRESS_SERVICE" && e.Value === "BillingService",
      ),
    );
    assert.ok(keys.some((k) => k.endsWith("/" + name + "KafkaSecretArn")));
  }
});

const source = JSON.parse(readFileSync("config.json", "utf8"));
test("a pod and valid account are required for account-bound synthesis", () => {
  for (const pod of [
    undefined,
    "",
    "Bad",
    "a/b",
    "alpha--one",
    "alpha-",
    "a".repeat(16),
  ])
    assert.throws(() => platform(source, pod, undefined));
  assert.throws(() => platform(source, "alpha", "123"));
  assert.equal(
    platform(source, "alpha", undefined).foundation.aws.accountId,
    "111122223333",
  );
  assert.equal(
    platform(source, "alpha", "123456789012").runtime.aws.accountId,
    "123456789012",
  );
});
test("two pods use independent names, roles, and Parameter Store paths", () => {
  for (const pod of ["alpha", "beta"]) {
    const c = platform(source, pod, undefined);
    const f = stackName(pod, "foundation"),
      r = stackName(pod, "runtime");
    assert.equal(f, `qtxl-${pod}-foundation`);
    assert.equal(r, `qtxl-${pod}-runtime`);
    const foundation = Template.fromStack(
      new FoundationStack(new App({ context }), f, c.foundation),
    );
    const runtime = Template.fromStack(
      new RuntimeStack(new App({ context }), r, c.runtime),
    );
    const prefix = `qtxl-${pod}-fdt`;
    foundation.hasResourceProperties("AWS::RDS::DBInstance", {
      DBInstanceIdentifier: prefix + "-postgres",
    });
    runtime.hasResourceProperties("AWS::ECS::Service", {
      ServiceName: `qtxl-${pod}-rt-receiver`,
    });
    for (const role of Object.values(
      foundation.findResources("AWS::IAM::Role"),
    ))
      assert.ok(role.Properties.RoleName.startsWith(prefix + "-"));
    assert.ok(references(runtime).length > 0);
    for (const ref of references(runtime)) {
      assert.ok(ref.startsWith("/" + prefix + "/"));
      assert.ok(published(foundation).includes(ref));
    }
  }
});
test("a runtime release leaves the foundation template unchanged", () => {
  const render = (version: string) =>
    synth(
      "foundation",
      platform(source, "alpha", undefined, version).foundation,
    ).toJSON();
  assert.deepEqual(
    render("20261230_0000_123abcd"),
    render("20261231_1234_abcd123"),
  );
});

test("one immutable version selects every runtime image including the archive Lambda", () => {
  const settings = config("runtime");
  for (const version of [
    "",
    "latest",
    "20261230_1400",
    "20261230_1400_bad/tag",
  ])
    assert.throws(() => parse("runtime", { ...settings, version }));
  const runtime = parse("runtime", settings);
  const tags = images(runtime);
  assert.deepEqual(tags.map((i) => i.name).sort(), [
    "archive",
    "console",
    "executor",
    "management",
    "migrator",
    "receiver",
    "scheduler",
  ]);
  assert.ok(tags.every((i) => i.tag === runtime.version));
  const template = synth("runtime", settings);
  const resources = template.toJSON().Resources;
  const archive = resources.Archive;
  assert.equal(archive.Properties.PackageType, "Image");
  assert.ok(archive.DependsOn.includes("ApplyMigrations"));
  assert.ok(
    JSON.stringify(archive.Properties.Code.ImageUri).includes(
      ":" + runtime.version,
    ),
  );
  assert.ok(!resources.ArchiveService && !resources.ArchiveTask);
  const grants = Object.values(template.findResources("AWS::IAM::Policy"))
    .flatMap((role) => role.Properties.PolicyDocument.Statement)
    .filter((rule) => JSON.stringify(rule.Action).includes("scheduler:CreateSchedule"));
  assert.equal(grants.length, 1);
  assert.equal(grants[0].Resource.length, 2);
  const schedules = JSON.stringify(grants[0].Resource);
  assert.ok(schedules.includes("default/qtxl-" + runtime.pod + "-rt-archive-purge"));
  assert.ok(!schedules.includes("*"));
  const jobs = resources.ApplyMigrations.Properties.Definitions.map(
    (job: { Name: string }) => job.Name,
  );
  assert.deepEqual(jobs, ["DatabaseSetup", "Migrator"]);
  for (const [id, task] of Object.entries(
    template.findResources("AWS::ECS::TaskDefinition"),
  )) {
    const app = task.Properties.ContainerDefinitions[0];
    assert.ok(JSON.stringify(app.Image).includes(":" + runtime.version));
    assert.equal(
      JSON.stringify(app.Secrets).includes("DatabaseOwnerSecretArn"),
      id === "DatabaseSetupTask",
    );
  }
});
test("imported databases never receive owner setup or managed grants", () => {
  const template = synth("runtime", {
    ...config("runtime"),
    managedDatabase: false,
  });
  const resources = template.toJSON().Resources;
  assert.equal(resources.DatabaseSetupTask, undefined);
  assert.equal(resources.ApplyMigrations.Properties.Definitions.length, 1);
  assert.doesNotMatch(
    JSON.stringify(template.toJSON()),
    /DatabaseOwnerSecretArn|APPLY_APP_GRANTS/,
  );
});
