Feature: Callback credentials and connection checks

  Scenario: Browse references without exposing secrets or connection settings
    Given ManagementService Http Request Method Get
    Given ManagementService Http Request Url "/management/callback-credentials"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then the credential catalog contains only reference metadata

  Scenario Outline: Prepare HTTP authentication for <alias> at <url>
    When I prepare HTTP credentials <alias> for "<url>"
    Then the credential check is <valid>

    Examples:
      | alias  | url                        | valid |
      | basic  | https://example.org/retry  | true  |
      | bearer | https://example.org/retry  | true  |
      | legacy | https://example.org/retry  | true  |
      | custom | https://example.org/retry  | true  |
      | key    | https://example.org/retry  | true  |
      | oauth  | https://example.org/retry  | true  |
      | unsafe | https://example.org/retry  | false |
      | missing| https://example.org/retry  | false |
      | oauth  | https://other.org/retry    | false |
      | bearer | http://example.org/retry   | false |

  Scenario Outline: Prepare Kafka authentication for <alias> over <protocol> on <broker>
    When I prepare Kafka credentials <alias> for <broker> using <protocol>
    Then the credential check is <valid>

    Examples:
      | alias  | broker       | protocol  | valid |
      | plain  | broker:9093  | SASL_SSL  | true  |
      | sha256 | broker:9093  | SASL_SSL  | true  |
      | sha512 | broker:9093  | SASL_SSL  | true  |
      | tls    | broker:9093  | SSL       | true  |
      | plain  | other:9093   | SASL_SSL  | false |
      | plain  | broker:9093  | PLAINTEXT | false |
      | sha512 | broker:9093  | SSL       | false |

  Scenario Outline: Validate a secured Kafka definition with <protocol> and <ref>
    Given callback payload as
      """
      {"name":"secured","endpoint":{"kafka":{"topic":"billing","bootstrapServers":"broker:9093","securityProtocol":"<protocol>"<ref>}}}
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = <status>

    Examples:
      | protocol  | ref                 | status |
      | SASL_SSL  | ,"authRef":"plain"  | 201    |
      | SSL       | ,"authRef":"tls"    | 201    |
      | SASL_SSL  |                     | 400    |
      | PLAINTEXT | ,"authRef":"plain"  | 400    |

  Scenario Outline: Test a saved <kind> callback without publishing
    Given the follow sql statements
      """
      INSERT INTO callbacks(id,name,endpoint) VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Test','<endpoint>');
      """
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632/test"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 200
    Then I should get ManagementService Response body.jsonpath "$.connected" = "<connected>"
    Then retry_attempts table has 0 records

    Examples:
      | kind | endpoint | connected |
      | noop | {"noop":{}} | true |
      | mismatched HTTP | {"http":{"url":"https://other.org/","authRef":"basic"}} | false |
      | missing Kafka | {"kafka":{"clusterRef":"missing","topic":"billing"}} | false |
      | missing SQS profile | {"sqs":{"region":"us-east-1","queueUrl":"https://sqs.us-east-1.amazonaws.com/123456789012/billing","roleRef":"missing"}} | false |
      | missing SNS profile | {"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing","roleRef":"missing"}} | false |
      | missing Kinesis profile | {"kinesis":{"region":"us-east-1","streamName":"billing","roleRef":"missing"}} | false |

  Scenario: Test an unknown callback
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632/test"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 404

  Scenario: A viewer cannot initiate a connection test
    Given the follow sql statements
      """
      INSERT INTO app_users(subject,role,enabled,changed_by) VALUES ('test-user','viewer',true,'owner');
      """
    Given the API caller uses "member" credentials
    Given ManagementService Http Request Method Post
    Given ManagementService Http Request Url "/management/callbacks/d5954046-3fbc-4b1b-8e8b-3599dd505632/test"
    Given ManagementService Http Request Header Content-Type = "application/json; version=1.0"
    When I invoke ManagementService Http Request
    Then I should get ManagementService Http Response StatusCode = 403
