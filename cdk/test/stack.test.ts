import { test } from "node:test";
import assert from "node:assert/strict";
import { App } from "aws-cdk-lib";
import { Template } from "aws-cdk-lib/assertions";
import { readFileSync } from "node:fs";
import { parse, loadConfig } from "../common/config";
import { PrerequisiteStack } from "../common/stack";

const existing = JSON.parse(
  readFileSync("prerequisite/config/existing.example.json", "utf8"),
);
const context = JSON.parse(readFileSync("cdk.json", "utf8")).context;
function synth(input: unknown) {
  const stack = new PrerequisiteStack(
    new App({ context }),
    "TestPrerequisites",
    parse("onprem", "prerequisite", input),
  );
  return { stack, template: Template.fromStack(stack) };
}
for (const stage of ["dev", "prod"]) {
  const prod = stage === "prod";
  for (let mask = 0; mask < 8; mask++) {
    const vpc = !!(mask & 1),
      db = !!(mask & 2),
      kafka = !!(mask & 4);
    test(
      stage + " imports vpc=" + vpc + ", postgres=" + db + ", kafka=" + kafka,
      () => {
        const defaults = loadConfig(
          "onprem",
          "prerequisite",
          "prerequisite/config/" + stage + ".json",
        );
        const { stack, template: t } = synth({
          ...defaults,
          network: vpc ? existing.network : defaults.network,
          postgres: db ? existing.postgres : defaults.postgres,
          kafka: kafka ? existing.kafka : defaults.kafka,
        });
        const brokers = kafka ? 0 : prod ? 3 : 1;
        assert.equal(stack.terminationProtection, prod);
        t.resourceCountIs("AWS::EC2::VPC", vpc ? 0 : 1);
        t.resourceCountIs("AWS::EC2::NatGateway", vpc ? 0 : prod ? 3 : 1);
        t.resourceCountIs("AWS::RDS::DBInstance", db ? 0 : 1);
        t.resourceCountIs("AWS::EC2::Instance", brokers);
        t.resourceCountIs("AWS::EC2::Volume", brokers);
        t.resourceCountIs("AWS::EC2::VolumeAttachment", brokers);
        t.resourceCountIs("AWS::Route53::RecordSet", brokers);
        t.resourceCountIs(
          "AWS::SecretsManager::Secret",
          (db ? 0 : 2) + (kafka ? 0 : 3),
        );
        t.resourceCountIs("AWS::ECR::Repository", 6);
        t.resourceCountIs("AWS::ECS::Service", 0);
        const outputs = t.toJSON().Outputs;
        assert.equal(outputs.ContractVersion.Value, "1");
        assert.ok(!outputs.PlatformTaskRoleArn);
        if (vpc) assert.equal(outputs.VpcId.Value, existing.network!.vpcId);
        if (db) {
          assert.equal(outputs.PostgresHost.Value, existing.postgres!.host);
          assert.equal(
            outputs.MigrationSecretArn.Value,
            existing.postgres!.migrationSecretArn,
          );
          assert.ok(!outputs.DatabaseOwnerSecretArn);
        } else
          t.hasResource("AWS::RDS::DBInstance", {
            DeletionPolicy: prod ? "Snapshot" : "Delete",
            Properties: {
              ManageMasterUserPassword: true,
              PubliclyAccessible: false,
              StorageEncrypted: true,
              MultiAZ: prod,
              DeletionProtection: prod,
            },
          });
        if (kafka)
          assert.equal(
            outputs.KafkaBootstrapServers.Value,
            existing.kafka.brokers
              .map((b: { host: string; port: number }) => b.host + ":" + b.port)
              .join(","),
          );
        const subnets = new Set();
        for (const node of Object.values(
          t.findResources("AWS::EC2::Instance"),
        )) {
          const p = node.Properties;
          assert.equal(p.NetworkInterfaces[0].AssociatePublicIpAddress, false);
          assert.equal(p.MetadataOptions.HttpTokens, "required");
          assert.equal(p.BlockDeviceMappings[0].Ebs.Encrypted, true);
          subnets.add(JSON.stringify(p.NetworkInterfaces[0].SubnetId));
        }
        assert.equal(subnets.size, brokers);
        for (const disk of Object.values(t.findResources("AWS::EC2::Volume"))) {
          assert.equal(disk.Properties.Encrypted, true);
          assert.equal(disk.DeletionPolicy, prod ? "Retain" : "Delete");
        }
        for (const resource of Object.values(
          t.findResources("AWS::EC2::SecurityGroupIngress"),
        )) {
          const rule = resource.Properties;
          assert.ok(rule.SourceSecurityGroupId);
          assert.ok([5432, 9094].includes(rule.FromPort));
          if (rule.ToPort === 9095)
            assert.deepEqual(rule.SourceSecurityGroupId, rule.GroupId);
        }
        for (const component of [
          "Migrator",
          "Receiver",
          "Management",
          "Archive",
          "Scheduler",
          "Executor",
        ]) {
          const policy = Object.entries(
            t.findResources("AWS::IAM::Policy"),
          ).find(([name]) => name.startsWith(component + "Execution"))![1];
          const statements = policy.Properties.PolicyDocument.Statement;
          const secrets = statements.filter(
            (s: any) => s.Action === "secretsmanager:GetSecretValue",
          );
          assert.equal(secrets.length, 1);
          const expected = [
            outputs[
              component === "Migrator"
                ? "MigrationSecretArn"
                : "ApplicationSecretArn"
            ].Value,
          ];
          if (component === "Executor")
            expected.push(outputs.KafkaConsumerSecretArn.Value);
          if (component === "Scheduler")
            expected.push(outputs.KafkaProducerSecretArn.Value);
          const sorted = (xs: unknown[]) =>
            xs.map((x) => JSON.stringify(x)).sort();
          assert.deepEqual(
            sorted([secrets[0].Resource].flat()),
            sorted(expected),
          );
        }
      },
    );
  }
}
