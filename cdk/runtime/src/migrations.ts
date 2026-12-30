import {
  CustomResource,
  Duration,
  Stack,
  aws_lambda as lambda,
  aws_iam as iam,
  aws_ecs as ecs,
  custom_resources,
} from "aws-cdk-lib";

// Embedded in the deployment handler and also exercised by the unit tests.
export function verifyExit(
  tasks: { containers?: { name?: string; exitCode?: number }[] }[],
  name: string,
) {
  if (
    tasks.length !== 1 ||
    tasks[0].containers?.find((c) => c.name === name)?.exitCode !== 0
  )
    throw Error(
      name + " failed or exited without status. Check the Migrator log group.",
    );
}

export function migrations(
  stack: Stack,
  cluster: ecs.CfnCluster,
  definitions: ecs.CfnTaskDefinition[],
  roles: string[],
  subnets: string,
  group: string,
) {
  const runner = new lambda.Function(stack, "MigrationRunner", {
    runtime: lambda.Runtime.NODEJS_22_X,
    handler: "index.handler",
    timeout: Duration.minutes(14),
    code: lambda.Code.fromInline(`
const {ECSClient,RunTaskCommand,DescribeTasksCommand}=require("@aws-sdk/client-ecs");
const client=new ECSClient({});
${verifyExit.toString()}
exports.handler=async event=>{
 const {Cluster,Definitions,Subnets,Group}=event.ResourceProperties;
 if(event.RequestType!=="Delete"){
  for(const {Name,Arn} of Definitions){
   const run=await client.send(new RunTaskCommand({
    cluster:Cluster,taskDefinition:Arn,launchType:"FARGATE",clientToken:event.RequestId+"-"+Name,
    networkConfiguration:{awsvpcConfiguration:{subnets:Subnets.split(","),securityGroups:[Group],assignPublicIp:"DISABLED"}}
   }));
   if(run.failures?.length||run.tasks?.length!==1)throw Error("Could not launch "+Name);
   const task=run.tasks[0].taskArn;
   console.log(Name,task);
   for(;;){
    await new Promise(resolve=>setTimeout(resolve,5000));
    const result=await client.send(new DescribeTasksCommand({cluster:Cluster,tasks:[task]}));
    if(result.tasks?.[0]?.lastStatus==="STOPPED"){
     console.log(result.tasks[0].stoppedReason);
     verifyExit(result.tasks,Name);
     break;
    }
   }
  }
 }
 return {PhysicalResourceId:"database-migrations"};
};`),
  });
  const clusterArn = cluster.attrArn;
  runner.addToRolePolicy(
    new iam.PolicyStatement({
      actions: ["ecs:RunTask"],
      resources: definitions.map((d) => d.ref),
      conditions: { ArnEquals: { "ecs:cluster": clusterArn } },
    }),
  );
  runner.addToRolePolicy(
    new iam.PolicyStatement({
      actions: ["ecs:DescribeTasks"],
      resources: [
        stack.formatArn({
          service: "ecs",
          resource: "task",
          resourceName: cluster.ref + "/*",
        }),
      ],
    }),
  );
  runner.addToRolePolicy(
    new iam.PolicyStatement({
      actions: ["iam:PassRole"],
      resources: roles,
      conditions: {
        StringEquals: { "iam:PassedToService": "ecs-tasks.amazonaws.com" },
      },
    }),
  );
  const provider = new custom_resources.Provider(stack, "MigrationProvider", {
    onEventHandler: runner,
  });
  return new CustomResource(stack, "ApplyMigrations", {
    serviceToken: provider.serviceToken,
    properties: {
      Cluster: cluster.ref,
      Subnets: subnets,
      Group: group,
      Definitions: definitions.map((d) => ({
        Name: d.node.id.replace(/Task$/, ""),
        Arn: d.ref,
      })),
    },
  });
}
