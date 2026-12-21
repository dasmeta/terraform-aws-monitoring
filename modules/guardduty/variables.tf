variable "detector" {
  type = object({
    configs = optional(object({                                          # Configure the regional detector and its finding filters.
      manage_legacy_datasources    = optional(bool, true)                # Set false only when another owner manages the three protection features.
      finding_publishing_frequency = optional(string, "FIFTEEN_MINUTES") # Set the interval for publishing subsequent finding occurrences.
      enable_s3_protection         = optional(bool, true)                # Monitor S3 data events for threats.
      enable_kubernetes_protection = optional(bool, true)                # Analyze EKS audit logs.
      enable_malware_protection    = optional(bool, true)                # Scan EBS volumes on EC2 instances with qualifying findings.
      filters = optional(map(object({                                    # Configure finding filters by name.
        description = optional(string)                                   # Describe the purpose of this filter.
        action      = string                                             # ARCHIVE suppresses matching findings, NOOP leaves them active.
        rank        = optional(number)                                   # Set the evaluation order among filters.
        finding_criteria = optional(object({                             # Select the findings this filter matches.
          criterion = optional(map(object({                              # Define comparisons by GuardDuty finding field.
            equals                = optional(list(string))               # Match any of these values.
            not_equals            = optional(list(string))               # Exclude these values.
            greater_than          = optional(number)                     # Match values above this threshold.
            greater_than_or_equal = optional(number)                     # Match values at or above this threshold.
            less_than             = optional(number)                     # Match values below this threshold.
            less_than_or_equal    = optional(number)                     # Match values at or below this threshold.
          })))
        }))
        tags = optional(map(string)) # Apply tags to this filter.
      })), {})
    }), {})
    extra_configs = optional(any, {}) # Override only the publishing frequency and three protection flags.
  })
  default     = {}
  nullable    = false
  description = "Settings for the regional GuardDuty detector. Deprecated inputs override their matching configs fields. Supported extra_configs override both."

  validation {
    condition = try(alltrue([
      for key in keys(var.detector.extra_configs) :
      key == "finding_publishing_frequency" ? contains(["FIFTEEN_MINUTES", "ONE_HOUR", "SIX_HOURS"], var.detector.extra_configs[key]) : (
        contains(["enable_s3_protection", "enable_kubernetes_protection", "enable_malware_protection"], key) &&
        (var.detector.extra_configs[key] == true || var.detector.extra_configs[key] == false)
      )
    ]), false)
    error_message = "detector.extra_configs accepts only finding_publishing_frequency (FIFTEEN_MINUTES, ONE_HOUR, SIX_HOURS) and boolean enable_s3_protection, enable_kubernetes_protection or enable_malware_protection."
  }
}

variable "finding_publishing_frequency" {
  type        = string
  default     = null
  description = "Deprecated: use detector.configs.finding_publishing_frequency."
}

variable "enable_s3_protection" {
  type        = bool
  default     = null
  description = "Deprecated: use detector.configs.enable_s3_protection."
}

variable "enable_kubernetes_protection" {
  type        = bool
  default     = null
  description = "Deprecated: use detector.configs.enable_kubernetes_protection."
}

variable "enable_malware_protection" {
  type        = bool
  default     = null
  description = "Deprecated: use detector.configs.enable_malware_protection."
}

variable "filters" {
  type = map(object({
    description = optional(string)                     # Describe the purpose of this filter.
    action      = string                               # ARCHIVE suppresses matching findings, NOOP leaves them active.
    rank        = optional(number)                     # Set the evaluation order among filters.
    finding_criteria = optional(object({               # Select the findings this filter matches.
      criterion = optional(map(object({                # Define comparisons by GuardDuty finding field.
        equals                = optional(list(string)) # Match any of these values.
        not_equals            = optional(list(string)) # Exclude these values.
        greater_than          = optional(number)       # Match values above this threshold.
        greater_than_or_equal = optional(number)       # Match values at or above this threshold.
        less_than             = optional(number)       # Match values below this threshold.
        less_than_or_equal    = optional(number)       # Match values at or below this threshold.
      })))
    }))
    tags = optional(map(string)) # Apply tags to this filter.
  }))
  default     = null
  description = "Deprecated: use detector.configs.filters."
}
