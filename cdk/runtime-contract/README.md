# Parameter Store contract v1

Foundation publishes parameters under `/qtxl-${POD_NAME}-fdt/`. Runtime publishes routing under `/qtxl-${POD_NAME}-rt/`. Redeploy consumers after changing settings.

| Group | Keys where applicable |
| --- | --- |
| network | VpcId, TaskSubnetIds, PublicSubnetIds, ServiceSecurityGroupId, WorkerSecurityGroupId |
| postgres | PostgresHost, PostgresDatabase, PostgresPort |
| runtime | ContractVersion (1), ApplicationSecretArn, MigrationSecretArn |
| runtime | KafkaBootstrapServers, KafkaProducerSecretArn, KafkaConsumerSecretArn, KafkaTopic |
| runtime | ConsoleRepositoryUri for the versioned Nginx container in the management task |
| runtime | Each workload name followed by RepositoryUri, LogGroupName, ExecutionRoleArn or TaskRoleArn |
| kafka | TopicSettings for created brokers |

Subnet lists are comma-separated in zone order. Keep credentials outside Parameter Store.

Runtime publishes routing/Hostname for the Route 53 alias. The [runtime stack](../runtime.md) outputs the dashboard name, service names, task definitions and migration placement where applicable. See the [deployment guide](../README.md) for ordering and teardown.

The scheduler consumes KafkaProducerSecretArn and the executor consumes KafkaConsumerSecretArn. Both use SASL_SSL with PLAIN and hostname checking. See the [worker login contract](../kafka.md#deployment-and-startup) for the required username, password and ca fields.
