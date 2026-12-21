# Security Hub activity implementation plan

## Current behavior and gap

The Security Hub CSPM rule in `modules/security-hub/eventbridge.tf` receives imported findings. Grouped mode sends those to a Lambda, tracks deliveries in DynamoDB and publishes to normal and urgent SNS topics. A separate worker reconciles the finding history and produces a digest. This supports existing Opsgenie, Teams and Slack destinations. The router rejects a raw CloudTrail event. The grouped quiet period controls closure of finding groups, so it cannot count failed calls.

## Design

Keep the finding path independent. The user enables a grouped `security_activity` object in the existing module. The activity monitor must also work without Opsgenie. Filter in each source region before invoking Lambda. Start with selected management events. Keep high-volume reads off by default. Scope S3 reads through existing trail selectors before enabling object monitoring.

```mermaid
flowchart LR
    Hub[Security Hub CSPM] --> Existing[Existing finding router and digest]
    Trail[Existing regional CloudTrail] --> Rules[Filtered EventBridge rules]
    Audit[Selected EKS audit logs] --> Filter[CloudWatch Logs subscription]
    Rules --> Detector[Activity Lambda]
    Filter --> Detector
    Detector <--> Ledger[(Activity counters and deliveries)]
    Schedule[Daily schedule] --> Detector
    Detector --> Routes[Selected destinations]
    Routes --> Chat[Slack and Teams]
    Routes --> Page[Opsgenie]
    Routes --> SNS[Approved SNS topics]
    Detector -. failures .-> Queue[Encrypted failure queue and alarms]
```

### Rollout order

1. **AWS activity**. Introduce `security_activity` in `modules/security-hub/activity-inputs.tf`. Keep rules, IAM, delivery and Lambda source separate from the existing functions package. Add no resources when disabled. Keep the wrapper conventions used for the existing Lambda module. Use an on-demand table with expiry and conditional writes to separate collection from finding lifecycle. Share existing notification Lambdas where practical. Never copy all subscriptions from the existing SNS topic by default.
2. **Higher-volume sources**. Explicitly select audit log groups for Kubernetes, read-only management events and data-event resources. Keep the exact event identity, outcome and actor separate. Reject wildcard principal exceptions. Aggregate only the fields needed for daily counts. Describe observed requests without inferring final exposure.
3. **GuardDuty**. Extend the grouped `guardduty` input and existing detector owner. Separate the legacy data-source settings from modern feature management. Preserve the detector ID and compare existing settings before adoption. Use one unified runtime setting with EKS, EC2 and ECS Fargate agent choices. RDS login and Lambda protection may already be enabled. S3 malware needs per-bucket plans, scoped permissions and eligibility checks. Extended Threat Detection is automatic. Deleting a Terraform feature resource does not switch it off in AWS.
4. **Regional coverage**. Under provider 5.x use explicit regional provider bindings. Keep the home region as the only CSPM finding notification owner. Forward only selected activity from additional regions to the central account destination. Use the existing regional module instance where present. Check for shared Config roles, buckets and regional detector ownership before adding another instance. Account and region are part of the deduplication scope. Provider 6 allows per-resource regions but is excluded by a 5.x-only caller.

### Suggested defaults when enabled

| Priority | Examples | Suggested destinations |
| --- | --- | --- |
| P1 | Root, monitoring disabled, administrator grant, verified compromise, critical GuardDuty | Slack, Teams, Opsgenie |
| P2 | Key creation, dangerous public configuration, suspicious cross-account role, high GuardDuty | Slack, Teams, Opsgenie |
| P3 | Failed login burst, repeated denials, unusual secret read, medium GuardDuty | Slack, Teams |
| Informational | Routine changes and low findings | Daily digest |

These priorities are a suggested operational policy. Account activity uses its own routes and severity labels. GuardDuty findings use the existing Security Hub finding path and do not get a second activity notification. The grouped worker can opt into the same thresholds as its router. The legacy finding-type prefix matcher and Opsgenie priority policy remain unchanged.

### Illustrative input

Merge these keys into an existing deployment with the chat webhooks and Opsgenie API key configured. Replace the failure topic. Version 3.2.0 predates these inputs. The [standalone SNS example](../../modules/security-hub/examples/activity/security-hub.yaml) requires no chat integration.

```yaml
variables:
  security_activity:
    enabled: true
    configs:
      categories: [iam, authentication, tampering, network, sensitive_data, eks]
      failed_login_threshold: 5
      access_denied_threshold: 10
      evaluation_window_minutes: 5
      cooldown_minutes: 15
      failure_topic_arn: arn:aws:sns:eu-central-1:111122223333:delivery-health
      routes:
        slack: {severities: [P1, P2, P3], digest: true, digest_severities: [INFO]}
        teams: {severities: [P1, P2, P3]}
        opsgenie: {severities: [P1, P2]}
  finding_delivery:
    realtime:
      guardduty_min_severity: MEDIUM
      reconcile_policy: true
```

### Prerequisites and compatibility

An actively logging trail is required for [CloudTrail events on EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail.html). No trail will be created. IAM global events arrive in us-east-1. [Root console events](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-event-reference-aws-console-sign-in-events.html) can also arrive in us-east-2 or us-west-2. Regional STS varies with endpoint. Read-only rules require the special enabled state at both ends of any forwarding path. Data selectors are mandatory for object reads. [EKS audit export](https://docs.aws.amazon.com/eks/latest/userguide/control-plane-logs.html) is distinct from GuardDuty access to EKS audit data. Delivery is best effort. A disabled trail can leave the monitor blind.

The wrapper declares AWS >=5.0 and <7.0. In the [provider changelog](https://github.com/hashicorp/terraform-provider-aws/blob/v5.100.0/CHANGELOG.md), detector feature resources first appear at 5.20, rule state at 5.27 and S3 malware plans at 5.54. Existing Security Hub standards timeouts already require 5.99. Provider 5.98 fails validation on that existing timeout. Keep both provider constraints unchanged. Put the newer feature resources in Security Hub and keep the standalone detector compatible with the legacy schema.

See the [setup guide](../../modules/security-hub/docs/activity.md), [monthly cost scenarios](../../modules/security-hub/docs/activity-costs.md), [rule coverage](../../modules/security-hub/docs/activity-coverage.md) and [acceptance scenarios](spec.md).

## Compatibility and documentation pass

Continue the implementation in this package using the updated infra-governance Terraform module standards. The spec, plan and tasks identify all three module paths. This repository has no local Spec Kit command installation or module-change workflow. The existing package supplies the change evidence. No new upstream module or repository bootstrap is needed. Keep the Lambda wrapper, regional AWS resources and existing versions.tf constraints.

- Place the new activity settings in `security_activity.configs`. Keep `enabled` outside the settings. Merge rule overrides from `extra_configs` by ID and field. Keep routing, exceptions, credentials, IAM and resource ownership outside raw overrides. Check IDs against one shared catalog in an output precondition because Terraform before 1.9 disallows path.module in variable validations.
- Pass a typed `detector.configs` object to the GuardDuty submodule. Keep ownership of the three data sources enabled by default. In the Security Hub wrapper use `guardduty.enabled` and `guardduty.configs`. Keep the previous frequency, protection flags and filter inputs as nullable aliases on each interface. Explicit legacy values override their grouped equivalents, even false and empty maps. Merge supported `extra_configs` last, including individual agent settings. Keep state addresses unchanged.
- Preserve the existing finding delivery and notifier interfaces. The alarm actions change is output-only. Add descriptions to touched nested fields, independent native tests, and examples. Test defaults, mixed inputs, rejected settings and nested overrides. Check older Terraform compatibility separately from the mock test runner.
- The EventBridge extended state, GuardDuty feature resources and malware plan are `out_of_scope_provider_bound` at AWS 5.0, as detailed above. Existing supported Lambda, DynamoDB, SNS, SQS, CloudWatch Logs and alarm primitives handle routing, delivery and monitoring. No new dependency or default activation is required.
- Keep consumer guidance under module docs. Record the opt-in activity, GuardDuty configuration, reconciliation switch and Teams function names as Added in the root changelog. Record superseded detector fields as Deprecated. This is a minor change, with no required migration or major upgrade guide. Link the real PR when one exists.
- The baseline has module READMEs, YAML and Terraform examples, native tests, pre-commit formatting and docs generation, Terraform validation, lint and a release workflow. It lacks a changelog, release documentation hooks and CI checks, native test execution in CI and standalone GuardDuty validation in CI. Add the requested release notes and local commands. Leave repository-wide automation and release adoption to a separate setup change. No client or published version is in scope for catalog writes.

## Local review follow-up

The synthetic replay of a failed notification must respect the original topic and the current route policy. Bind the stored delivery to a topic fingerprint and recheck its original category and severity before retry. Fail closed for an outstanding route that changed. Do not resend accepted messages or block other valid routes.

Separate grants to different IAM groups, EKS principals and Identity Center principals or accounts. Use only selected identifiers to form the resource fingerprint. Keep raw values out of stored state and notifications. For threshold alerts, tolerate a late arrival within one evaluation window, with bounded state and the same half-open interval and cooldown. Verify all three regressions offline. The existing finding queue precondition already checks that the default failure topic has recipients.
