# AWS monitoring modules

Reusable Terraform modules for AWS monitoring, security alerts and notification delivery.

## Documentation

- [Changelog](CHANGELOG.md)
- [Security Hub](modules/security-hub/) and [activity examples](modules/security-hub/examples/activity/)
- [GuardDuty](modules/guardduty/) and [standalone example](modules/guardduty/examples/standalone/)
- [CloudWatch alarm actions](modules/cloudwatch-alarm-actions/)

## Local verification

Run these checks from the repository root for the security monitoring modules. Use Terraform 1.9.8 for the mocked tests, TFLint and terraform-docs. Python 3.12 with `boto3` and `moto[dynamodb]>=5,<6` in a virtual environment enables the offline DynamoDB tests. Check for skipped tests if a dependency is missing.

```bash
(
  set -eo pipefail
  for module in security-hub guardduty cloudwatch-alarm-actions; do
    (
      cd "modules/$module"
      terraform fmt -check -recursive
      terraform init -backend=false -input=false
      terraform validate
      tflint --enable-rule=terraform_unused_declarations --minimum-failure-severity=error
      terraform-docs markdown table --lockfile=false . | diff - <(sed -n '/^<!-- BEGINNING OF PRE-COMMIT-/,/^<!-- END OF PRE-COMMIT-/p' README.md | sed '1d;$d')
      terraform test
    )
  done
  (cd modules/security-hub && python3 -B -m unittest discover -s tests)
)
```

Use Bash or Zsh for the documentation comparison. Initialization downloads dependencies. Tests use mocked AWS providers. The pull request workflows include **Pre-Commit**, **Terraform Validate**, **Tflint**, **Checkov** and **TFSEC**. The validation workflow covers Security Hub and alarm actions. Run standalone GuardDuty validation, Terraform tests and Python tests locally.

## What hooks we use

We use terraform-fmt, terraform-docs, trailing whitespace, detect-aws-credentials, check-merge-conflict, detect-private-key.

## Requirements for pre-commit hooks
for Run our pre-commit hooks you need to install
	- terraform
	- terraform-docs

## Config for GitHooks

```bash
git config core.hooksPath githooks
```


## What
- security-hub
- aws-billing
- eventbridge
- pre-commit hooks
<!-- BEGINNING OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.3 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.0, < 7.0 |

## Providers

No providers.

## Modules

| Name | Source | Version |
|------|--------|---------|
| <a name="module_alerts"></a> [alerts](#module\_alerts) | ./modules/alerts/ | n/a |
| <a name="module_alerts_slo_sli_sla"></a> [alerts\_slo\_sli\_sla](#module\_alerts\_slo\_sli\_sla) | ./modules/alerts/ | n/a |
| <a name="module_aws_cloudwatch_log_metric_filter"></a> [aws\_cloudwatch\_log\_metric\_filter](#module\_aws\_cloudwatch\_log\_metric\_filter) | ./modules/cloudwatch-log-based-metrics | n/a |
| <a name="module_eks_monitoring_dashboard"></a> [eks\_monitoring\_dashboard](#module\_eks\_monitoring\_dashboard) | ./modules/dashboard/ | n/a |
| <a name="module_health-check"></a> [health-check](#module\_health-check) | ./modules/alerts/ | n/a |
| <a name="module_monitoring_dashboard"></a> [monitoring\_dashboard](#module\_monitoring\_dashboard) | ./modules/dashboard/ | n/a |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_alerts"></a> [alerts](#input\_alerts) | Alerts | `any` | `[]` | no |
| <a name="input_application_channel_alerts"></a> [application\_channel\_alerts](#input\_application\_channel\_alerts) | Application channel alerts | `any` | `[]` | no |
| <a name="input_application_monitroing_dashboard"></a> [application\_monitroing\_dashboard](#input\_application\_monitroing\_dashboard) | Application for monitoring EKS cluster | `any` | `[]` | no |
| <a name="input_client_name"></a> [client\_name](#input\_client\_name) | Client name to include in generated CloudWatch alarm descriptions. | `string` | `null` | no |
| <a name="input_create_alerts"></a> [create\_alerts](#input\_create\_alerts) | Create Alert | `bool` | `true` | no |
| <a name="input_eks_monitroing_dashboard"></a> [eks\_monitroing\_dashboard](#input\_eks\_monitroing\_dashboard) | Dashboard for monitoring EKS cluster | `any` | `[]` | no |
| <a name="input_enable_log_base_metrics"></a> [enable\_log\_base\_metrics](#input\_enable\_log\_base\_metrics) | n/a | `bool` | `true` | no |
| <a name="input_expression_alert"></a> [expression\_alert](#input\_expression\_alert) | Add multiple metrics in one alert and add expression. | `any` | `{}` | no |
| <a name="input_health_checks"></a> [health\_checks](#input\_health\_checks) | Health\_checks endpoints and paths | `any` | `[]` | no |
| <a name="input_log_base_metrics"></a> [log\_base\_metrics](#input\_log\_base\_metrics) | Log Base Metrics creation configuration | <pre>list(object({<br/>    name           = string<br/>    pattern        = string<br/>    log_group_name = string<br/>    unit           = optional(string, "None")<br/>    dimensions     = optional(any, {})<br/>    value          = optional(string, "1")<br/>    default_value  = optional(string, "0")<br/>  }))</pre> | `[]` | no |
| <a name="input_name"></a> [name](#input\_name) | Dashboard name | `string` | n/a | yes |
| <a name="input_region"></a> [region](#input\_region) | The region where resources should be managed. In this repository it's secondary because IAM is always global. | `string` | `"eu-central-1"` | no |
| <a name="input_sns_topic_name"></a> [sns\_topic\_name](#input\_sns\_topic\_name) | SNS topic name | `string` | `"cloudwatch-alarm"` | no |

## Outputs

No outputs.
<!-- END OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
