# notification-actions

<!-- BEGINNING OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.3.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.81 |

## Providers

No providers.

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_alerts"></a> [alerts](#module\_alerts) | ../../ | n/a |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_incident_topic_arn"></a> [incident\_topic\_arn](#input\_incident\_topic\_arn) | Existing incident-management SNS topic ARN. | `string` | n/a | yes |
| <a name="input_support_topic_arn"></a> [support\_topic\_arn](#input\_support\_topic\_arn) | Existing support SNS topic ARN. | `string` | n/a | yes |

## Outputs

No outputs.
<!-- END OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
