# AWS GuardDuty

This module manages one detector and its finding filters in the provider's Region. Use [Security Hub](../security-hub) for centralized notifications and optional protection plans. Finding aggregation only collects findings from participating Regions. Enable the required services separately in each Region.

## Documentation

- [Standalone example](examples/standalone/) · [Protection plans in Security Hub](docs/protection-plans.md)
- [Changelog](../../CHANGELOG.md) · [Local verification](../../README.md#local-verification)

## Standalone use

```hcl
module "guardduty" {
  source = "dasmeta/monitoring/aws//modules/guardduty"

  detector = {
    configs = {
      finding_publishing_frequency = "ONE_HOUR"
      enable_s3_protection         = true
    }
  }
}
```

The detector manages S3 data events, EKS audit logs and EC2 malware protection by default. Set `detector.configs.manage_legacy_datasources = false` only if another owner manages those protections. The standalone module retains its AWS provider 5.0 compatibility. The [input reference](docs/protection-plans.md#existing-inputs) explains how to combine grouped settings and original inputs.

<!-- BEGINNING OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | ~> 1.3 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.0, < 7.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 5.0, < 7.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_guardduty_detector.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_detector) | resource |
| [aws_guardduty_filter.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_filter) | resource |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_detector"></a> [detector](#input\_detector) | Settings for the regional GuardDuty detector. Deprecated inputs override their matching configs fields. Supported extra\_configs override both. | <pre>object({<br/>    configs = optional(object({                                          # Configure the regional detector and its finding filters.<br/>      manage_legacy_datasources    = optional(bool, true)                # Set false only when another owner manages the three protection features.<br/>      finding_publishing_frequency = optional(string, "FIFTEEN_MINUTES") # Set the interval for publishing subsequent finding occurrences.<br/>      enable_s3_protection         = optional(bool, true)                # Monitor S3 data events for threats.<br/>      enable_kubernetes_protection = optional(bool, true)                # Analyze EKS audit logs.<br/>      enable_malware_protection    = optional(bool, true)                # Scan EBS volumes on EC2 instances with qualifying findings.<br/>      filters = optional(map(object({                                    # Configure finding filters by name.<br/>        description = optional(string)                                   # Describe the purpose of this filter.<br/>        action      = string                                             # ARCHIVE suppresses matching findings, NOOP leaves them active.<br/>        rank        = optional(number)                                   # Set the evaluation order among filters.<br/>        finding_criteria = optional(object({                             # Select the findings this filter matches.<br/>          criterion = optional(map(object({                              # Define comparisons by GuardDuty finding field.<br/>            equals                = optional(list(string))               # Match any of these values.<br/>            not_equals            = optional(list(string))               # Exclude these values.<br/>            greater_than          = optional(number)                     # Match values above this threshold.<br/>            greater_than_or_equal = optional(number)                     # Match values at or above this threshold.<br/>            less_than             = optional(number)                     # Match values below this threshold.<br/>            less_than_or_equal    = optional(number)                     # Match values at or below this threshold.<br/>          })))<br/>        }))<br/>        tags = optional(map(string)) # Apply tags to this filter.<br/>      })), {})<br/>    }), {})<br/>    extra_configs = optional(any, {}) # Override only the publishing frequency and three protection flags.<br/>  })</pre> | `{}` | no |
| <a name="input_enable_kubernetes_protection"></a> [enable\_kubernetes\_protection](#input\_enable\_kubernetes\_protection) | Deprecated: use detector.configs.enable\_kubernetes\_protection. | `bool` | `null` | no |
| <a name="input_enable_malware_protection"></a> [enable\_malware\_protection](#input\_enable\_malware\_protection) | Deprecated: use detector.configs.enable\_malware\_protection. | `bool` | `null` | no |
| <a name="input_enable_s3_protection"></a> [enable\_s3\_protection](#input\_enable\_s3\_protection) | Deprecated: use detector.configs.enable\_s3\_protection. | `bool` | `null` | no |
| <a name="input_filters"></a> [filters](#input\_filters) | Deprecated: use detector.configs.filters. | <pre>map(object({<br/>    description = optional(string)                     # Describe the purpose of this filter.<br/>    action      = string                               # ARCHIVE suppresses matching findings, NOOP leaves them active.<br/>    rank        = optional(number)                     # Set the evaluation order among filters.<br/>    finding_criteria = optional(object({               # Select the findings this filter matches.<br/>      criterion = optional(map(object({                # Define comparisons by GuardDuty finding field.<br/>        equals                = optional(list(string)) # Match any of these values.<br/>        not_equals            = optional(list(string)) # Exclude these values.<br/>        greater_than          = optional(number)       # Match values above this threshold.<br/>        greater_than_or_equal = optional(number)       # Match values at or above this threshold.<br/>        less_than             = optional(number)       # Match values below this threshold.<br/>        less_than_or_equal    = optional(number)       # Match values at or below this threshold.<br/>      })))<br/>    }))<br/>    tags = optional(map(string)) # Apply tags to this filter.<br/>  }))</pre> | `null` | no |
| <a name="input_finding_publishing_frequency"></a> [finding\_publishing\_frequency](#input\_finding\_publishing\_frequency) | Deprecated: use detector.configs.finding\_publishing\_frequency. | `string` | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_detector_id"></a> [detector\_id](#output\_detector\_id) | The ID of the GuardDuty detector |
| <a name="output_filters"></a> [filters](#output\_filters) | Map of GuardDuty filter resources (key is filter name) |
<!-- END OF PRE-COMMIT-TERRAFORM DOCS HOOK -->
