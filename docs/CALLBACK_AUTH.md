# Callback authentication and connection checks

The **Callback credentials** screen lists reusable deployment aliases and shows where they are assigned. Choose **Edit assignment** or edit a callback under **Callbacks**. Select a reference, save, then use **Test connection** before linking a policy. A saved alias is resolved at use time. A missing reference fails closed. Changing a callback creates a new version for future registrations. Rotating secret material under the same alias also affects outstanding work that uses that alias.

Operators manage assignments in the console. Provision and rotate secrets through deployment configuration. The API returns only the alias, transport and authentication method. No secret values belong in callback JSON, URLs or source control.

## Provisioning

The local Compose stack mounts [the empty default](../config/callbacks.conf) read-only in both management and executor. Set CALLBACK_CONFIG_FILE in your shell to an absolute private file outside the repository. Keep the variable set for subsequent local updates. Both services must be able to read the mounted file. Recreate them after changes.

    export CALLBACK_CONFIG_FILE="$HOME/.retryagain/callbacks.conf"
    make local-update SERVICE=executor
    make local-update SERVICE=retry-mgmt-service

The file contains HOCON entries relative to retryagain.executor.destinations. Mount it at /etc/retryagain/callbacks.conf. The examples below show environment substitutions resolved inside each service. Supply those variables to both containers using deployment secrets, or render a private file with the values already substituted. Host variables are not automatically forwarded by Compose. Omit unused blocks. Quote aliases containing dots.

## HTTP

Each alias is bound to one exact HTTPS URL. Redirects are disabled. The legacy url and authorization pair remains supported. OAuth2 uses the client credentials grant with HTTP Basic client authentication and optional scope. Each call obtains a fresh access token. Custom headers cannot replace transaction identifiers, the idempotency key or content framing.

    http {
      billing {
        type = basic
        url = "https://billing.example.com/retry"
        username = "retry"
        password = ${BILLING_PASSWORD}
      }
      bearer {
        type = bearer
        url = "https://billing.example.com/retry"
        token = ${RETRY_TOKEN}
      }
      key {
        type = apiKey
        url = "https://billing.example.com/retry"
        header = "X-API-Key"
        value = ${BILLING_KEY}
      }
      partner {
        type = headers
        url = "https://partner.example.com/retry"
        headers { X-Site = "west", X-Key = ${PARTNER_KEY} }
      }
      invoices {
        type = oauth2
        url = "https://billing.example.com/retry"
        tokenUrl = "https://issuer.example.com/oauth/token"
        clientId = "billing-retry"
        clientSecret = ${INVOICE_SECRET}
        scope = "invoices.write"
      }
    }

## Kafka

Use direct broker addresses with SSL for certificate authentication or SASL_SSL for PLAIN, SCRAM-SHA-256 or SCRAM-SHA-512. Broker addresses must match the configured list in order. The JVM trust store applies unless caPem is configured. For mutual TLS supply both certificatePem and privateKeyPem (PKCS#8). A TLS-only reference uses type TLS. Internal messaging credentials are separate. Plaintext connections and cluster aliases accept no credential reference.

    kafkaAuth {
      orders {
        type = "SCRAM-SHA-512"
        bootstrapServers = "a.example.com:9093,b.example.com:9093"
        username = "retry"
        password = ${ORDERS_PASSWORD}
      }
      certificates {
        type = TLS
        bootstrapServers = "internal.example.com:9093"
        caPem = ${ORDERS_CA}
        certificatePem = ${ORDERS_CERT}
        privateKeyPem = ${ORDERS_KEY}
      }
    }

## AWS

By default each process uses its AWS SDK credential chain, including its workload IAM role. Set profiles.partner = "retry-writer" to expose the alias partner for Kinesis, SNS and SQS. Supply the AWS config file to both services through AWS_CONFIG_FILE. For cross-account access configure the target role trust policy and grant the workload permission to assume that role. Example profile for ECS:

    [profile retry-writer]
    role_arn = arn:aws:iam::123456789012:role/RetryWriter
    credential_source = EcsContainer

Endpoint overrides are deployment settings. Use endpoints.kinesis, endpoints.sns or endpoints.sqs in callbacks.conf, or CALLBACK_ENDPOINT_KINESIS, CALLBACK_ENDPOINT_SNS and CALLBACK_ENDPOINT_SQS in the services. Use HTTPS. For isolated local simulation only, allowLocalHttp = true permits HTTP with synthetic credentials. Queue URLs and topic ARNs still identify the target region and resource.

## Verification

GET /management/callback-credentials returns the reference catalog. POST /management/callbacks/{id}/test requires write access and the versioned JSON content type. The response includes connected and detail. Missing callbacks return 404. A failed check returns connected=false without forwarding provider errors or response bodies.

| Destination | Check from management |
| --- | --- |
| HTTP | HEAD with callback authentication. A POST-only endpoint may reject HEAD. |
| Kafka | Describe the named topic. |
| Kinesis | DescribeStreamSummary and ACTIVE status. |
| SQS | GetQueueAttributes for QueueArn. |
| SNS | GetTopicAttributes. |
| No-op | No network access. |

Checks do not publish messages or create attempts. A successful read does not establish write permissions or executor network access. Allow the corresponding read permissions for management and send permissions for the executor. Restrict outbound connectivity from both services to trusted destinations. Connection checks contact operator-selected hosts. Keep both services on equivalent routes and credentials when possible.
