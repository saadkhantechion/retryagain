import { Fn, Stack, aws_ec2 as ec2 } from "aws-cdk-lib";
import { Settings } from "../../common/config";
export function network(stack: Stack, c: Settings) {
  const spec = c.network;
  const zones = stack.availabilityZones;
  const vpc =
    spec.mode === "existing"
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
  const workers = new ec2.SecurityGroup(stack, "Workers", {
    vpc,
    description: "Fargate scheduler and executor",
  });
  return { vpc, services, workers };
}
export type Network = ReturnType<typeof network>;
