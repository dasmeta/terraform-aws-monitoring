# GuardDuty protection plans through Security Hub

Pass the following object to **the Security Hub module**. This example assumes the three existing flags use their defaults. Preserve your own values, filters and publishing frequency when extending your configuration.

```hcl
guardduty = {
  enabled = true
  configs = {
    manage_detector_features  = true
    enable_runtime_monitoring = true
    runtime_agent_management  = { eks = true }
    enable_rds_protection     = true
    enable_lambda_protection  = true

    s3_malware_protection = {
      "example-uploads" = {
        role_arn        = var.upload_scan_role_arn
        object_prefixes = ["incoming/"]
      }
    }
  }
}
```

| Security Hub input under `guardduty.configs` | Coverage |
| --- | --- |
| `enable_s3_protection` | Analyzes S3 object activity for threats in the Region. |
| `enable_kubernetes_protection` | Analyzes EKS audit events via GuardDuty's own stream. Export EKS audit logs separately for custom Kubernetes alerts. |
| `enable_malware_protection` | Scans attached EBS volumes after qualifying GuardDuty findings. |
| `enable_runtime_monitoring` | Activates unified runtime detection. Verify supported workloads and agent health. |
| `runtime_agent_management` | Optional `eks`, `ec2` and `ecs_fargate` booleans control automatic agent management. These require runtime monitoring enabled. |
| `enable_rds_protection` | Controls RDS login analysis on supported engines. The separate database data activity setting remains AWS-managed. |
| `enable_lambda_protection` | Analyzes Lambda network activity. |
| `s3_malware_protection` | Creates a separate scan plan per selected bucket, independent of S3 activity analysis and feature migration. |

Enabling automatic agent management can deploy add-ons, agents and network endpoints throughout the Region. Review [workload prerequisites and scope](https://docs.aws.amazon.com/guardduty/latest/ug/runtime-monitoring.html) before opting in. EKS on Fargate and hybrid nodes are unsupported. [Extended Threat Detection](https://docs.aws.amazon.com/guardduty/latest/ug/guardduty-extended-threat-detection.html) automatically correlates available signals.

## Migrating a detector

1. Check for an existing detector, organization policies, feature resources and bucket plans. GuardDuty allows one detector per account and Region. Each setting needs one owner. Resolve conflicts before migration. If legacy EKS runtime is active, follow [AWS migration order](https://docs.aws.amazon.com/guardduty/latest/ug/migrating-from-eksrunmon-to-runtime-monitoring.html). Enable and verify unified runtime before disabling legacy EKS runtime in a separate operation. This wrapper never sends both names.
2. Preserve the current three protection flags and set only `guardduty.configs.manage_detector_features = true` first. Review the plan for three feature resources and the same detector at `module.guardduty[0].aws_guardduty_detector.this` inside Security Hub. Stop if it proposes detector replacement. Filters and the publishing frequency should remain unchanged.
3. Add desired runtime, RDS and Lambda settings explicitly. Omission leaves each setting unmanaged. [AWS may enable plans on new detectors](https://docs.aws.amazon.com/guardduty/latest/APIReference/API_CreateDetector.html) before Terraform sets individual statuses, including when you specify false. Omitted agents retain service defaults or existing configuration. Check the next plan for drift. AWS provider [6.18](https://github.com/hashicorp/terraform-provider-aws/releases/tag/v6.18.0) fixes agent ordering and [6.70](https://github.com/hashicorp/terraform-provider-aws/blob/v6.70.0/website/docs/r/guardduty_detector_feature.html.markdown) handles omitted AWS-managed additional configurations.
4. To turn off a managed plan, set its flag to false while feature management is active. Remove agent settings when disabling runtime. Verify the status before relinquishing ownership. Removing a [feature resource](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_detector_feature) leaves its AWS setting intact and charges may continue. To return to legacy settings, remove the new flags and set `guardduty.configs.manage_detector_features = false`. Setting `enabled = false` destroys the [detector and its findings](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_detector).

## S3 scan prerequisites

Use buckets in the detector's account and Region. Provide an [IAM scan role](https://docs.aws.amazon.com/guardduty/latest/ug/malware-protection-s3-iam-policy-prerequisite.html) trusted by the GuardDuty malware service. Scope its permissions to the selected bucket, prefixes, managed EventBridge rule, validation object and required KMS keys. The provisioning principal needs permission to pass the role. Check existing bucket notification ownership because GuardDuty enables S3 delivery to EventBridge.

Omit `object_prefixes` or use an empty list to scan new uploads throughout a bucket. Supply up to five literal prefixes to narrow scanning. No tags, quarantine or blocking actions are configured for objects. Monitor [scan outcomes](https://docs.aws.amazon.com/guardduty/latest/ug/monitoring-malware-protection-s3-scans-gdu.html) for skipped or failed scans. Removing a bucket entry deletes its plan and stops automatic scans. Review [usage charges](https://aws.amazon.com/guardduty/pricing/) before enabling protection.

## Existing inputs

No changes are required for an existing caller. The following settings have the same names in both modules. Choose the column for the module you call.

| Setting | Security Hub | Standalone GuardDuty |
| --- | --- | --- |
| `finding_publishing_frequency` | `guardduty.configs.finding_publishing_frequency` | `detector.configs.finding_publishing_frequency` |
| `enable_s3_protection` | `guardduty.configs.enable_s3_protection` | `detector.configs.enable_s3_protection` |
| `enable_kubernetes_protection` | `guardduty.configs.enable_kubernetes_protection` | `detector.configs.enable_kubernetes_protection` |
| `enable_malware_protection` | `guardduty.configs.enable_malware_protection` | `detector.configs.enable_malware_protection` |
| `filters` | `guardduty.configs.filters` | `detector.configs.filters` |

Each original field under `guardduty` or at the top level of the standalone module still takes precedence over the matching `configs` field. This includes an explicit `false` and an empty filter map. To switch formats, move the setting and its value together and check that the plan shows no detector or filter changes.

Both modules accept final overrides in `extra_configs` for the frequency and the three protection flags in this table. The wrapper also merges individual `runtime_agent_management` flags, preserving the other agents. Configure the detector owner, filters, scan roles and bucket plans only through the typed settings. An override cannot transfer ownership.
