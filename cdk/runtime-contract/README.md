# Parameter Store contract v1

Each prerequisite publishes strings under `/retryagain/<environment>/<component>/`. Environment is dev or prod. Component is platform, tenant or onprem. Consumers use [deployment-time references](https://docs.aws.amazon.com/cdk/v2/guide/get-ssm-value.html). Keep producer and consumer in the same account and region. Redeploy consumers after changing producer settings.

| Group | Keys where applicable |
| --- | --- |
| network | VpcId, TaskSubnetIds, PublicSubnetIds, Zones, PrivateRouteTables, ServiceSecurityGroupId, WorkerSecurityGroupId, DatabaseClientGroupId |
| postgres | PostgresHost, PostgresDatabase, PostgresPort |
| runtime | ContractVersion (1), ApplicationSecretArn, PlatformSecretArn, MigrationSecretArn |
| runtime | KafkaBootstrapServers, KafkaProducerSecretArn, KafkaConsumerSecretArn, KafkaTopic |
| runtime | Each workload name followed by RepositoryUri, LogGroupName, ExecutionRoleArn or TaskRoleArn |
| kafka | TopicSettings for created brokers |

Subnet, zone and route table lists are comma-separated in matching zone order. SaaS tenant prerequisites consume platform network and postgres settings, then publish tenant settings under their own prefix. The tenant uses its own application login. The runtime for each component reads its own prefix. Secret values and the owner credential reference stay outside Parameter Store.

Runtime publishes routing/Hostname for the Route 53 alias. The [runtime stack](../runtime.md) outputs the dashboard name, service names, task definitions and migration placement where applicable. See the [deployment guide](../README.md) for ordering and teardown.

The scheduler consumes KafkaProducerSecretArn and the executor consumes KafkaConsumerSecretArn. Both use SASL_SSL with PLAIN and hostname checking. See the [worker login contract](../kafka.md#deployment-and-startup) for the required username, password and ca fields.
