import { test } from "node:test";
import assert from "node:assert/strict";
import { App } from "aws-cdk-lib";
import { Template } from "aws-cdk-lib/assertions";
import { readFileSync } from "node:fs";
import { Component, Layer, parse } from "../common/config";
import { root } from "../common/app";
import { PrerequisiteStack } from "../common/stack";
import { RuntimeStack } from "../common/runtime";
import { verify } from "../common/deploy";
const context = JSON.parse(readFileSync("cdk.json", "utf8")).context;
function config(component: Component, layer: Layer, stage = "dev") {
  return JSON.parse(
    readFileSync(
      root(component) + "/" + layer + "/config/" + stage + ".json",
      "utf8",
    ),
  );
}
function synth(component: Component, layer: Layer, data: unknown) {
  const c = parse(component, layer, data);
  const app = new App({ context });
  const stack =
    "network" in c
      ? new PrerequisiteStack(app, "Test", c)
      : new RuntimeStack(app, "Test", c, "test/console");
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
    .filter((s): s is string => !!s?.startsWith("/retryagain/"));
}
for (const stage of ["dev", "prod"]) {
  test("Self-contained infrastructure " + stage, () => {
    const p = synth(
      "onprem",
      "prerequisite",
      config("onprem", "prerequisite", stage),
    );
    const r = synth("onprem", "runtime", config("onprem", "runtime", stage));
    p.resourceCountIs("AWS::EC2::VPC", 1);
    p.resourceCountIs("AWS::RDS::DBInstance", 1);
    p.resourceCountIs("AWS::EC2::Instance", stage === "prod" ? 3 : 1);
    p.resourceCountIs("AWS::ECR::Repository", 6);
    r.resourceCountIs("AWS::ECS::Service", 5);
    r.resourceCountIs("AWS::ECS::TaskDefinition", 6);
    assert.deepEqual(references(p), []);
    for (const key of references(r)) assert.ok(published(p).includes(key));
  });
}
test("active sizing, service selection, image tag and scaling come from JSON", () => {
  const c = config("onprem", "runtime");
  c.startServices = true;
  c.services.scheduler.enabled = false;
  c.console.enabled = false;
  Object.assign(c.services.executor, {
    cpu: 2048,
    memoryMb: 6144,
    imageTag: "custom",
    desiredCount: 3,
    maxCount: 7,
  });
  const t = synth("onprem", "runtime", c);
  t.resourceCountIs("AWS::ECS::Service", 4);
  t.resourceCountIs("AWS::S3::Bucket", 0);
  t.hasResourceProperties("AWS::ECS::TaskDefinition", {
    Cpu: "2048",
    Memory: "6144",
  });
  t.hasResourceProperties("AWS::ECS::Service", { DesiredCount: 3 });
  t.hasResourceProperties("AWS::ApplicationAutoScaling::ScalableTarget", {
    MaxCapacity: 7,
  });
  assert.match(JSON.stringify(t.toJSON()), /:custom/);
});
test("custom instance sizes, storage and topic settings take effect", () => {
  const c = config("onprem", "prerequisite");
  Object.assign(c.postgres, {
    instanceType: "db.m6g.large",
    allocatedStorageGb: 60,
  });
  Object.assign(c.kafka, {
    instanceType: "m6i.xlarge",
    storageGb: 121,
    partitions: 9,
  });
  const t = synth("onprem", "prerequisite", c);
  t.hasResourceProperties("AWS::RDS::DBInstance", {
    DBInstanceClass: "db.m6g.large",
    AllocatedStorage: "60",
  });
  t.hasResourceProperties("AWS::EC2::Instance", { InstanceType: "m6i.xlarge" });
  t.hasResourceProperties("AWS::EC2::Volume", { Size: 121 });
  assert.match(JSON.stringify(t.toJSON()), /partitions.*9/);
});
test("reject incomplete profiles", () => {
  const p = config("onprem", "prerequisite"),
    r = config("onprem", "runtime");
  assert.throws(() =>
    parse("onprem", "prerequisite", { ...p, kafka: undefined }),
  );
  assert.throws(() =>
    parse("onprem", "runtime", { ...r, migration: undefined }),
  );
  assert.throws(() => parse("onprem", "runtime", { ...r, services: {} }));
  assert.throws(() => parse("onprem", "runtime", { ...r, component: "other" }));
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
for (const stage of ["dev", "prod"]) {
  test(
    "Kafka bootstrap binds each " +
      stage +
      " node to its own EBS volume and quorum",
    () => {
      const data = config("onprem", "prerequisite", stage);
      const t = synth("onprem", "prerequisite", data);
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
        assert.ok(script.includes("VOLUME=Broker" + id + "Data"));
        assert.ok(
          script.includes(
            "HOST=broker" + id + ".kafka." + stage + ".retryagain.internal",
          ),
        );
        assert.ok(
          script.includes(
            "RF=" + count + "\nISR=" + (stage === "prod" ? 2 : 1),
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
                ".kafka." +
                stage +
                ".retryagain.internal:9095",
            ),
          );
      }
      assert.equal(seen.size, count);
    },
  );
}
test("only the two execution workers receive SASL credentials and TLS trust", () => {
  const t = synth("onprem", "runtime", config("onprem", "runtime"));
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
import { images, migrationNetwork, verifyExit } from "../common/release";
for (const component of ["onprem"] as const) {
  test(component + " dashboard, host isolation and HTTPS routing", () => {
    const c = config(component, "runtime");
    const t = synth(component, "runtime", c);
    t.resourceCountIs("AWS::CloudWatch::Dashboard", 1);
    t.resourceCountIs("Custom::CDKBucketDeployment", 1);
    t.hasResourceProperties("AWS::ElasticLoadBalancingV2::Listener", {
      Protocol: "HTTPS",
      Port: 443,
    });
    t.hasResourceProperties("AWS::ElasticLoadBalancingV2::LoadBalancer", {
      Scheme: component === "onprem" ? "internal" : "internet-facing",
    });
    const widgets = JSON.stringify(
      t.findResources("AWS::CloudWatch::Dashboard"),
    );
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
    assert.equal(rules.includes("admin."), component !== "onprem");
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
    const r = parse(component, "runtime", c);
    assert.equal(
      images(r).some((i) => i.name === "migrator"),
      true,
    );
    assert.throws(() => images(r, "bogus"));
    c.aws.accountId = "222233334444";
    assert.throws(() => parse(component, "runtime", c));
  });
}
test("migration task fails closed on placement and exit status", () => {
  assert.throws(() => migrationNetwork({}));
  assert.equal(
    migrationNetwork({
      MigrationSubnets: "subnet-1234,subnet-2345",
      MigrationSecurityGroup: "sg-1234",
    }).awsvpcConfiguration.assignPublicIp,
    "DISABLED",
  );
  assert.throws(() => verifyExit([]));
  assert.throws(() =>
    verifyExit([{ containers: [{ name: "Migrator", exitCode: 1 }] }]),
  );
  verifyExit([{ containers: [{ name: "Migrator", exitCode: 0 }] }]);
});

test("Cognito settings reach only the console API for each runtime", () => {
  for (const component of ["onprem"] as const) {
    const c = config(component, "runtime");
    c.auth.cognito = {
      issuer: "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_Example",
      domain: "https://login.example.com",
      clientId: "example",
    };
    const t = synth(component, "runtime", c);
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
    assert.throws(() => parse(component, "runtime", c));
  }
});

import { firstInstall } from "../preflight";
test("OnPrem first install rejects samples, mismatched profiles and early startup", () => {
  const p = parse("onprem", "prerequisite", config("onprem", "prerequisite"));
  const r = parse("onprem", "runtime", config("onprem", "runtime"));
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
  r.startServices = true;
  assert.equal(firstInstall(p, r).length, 1);
  r.aws.accountName = "another";
  assert.equal(firstInstall(p, r).length, 2);
});
function pilot() {
  return JSON.parse(
    readFileSync("runtime/config/cloudfront.example.json", "utf8"),
  );
}
test("Domain-free pilot restricts viewers and routes authenticated requests to the private ALB", () => {
  const c = pilot();
  const t = synth("onprem", "runtime", c);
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
  const invalid = (x: any) =>
    assert.throws(() => parse("onprem", "runtime", x));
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
  const c = config("onprem", "runtime");
  delete c.ingress.mode;
  for (const [choice, scheme] of [
    [{}, "internal"],
    [{ mode: "public-alb" }, "internet-facing"],
    [{ scheme: "internet-facing" }, "internet-facing"],
  ] as const) {
    const t = synth("onprem", "runtime", {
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
    parse("onprem", "runtime", {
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
  const t = synth("onprem", "runtime", c);
  const url = t.toJSON().Outputs.ConsoleUrl.Value;
  const client = Object.values(
    t.findResources("AWS::Cognito::UserPoolClient"),
  )[0].Properties;
  assert.deepEqual(client.CallbackURLs, [url]);
  assert.deepEqual(client.LogoutURLs, [url]);
  assert.equal(client.GenerateSecret, false);
  assert.deepEqual(client.AllowedOAuthFlows, ["code"]);
  c.auth.cognito.clientId = "existing";
  assert.throws(() => parse("onprem", "runtime", c));
});
test("Pilot preflight requires a real viewer address without requiring a hosted zone", () => {
  const issues = firstInstall(
    parse("onprem", "prerequisite", config("onprem", "prerequisite")),
    parse("onprem", "runtime", pilot()),
  );
  assert.ok(issues.some((s) => s.includes("documentation IP")));
  assert.ok(!issues.some((s) => s.includes("hosted zone")));
});
test("Managed OnPrem identity separates administrators from submitters", () => {
  const c = pilot();
  c.auth = {
    managedPool: { prefix: "retryagain-pilot-test", service: "BillingService" },
  };
  c.aws.bootstrapQualifier = "raonprem1";
  const t = synth("onprem", "runtime", c);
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
    JSON.stringify(t.toJSON()).includes("/cdk-bootstrap/raonprem1/version"),
  );
  assert.ok(!JSON.stringify(t.toJSON().Outputs).includes("ClientSecret"));
  const p = config("onprem", "prerequisite");
  assert.ok(
    firstInstall(
      parse("onprem", "prerequisite", p),
      parse("onprem", "runtime", c),
    ).some((i) => i.includes("Align")),
  );
});

test("Optional ingestion and bulk services have dedicated logins and matching repositories", () => {
  const p = config("onprem", "prerequisite");
  p.kafka.enableWorkers = true;
  const r = config("onprem", "runtime");
  r.ingressService = "BillingService";
  for (const key of ["kafkaReceiver", "bulkRetryWorker"])
    r.services[key] = { ...r.services.executor, enabled: true };
  const base = synth("onprem", "prerequisite", p);
  const app = synth("onprem", "runtime", r);
  base.resourceCountIs("AWS::ECR::Repository", 8);
  app.resourceCountIs("AWS::ECS::Service", 7);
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
