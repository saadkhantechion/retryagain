import { read } from "./parameters";
import { Fn, Stack, aws_ec2 as ec2 } from "aws-cdk-lib";
import { Settings } from "./config";
export function network(stack: Stack, c: Settings) {
  const spec = c.network;
  const count =
    spec.mode === "existing" ? spec.zones.length : spec.availabilityZones;
  const zones = stack.availabilityZones;
  const vpc =
    spec.mode === "shared"
      ? sharedNetwork(stack, spec.parameterPrefix, count)
      : spec.mode === "existing"
        ? ec2.Vpc.fromVpcAttributes(stack, "ExistingVpc", {
            vpcId: spec.vpcId,
            availabilityZones: zones,
            privateSubnetRouteTableIds: spec.zones.map(
              (z) => z.privateRouteTable,
            ),
            isolatedSubnetRouteTableIds: spec.zones.map(
              (z) => z.isolatedRouteTable,
            ),
            privateSubnetIds: spec.zones.map((z) => z.privateSubnet),
            isolatedSubnetIds: spec.zones.map((z) => z.isolatedSubnet),
          })
        : new ec2.Vpc(stack, "Network", {
            availabilityZones: zones,
            ipAddresses: ec2.IpAddresses.cidr(spec.cidr),
            natGateways: spec.natGateways,
            subnetConfiguration: [
              {
                name: "Public",
                subnetType: ec2.SubnetType.PUBLIC,
                cidrMask: 24,
                mapPublicIpOnLaunch: false,
              },
              {
                name: "Tasks",
                subnetType: ec2.SubnetType.PRIVATE_WITH_EGRESS,
                cidrMask: 20,
              },
              {
                name: "Data",
                subnetType: ec2.SubnetType.PRIVATE_ISOLATED,
                cidrMask: 24,
              },
            ],
          });
  const services = new ec2.SecurityGroup(stack, "Services", {
    vpc,
    description: "Fargate APIs and migration tasks",
  });
  const workers =
    c.component === "platform"
      ? undefined
      : new ec2.SecurityGroup(stack, "Workers", {
          vpc,
          description: "Fargate scheduler and executor",
        });
  const dbClient =
    spec.mode === "shared"
      ? read(stack, spec.parameterPrefix + "/DatabaseClientGroupId")
      : c.component === "platform"
        ? new ec2.SecurityGroup(stack, "DatabaseClient", {
            vpc,
            description: "SaaS tenant database clients",
          }).securityGroupId
        : undefined;
  return { vpc, services, workers, dbClient };
}
export type Network = ReturnType<typeof network>;

function sharedNetwork(stack: Stack, prefix: string, count: number) {
  const items = (key: string) =>
    Fn.split(",", read(stack, prefix + "/" + key), count);
  return ec2.Vpc.fromVpcAttributes(stack, "SharedNetwork", {
    vpcId: read(stack, prefix + "/VpcId"),
    availabilityZones: items("Zones"),
    privateSubnetIds: items("TaskSubnetIds"),
    privateSubnetRouteTableIds: items("PrivateRouteTables"),
  });
}
