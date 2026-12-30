Feature: The callback service feature

  Scenario Outline: As a user I would like to add http Callback
    Given callback payload as
      """
      {
        "name": "BillingInvoiceCallback",
        "endpoint": {
          "http": {
            "url": "<url>"
          }
        }
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body
    Then I should get ManagementService Response body callback is not null
    Then Callback table has one record
    Then Callback table column "name" = "BillingInvoiceCallback"
    Then Callback table column "callback_type" = "http"
    Then Callback table column "endpoint.http.url" = "<url>"

    Examples:
      | url                                               |
      | https://billing.example.com/api/v1/invoices/retry |
      | http://orders.example.org:9090/retry?group=web    |

  Scenario: As a user I would like to add kinesis Callback
    Given callback payload as
      """
      {
        "name": "BillingInvoiceKinesisCallback",
        "endpoint": {
          "kinesis": {
            "streamName": "billing-invoice-retries",
            "region": "us-east-1",
            "roleRef": "billing-retry-writer"
          }
        }
      }
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then I should get ManagementService Response body
    Then I should get ManagementService Response body callback is not null
    Then Callback table has one record
    Then Callback table column "name" = "BillingInvoiceKinesisCallback"
    Then Callback table column "callback_type" = "kinesis"
    Then Callback table column "endpoint.kinesis.streamName" = "billing-invoice-retries"
    Then Callback table column "endpoint.kinesis.region" = "us-east-1"
    Then Callback table column "endpoint.kinesis.roleRef" = "billing-retry-writer"

  Scenario: As a user I would like to retrieve callback by id
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES (
        'd5954046-3fbc-4b1b-8e8b-3599dd505632',
        'BillingInvoiceCallback',
        '{"http":{"url":"https://billing.example.com/api/v1/invoices/retry"}}'::jsonb
      );
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then I should get ManagementService Response body.jsonpath "$.callback.name" = "BillingInvoiceCallback"
    Then I should get ManagementService Response body.jsonpath "$.callback.endpoint.http.url" = "https://billing.example.com/api/v1/invoices/retry"

  Scenario: As a user I would like to delete callback
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES (
        'd5954046-3fbc-4b1b-8e8b-3599dd505632',
        'BillingInvoiceCallback',
        '{"http":{"url":"https://billing.example.com/api/v1/invoices/retry"}}'::jsonb
      );
      """
    Given ManagementService Http Request Method Delete
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 204
    Then Callback table has 0 records

  Scenario: As a user I would like to update callback
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES (
        'd5954046-3fbc-4b1b-8e8b-3599dd505632',
        'BillingInvoiceCallback',
        '{"http":{"url":"https://billing.example.com/api/v1/invoices/retry"}}'::jsonb
      );
      """
    Given callback payload as
      """
      {
        "name": "BillingInvoiceCallback",
        "endpoint": {
          "http": {
            "url": "https://billing.example.com/api/v2/invoices/retry"
          }
        }
      }
      """
    Given ManagementService Http Request Method Put
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.callback.endpoint.http.url" = "https://billing.example.com/api/v2/invoices/retry"
    Then Callback table has one record
    Then Callback table column "id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then Callback table column "endpoint.http.url" = "https://billing.example.com/api/v2/invoices/retry"

  Scenario: As a user I would like to retrieve all callbacks
    Given the follow sql statements
      """
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('fc2b9151-062c-46c5-86b7-5739794ba580', 'OrderEventsCallback',
              '{"kinesis":{"streamName":"order-events","region":"us-east-1"}}'::jsonb);
      INSERT INTO callbacks (id, name, endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632', 'BillingInvoiceCallback',
              '{"http":{"url":"https://billing.example.com/api/v1/invoices/retry"}}'::jsonb);
      """
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.callbacks.length()" = "2"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[0].id" = "d5954046-3fbc-4b1b-8e8b-3599dd505632"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[0].callback.name" = "BillingInvoiceCallback"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[0].callback.endpoint.http.url" = "https://billing.example.com/api/v1/invoices/retry"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[1].id" = "fc2b9151-062c-46c5-86b7-5739794ba580"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[1].callback.name" = "OrderEventsCallback"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[1].callback.endpoint.kinesis.streamName" = "order-events"
    Then I should get ManagementService Response body.jsonpath "$.callbacks[1].callback.endpoint.kinesis.region" = "us-east-1"

  Scenario: Register a no-op callback without a destination
    Given callback payload as
      """
      {"name":"Discard","endpoint":{"noop":{}}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then Callback table column "callback_type" = "noop"

  Scenario Outline: Register a <kind> callback using <field>
    Given callback payload as
      """
      {"name":"Billing","endpoint":{"<kind>":{"<field>":"<value>",<extra>}}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 201
    Then Callback table has one record
    Then Callback table column "callback_type" = "<kind>"
    Then Callback table column "endpoint.<kind>.<field>" = "<value>"

    Examples:
      | kind  | field | value | extra |
      | kafka | bootstrapServers | broker.example.com:9093, broker2.example.com:9093 | "securityProtocol":"SSL","topic":"billing" |
      | kafka | clusterRef | local | "topic":"billing" |
      | sqs | queueUrl | https://sqs.us-east-1.amazonaws.com/123456789012/billing | "region":"us-east-1" |
      | sns | topicArn | arn:aws:sns:us-east-1:123456789012:billing.fifo | "region":"us-east-1","messageGroupId":"billing" |

  Scenario Outline: Reject an invalid callback destination for <reason>
    Given callback payload as
      """
      {"name":"Billing","endpoint":<endpoint>}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    Given ManagementService Http Request Header Accept = "application/json"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 400
    Then Callback table has 0 records

    Examples:
      | reason | endpoint |
      | missing brokers | {"kafka":{"topic":"billing"}} |
      | ambiguous cluster | {"kafka":{"topic":"billing","clusterRef":"local","bootstrapServers":"host:9092"}} |
      | invalid port | {"kafka":{"topic":"billing","bootstrapServers":"a:9092,b:65536"}} |
      | credentials | {"kafka":{"topic":"billing","bootstrapServers":"user:secret@host:9092"}} |
      | unsupported protocol | {"kafka":{"topic":"billing","bootstrapServers":"host:9092","securityProtocol":"other"}} |
      | invalid queue | {"sqs":{"region":"us-east-1","queueUrl":"https://example.org/123456789012/billing"}} |
      | different region | {"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-west-2:123456789012:billing"}} |
      | standard topic with FIFO group | {"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing","messageGroupId":"g"}} |

  Scenario: Deliver an SQS callback through the local AWS emulator
    Given an empty Floci queue for invoice callbacks
    When the callback sender delivers an invoice to the queue
    Then the queue receives the original invoice payload
