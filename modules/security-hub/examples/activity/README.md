# Security Hub activity notifications

For an existing module call, copy only `security_activity` from the [Terraform example](1-example.tf) or [YAML settings](security-hub.yaml). Supply two separate regional SNS topics. Review [trail coverage and costs](../../docs/activity.md) first. The complete Terraform example assumes an existing hub and manages a custom action.

<!-- BEGINNING OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.3 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.99, < 7.0 |

## Providers

No providers.

## Modules

| Name | Source | Version |
|------|--------|---------|
| <a name="module_security_hub"></a> [security\_hub](#module\_security\_hub) | ../.. | n/a |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_activity_topic_arn"></a> [activity\_topic\_arn](#input\_activity\_topic\_arn) | Existing standard SNS topic for immediate alerts and the daily summary in this account and Region. | `string` | n/a | yes |
| <a name="input_aws_region"></a> [aws\_region](#input\_aws\_region) | AWS Region with Security Hub enabled, an active CloudTrail trail and both SNS topics. | `string` | n/a | yes |
| <a name="input_failure_topic_arn"></a> [failure\_topic\_arn](#input\_failure\_topic\_arn) | Separate monitored standard SNS topic for delivery failures in this account and Region. | `string` | n/a | yes |

## Outputs

No outputs.
<!-- END OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
