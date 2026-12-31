import { resourcePrefix } from "../../common/names";
import {
  Stack,
  RemovalPolicy,
  CfnOutput,
  CfnWaitCondition,
  aws_ec2 as ec2,
  aws_iam as iam,
  aws_route53 as dns,
  CfnParameter,
  Duration,
  aws_cloudwatch as cw,
} from "aws-cdk-lib";
import { Network } from "./network";
import { Settings } from "../../common/config";
import { aws_secretsmanager as sm } from "aws-cdk-lib";
import { bootstrap } from "./bootstrap";

export function kafka(stack: Stack, c: Settings, n: Network) {
  const spec = c.kafka;
  if (!spec || !n.workers) throw Error("Kafka requires a worker network");
  if (spec.mode === "existing") return spec;
  const protectData = c.protectData;
  const group = new ec2.SecurityGroup(stack, "BrokerGroup", {
    vpc: n.vpc,
    allowAllOutbound: false,
  });
  group.addIngressRule(n.workers, ec2.Port.tcp(9094), "Execution clients");
  group.addIngressRule(
    group,
    ec2.Port.tcpRange(9094, 9095),
    "Replication and KRaft quorum",
  );
  group.addEgressRule(group, ec2.Port.tcpRange(9094, 9095));
  group.addEgressRule(
    ec2.Peer.anyIpv4(),
    ec2.Port.tcp(443),
    "SSM and HTTPS package access",
  );
  const zone = new dns.PrivateHostedZone(stack, "BrokerZone", {
    vpc: n.vpc,
    zoneName:
      resourcePrefix(c.pod, "foundation") + "-kafka.retryagain.internal",
  });
  // Empty until the first broker publishes credentials with the cluster trust anchor.
  function secret(id: string) {
    const resource = new sm.CfnSecret(stack, id);
    resource.applyRemovalPolicy(
      protectData ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY,
    );
    return resource.ref;
  }
  const workerLogins = spec.enableWorkers
    ? {
        KafkaReceiver: secret("IngressLogin"),
        BulkRetryWorker: secret("BulkLogin"),
        Receiver: secret("PublisherLogin"),
      }
    : undefined;
  if (workerLogins)
    group.addIngressRule(n.services, ec2.Port.tcp(9094), "Ingress publisher");
  const identity = secret("BrokerIdentity");
  const producerSecretArn = secret("ProducerLogin");
  const consumerSecretArn = secret("ConsumerLogin");
  // A signal on the instance itself would deadlock its volume attachment and DNS.
  const ready = new CfnWaitCondition(stack, "KafkaReady", {});
  ready.cfnOptions.creationPolicy = {
    resourceSignal: { count: 1, timeout: "PT25M" },
  };
  function profileFor(primary: boolean) {
    const role = new iam.Role(stack, primary ? "BrokerRole" : "ReplicaRole", {
      assumedBy: new iam.ServicePrincipal("ec2.amazonaws.com"),
      managedPolicies: [
        iam.ManagedPolicy.fromAwsManagedPolicyName(
          "AmazonSSMManagedInstanceCore",
        ),
      ],
    });
    role.addToPolicy(
      new iam.PolicyStatement({
        actions: primary
          ? [
              "secretsmanager:GetSecretValue",
              "secretsmanager:DescribeSecret",
              "secretsmanager:PutSecretValue",
            ]
          : ["secretsmanager:GetSecretValue"],
        resources: primary
          ? [
              identity,
              producerSecretArn,
              consumerSecretArn,
              ...Object.values(workerLogins ?? {}),
            ]
          : [identity, ...Object.values(workerLogins ?? {})],
      }),
    );
    role.addToPolicy(
      new iam.PolicyStatement({
        actions: ["cloudwatch:PutMetricData"],
        resources: ["*"],
        conditions: {
          StringEquals: { "cloudwatch:namespace": "RetryAgain/Kafka" },
        },
      }),
    );
    role.addToPolicy(
      new iam.PolicyStatement({
        actions: [
          "cloudformation:DescribeStacks",
          ...(primary ? ["cloudformation:SignalResource"] : []),
        ],
        resources: [stack.stackId],
      }),
    );
    role.addToPolicy(
      new iam.PolicyStatement({
        actions: ["ec2:DescribeVolumes"],
        resources: ["*"],
        conditions: { StringEquals: { "aws:RequestedRegion": c.aws.region } },
      }),
    );
    return new iam.CfnInstanceProfile(
      stack,
      primary ? "BrokerProfile" : "ReplicaProfile",
      { roles: [role.roleName] },
    );
  }
  const primary = profileFor(true);
  const replicas = spec.brokerCount > 1 ? profileFor(false) : primary;
  const hosts = Array.from(
    { length: spec.brokerCount },
    (_, i) =>
      "broker" +
      (i + 1) +
      "." +
      resourcePrefix(c.pod, "foundation") +
      "-kafka.retryagain.internal",
  );
  const image = new CfnParameter(stack, "BrokerAmi", {
    type: "AWS::SSM::Parameter::Value<AWS::EC2::Image::Id>",
    default:
      "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64",
  }).valueAsString;
  const brokers = n.vpc.privateSubnets
    .slice(0, spec.brokerCount)
    .map((subnet, i) => {
      const id = "Broker" + (i + 1);
      const instance = new ec2.CfnInstance(stack, id, {
        imageId: image,
        instanceType: spec.instanceType,
        iamInstanceProfile: (i === 0 ? primary : replicas).ref,
        networkInterfaces: [
          {
            deviceIndex: "0",
            subnetId: subnet.subnetId,
            associatePublicIpAddress: false,
            groupSet: [group.securityGroupId],
          },
        ],
        metadataOptions: { httpTokens: "required", httpPutResponseHopLimit: 1 },
        blockDeviceMappings: [
          {
            deviceName: "/dev/xvda",
            ebs: {
              volumeSize: 20,
              volumeType: "gp3",
              encrypted: true,
              deleteOnTermination: true,
            },
          },
        ],
        tags: [
          {
            key: "Name",
            value: resourcePrefix(c.pod, "foundation") + "-" + id,
          },
        ],
      });
      const data = new ec2.CfnVolume(stack, id + "Data", {
        // The persistent disk must not depend on the replaceable EC2 instance.
        availabilityZone:
          c.network.mode === "existing"
            ? new CfnParameter(stack, id + "Zone", {
                type: "AWS::EC2::AvailabilityZone::Name",
                default: subnet.availabilityZone,
                allowedValues: [subnet.availabilityZone],
              }).valueAsString
            : subnet.availabilityZone,
        encrypted: true,
        volumeType: spec.storageType,
        size: spec.storageGb,
      });
      data.applyRemovalPolicy(
        protectData ? RemovalPolicy.RETAIN : RemovalPolicy.DESTROY,
      );
      const label = resourcePrefix(c.pod, "foundation") + "-" + id;
      instance.userData = bootstrap({
        REGION: c.aws.region,
        NODE: i + 1,
        VOLUME: data.ref,
        STACK_ID: stack.stackId,
        DISK_ID: stack.getLogicalId(data),
        READY_ID: stack.getLogicalId(ready),
        ...(workerLogins
          ? {
              INGRESS_ARN: workerLogins.KafkaReceiver,
              BULK_ARN: workerLogins.BulkRetryWorker,
              PUBLISHER_ARN: workerLogins.Receiver,
            }
          : {}),
        LABEL: label,
        IDENTITY: identity,
        PRODUCER_ARN: producerSecretArn,
        CONSUMER_ARN: consumerSecretArn,
        HOST: hosts[i],
        SAN: hosts.map((h) => "DNS:" + h).join(","),
        VOTERS: hosts.map((h, j) => j + 1 + "@" + h + ":9095").join(","),
        RF: spec.replicationFactor,
        ISR: Math.floor(spec.replicationFactor / 2) + 1,
        PARTITIONS: spec.partitions,
        RETENTION: spec.retentionHours * 3600000,
      });
      new cw.CfnAlarm(stack, id + "Readiness", {
        namespace: "RetryAgain/Kafka",
        metricName: "Ready",
        dimensions: [{ name: "Broker", value: label }],
        statistic: "Maximum",
        period: 60,
        evaluationPeriods: 5,
        threshold: 1,
        comparisonOperator: "LessThanThreshold",
        treatMissingData: "breaching",
      });
      const attachment = new ec2.CfnVolumeAttachment(stack, id + "Attachment", {
        instanceId: instance.ref,
        volumeId: data.ref,
        device: "/dev/sdf",
      });
      ready.addResourceDependency(attachment);
      new dns.ARecord(stack, id + "Address", {
        zone,
        ttl: Duration.seconds(60),
        recordName: "broker" + (i + 1),
        target: dns.RecordTarget.fromIpAddresses(instance.attrPrivateIp),
      });
      new cw.CfnAlarm(stack, id + "Health", {
        namespace: "AWS/EC2",
        metricName: "StatusCheckFailed",
        dimensions: [{ name: "InstanceId", value: instance.ref }],
        period: 60,
        evaluationPeriods: 2,
        statistic: "Maximum",
        threshold: 1,
        comparisonOperator: "GreaterThanOrEqualToThreshold",
      });
      new CfnOutput(stack, id + "InstanceId", { value: instance.ref });
      new CfnOutput(stack, id + "VolumeId", { value: data.ref });
      return { host: hosts[i], port: 9094 };
    });
  return {
    brokers,
    workerLogins,
    producerSecretArn,
    consumerSecretArn,
  };
}
