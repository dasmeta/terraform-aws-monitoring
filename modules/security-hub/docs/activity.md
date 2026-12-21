# Account activity monitoring

When an operator creates an access key, the activity monitor can send a P2 alert as soon as CloudTrail delivers the successful call, even when Security Hub has no finding. P2 is the catalog default. The examples below raise it to P1. It never blocks requests or changes credentials.

## Start with a single Region

1. Review the existing trail, covered Regions, management event selectors and delivery health. [CloudTrail delivery to EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail.html) requires an actively logging trail. An organization trail may already cover the account. Event history alone is insufficient. This module creates no trail.
2. Review the provider lock and a plan with the new inputs omitted. The declared constraint remains AWS `>= 5.0, < 7.0`. The existing standards subscription timeout requires at least [5.99](https://github.com/hashicorp/terraform-provider-aws/blob/v5.100.0/CHANGELOG.md). Provider 5.98 rejects that block. The standalone GuardDuty detector keeps its existing compatibility.
3. Use the [Terraform example](../examples/activity/1-example.tf) with its [provider and inputs](../examples/activity/0-setup.tf), or merge `variables.security_activity` from the [YAML example](../examples/activity/security-hub.yaml) into the existing module call. Supply two distinct monitored SNS topic ARNs in this account and Region. Check [expected volumes and costs](activity-costs.md) before adding high-volume sources.
4. Compare the plan. With monitoring off there should be no activity infrastructure. With it on, review the selected rules, scoped execution role, Lambda, on-demand DynamoDB table, encrypted failure queue, alarms and chosen destinations. No resource should replace an existing detector. Plan [GuardDuty feature migration](../../guardduty/docs/protection-plans.md) separately.
5. In an approved nonproduction rollout, verify the trail captures the intended actions and the recipients see one redacted alert and the expected digest. Check downstream delivery and the failure queue. Offline tests cannot prove delivery from AWS or an external webhook.

## Configure the monitor

`security_activity.enabled` defaults to `false`. Put categories, thresholds, exceptions, audit log groups, regional forwarding and destinations in `security_activity.configs`. A processing instance needs at least one route. A forwarding instance sends matching events to a regional default bus instead.

The examples use an existing activity topic for immediate P1 and P2 notifications, with P3 and INFO events in the daily digest. A second topic reports delivery failures. The Terraform example assumes Security Hub is already enabled and managed separately. The module still creates a Security Hub custom action. If this module already owns that action, copy only the `security_activity` block into its existing call and keep your other settings.

Use `configs.rules` for the base rules. The optional `extra_configs.rules` overrides individual fields by rule ID. In the examples, `access_key` changes from P2 to P1 while `include_failures` stays false. Remove `extra_configs` to keep the base severity. Only `enabled`, `severity` and `include_failures` can be overridden here. Destinations, principal exceptions and other settings stay in `configs`. Adding an entry to `configs.rules` defaults its `enabled` flag to true, including high-volume reads. To preconfigure a rule without collecting it, set `enabled = false` explicitly. An override alone inherits the catalog’s enabled state unless it sets that field.

## Sources and routing

```mermaid
flowchart LR
    T[Existing CloudTrail] --> E[Regional EventBridge rules]
    E -->|local| L[Activity Lambda]
    E -->|optional forwarding| H[Home Region rules]
    H --> L
    K[Existing EKS audit logs] --> F[Local subscription filter]
    F --> L
    D[Daily schedule] --> L
    L <--> B[(DynamoDB receipts and counts)]
    L --> S[Selected SNS topics]
    S --> C[Existing Slack or Teams functions]
    S --> O[Opsgenie activity adapter]
    S --> A[Approved external subscribers]
    E -. failure .-> Q[Encrypted failure queue]
    L -. failure .-> Q
    S -. managed subscription failure .-> Q
    Q --> M[Delivery alarms]
    M --> X[Separate failure topic]
    G[GuardDuty and other findings] --> U[Security Hub finding router and digest]
```

See the [41-rule coverage matrix](activity-coverage.md) for the exact categories, defaults and limitations. Each route can restrict `categories`. Empty means all enabled categories. The default immediate severities are `P1`, `P2` and `P3`. Use `severities: []` with `digest: true` for a daily summary only. Digests default to all four severities. Set `digest_severities` to avoid repeating urgent activity.

For an installation with the corresponding webhooks and Opsgenie credentials already configured, replace the example's routes with the following choices under `security_activity.configs`.

```yaml
routes:
  slack:
    severities: [P1, P2, P3]
    digest: true
    digest_severities: [INFO]
  teams:
    categories: [iam, authentication, tampering]
    severities: [P1, P2]
  opsgenie:
    severities: [P1]
```

- **Slack and Teams** use dedicated SNS topics and reuse the configured Lambda functions. Both require `alarm_actions.enabled`. Slack uses all `alarm_actions.slack_webhooks`. Teams uses the distinct union of `alarm_actions.teams_webhooks` and `finding_delivery.teams_webhooks`. Select a channel only if every configured recipient should receive the activity. No new email subscriptions are created.
- **Opsgenie** uses `finding_delivery.opsgenie_api_key` and its configured regional API URL. Supply secrets through your existing secret injection mechanism and protect Terraform state. The legacy Security Hub webhook cannot accept this format. Each alert has a stable alias. INFO maps to P5. The adapter creates alerts and leaves incident closure to operators.
- **Existing SNS** routes use a custom key and a distinct standard topic ARN in the current account and Region. The body is redacted plain text. Verify its subscribers, permissions, delivery monitoring and lack of email fan-out. Keep the existing finding topics separate. Use unencrypted or SNS-managed encryption for existing topics unless you separately grant any required customer-managed key access.
- **Delivery alarms** require a monitored regional SNS topic. Specify `failure_topic_arn` whenever Teams receives activity, the existing failure path contains email, or `alarm_actions` is disabled. Otherwise the existing failure topic is the default. Use an independent path without email or a dependency on the failing notifier.

**Shared notifier failures.** When both activity and finding delivery use the same Slack function, its errors can trigger alarms on both paths. Existing finding failure subscriptions may include email. Review those subscribers before reusing the function. For separate delivery and failure handling, use dedicated external SNS topics and independent subscribers.

### Noise controls and privacy

The detector selects the highest configured severity among applicable rules, using specific checks to break ties. It classifies an event once. For each rule, override `enabled`, `severity` or `include_failures`. Failed calls are excluded by default except for the two dedicated failure counters. With a specific failed operation enabled, its higher priority can take precedence over the generic denial counter.

A rule exception requires an exact IAM role or user ARN or AWS service principal plus a reason. For role sessions, the session issuer ARN is used when available. Exceptions remove only that candidate. Another rule on the same event can still alert. No blanket exemption exists for CI, administrators, Terraform or SSO. Keep exceptions in reviewed configuration and remove expired approvals. Reasons stay out of Lambda and alert messages.

The default thresholds are five failed logins or ten denials by one actor in a sliding five-minute event-time window. The counter keeps one additional window of history for [out-of-order CloudTrail records](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-events.html), capped at twice the threshold. Longer delays can miss a burst. Unknown callers may share a source IP or fallback identity. The default 15-minute cooldown is scoped to account, Region, rule, actor and outcome. Other alerts also separate the action and resource when available. For example, two AdministratorAccess grants to different IAM groups trigger separate alerts even within the cooldown. EKS audit groups include the log group. During cooldown the daily counts still advance. Review the grouping risk for high-value roles and actions where CloudTrail omits the target.

The daily schedule runs at `digest_hour_utc` (08:00 by default), counts the previous UTC **receipt** day and lists up to 15 groups per destination. Empty days are silent. The receipt key includes account, Region and event ID. Group state expires after two days and receipts and daily counts after seven days. DynamoDB TTL cleanup is asynchronous. Delivery uses conditional leases per destination. A retry skips accepted destinations. For a pending alert it checks the original topic fingerprint and verifies that the route still accepts the original category and severity. A changed or removed destination blocks the pending send and raises a delivery error. Check the failure queue and original route before redriving an event. Crashes between SNS acceptance and recording success can cause duplicates.

Notifications contain the rule, outcome, action, account, Region, time, pseudonymous actor and target references, and a UUID event ID when available. Use the ID in authorized audit tools. The failure queue can hold **original sensitive event envelopes** for 14 days. Restrict read and redrive permissions. Never copy raw queue bodies to chat. The `security_activity` output lists intake rules, queue and alarm ARNs. Check queue depth, failed EventBridge redrives, Lambda errors and managed SNS failures. Existing chat functions retain their original retry and dead-letter settings. Investigate the original failure before replay. Turning off the monitor removes its queue and table, so handle pending messages first.

## Regional coverage

[Security Hub aggregation](https://docs.aws.amazon.com/securityhub/latest/userguide/finding-aggregation.html) copies findings between participating Regions. Enable Security Hub and each selected detector in each required Region. Bind the provider explicitly through separate module calls or workspaces, with a unique name per Region. Keep the aggregator and finding notifications in the home Region only. Check existing detectors, Config recording, IAM roles, buckets and organizational controls first.

For [regional forwarding](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-cross-region.html), add `source_regions: [us-east-1]` under `security_activity.configs` in the receiving Region. On the existing Security Hub instance in the source Region use the following configuration, replacing the ARNs.

```yaml
variables:
  enable_security_hub_finding_aggregator: false
  alarm_actions: {enabled: false}
  security_activity:
    enabled: true
    configs:
      categories: [iam, authentication, tampering]
      forward_to_bus_arn: arn:aws:events:eu-central-1:111122223333:event-bus/default
      failure_topic_arn: arn:aws:sns:us-east-1:111122223333:delivery-health
```

Use one hop in the same account. The source role can publish only to the specified remote default bus. Match the desired categories and read-only rules at both ends. Review data residency because full selected events cross Regions before redaction. Source Regions keep local failure monitoring. The forwarding setting only changes activity processing. The enclosing module still manages its existing Security Hub custom action and by default Config, Inspector and standards. Use the instance that already owns these resources. Check for other notification owners before changing existing settings.

Commercial AWS global IAM events require coverage in `us-east-1`. Console and STS events can originate elsewhere. [Inspect sign-in locations](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-event-reference-aws-console-sign-in-events.html) before choosing Regions. An allowed source list alone creates no forwarding rules. The monitor checks the [default EventBridge pattern limit](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-quota.html) of 2,048 characters and the compressed Lambda configuration size.

**EKS audit** requires existing control plane audit export, an available CloudWatch Logs subscription slot and the selected `eks_audit_log_groups` on a processing instance in the cluster Region. Forwarding-only instances cannot ingest these batches. EKS management APIs use CloudTrail. GuardDuty EKS audit protection alone does not export logs.

**Read volume** can dominate the bill. Cross-account `AssumeRole`, secret reads and S3 object reads require explicit opt-in. The filters inspect selected APIs across the covered trail. Restrict S3 data-event selectors before enabling object reads. Inspect read and access-denial volumes before enabling categories. Disabling a trail or an intake rule can leave gaps. Keep independent logging health checks.

## Verification

From the repository root, use the [local verification instructions](../../../README.md#local-verification) to prepare the tools and Python dependencies. Run the module checks from `modules/security-hub` using Terraform 1.9.8 for the mocked plans.

```sh
cd modules/security-hub
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
terraform test
python3 -B -m unittest discover -s tests
```

Check the test counts and skipped tests. The offline DynamoDB suite needs `boto3` and `moto[dynamodb]>=5,<6` in an isolated Python environment. Without Moto the suite skips. Mocked plans and synthetic events cannot verify a live trail, cross-Region delivery or receipt by subscribers.
