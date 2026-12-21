variable "security_activity" {
  type = object({
    enabled = optional(bool, false)                                                                                  # Create activity resources independently of Security Hub finding delivery.
    configs = optional(object({                                                                                      # Collection, thresholds and delivery settings.
      categories = optional(set(string), ["iam", "authentication", "tampering", "network", "sensitive_data", "eks"]) # Select which groups of rules to evaluate.
      rules = optional(map(object({                                                                                  # Override the built-in catalog by rule ID.
        enabled          = optional(bool, true)                                                                      # Collect this rule when its category is selected.
        severity         = optional(string)                                                                          # Replace the priority defined by the catalog.
        include_failures = optional(bool, false)                                                                     # Include failed calls as attempts for this rule.
      })), {})
      failed_login_threshold    = optional(number, 5)                           # Failed sign-ins by one actor before alerting.
      access_denied_threshold   = optional(number, 10)                          # Denied requests by one actor before alerting.
      evaluation_window_minutes = optional(number, 5)                           # Sliding time window for counting failures.
      cooldown_minutes          = optional(number, 15)                          # Minimum time between alerts for the same group.
      sensitive_ports           = optional(set(number), [22, 3389, 5985, 5986]) # Administrative ports to check for public access.
      eks_audit_log_groups      = optional(set(string), [])                     # Existing EKS control plane log groups to subscribe to.
      exceptions = optional(list(object({                                       # Suppress a specific action by an approved identity.
        rule      = string                                                      # Catalog ID to suppress.
        principal = string                                                      # Exact IAM identity ARN or service principal.
        reason    = string                                                      # Document why this exception is permitted.
      })), [])
      routes = optional(map(object({                                          # Send activity to selected chat, paging or SNS destinations.
        severities        = optional(set(string), ["P1", "P2", "P3"])         # Priorities for immediate delivery. Use [] for digest only.
        categories        = optional(set(string), [])                         # Limit this route to selected categories. Empty includes all.
        digest            = optional(bool, false)                             # Send a daily count summary to this destination.
        digest_severities = optional(set(string), ["P1", "P2", "P3", "INFO"]) # Priorities to count in the summary.
        topic_arn         = optional(string)                                  # Existing regional SNS topic for a custom route.
      })), {})
      digest_hour_utc    = optional(number, 8)       # Hour to send the previous UTC day’s summary.
      failure_topic_arn  = optional(string)          # Independent SNS topic for delivery failures.
      forward_to_bus_arn = optional(string)          # Forward to another Region instead of processing locally.
      source_regions     = optional(set(string), []) # Accept forwarded events from these additional Regions.
    }), {})
    extra_configs = optional(any, {}) # Final per-rule overrides by ID. Other settings require configs.
  })
  default     = {}
  nullable    = false
  description = "Optional same-account CloudTrail and EKS audit monitoring. Requires an existing logging trail for AWS events. Routes are explicit and independent of finding delivery."

  validation {
    condition = alltrue([
      for n in [var.security_activity.configs.failed_login_threshold, var.security_activity.configs.access_denied_threshold] :
      n >= 1 && n <= 1000 && floor(n) == n
      ]) && alltrue([
      for n in [var.security_activity.configs.evaluation_window_minutes, var.security_activity.configs.cooldown_minutes] :
      n >= 1 && n <= 1440 && floor(n) == n
    ]) && contains(range(24), var.security_activity.configs.digest_hour_utc)
    error_message = "Use integer thresholds from 1 to 1000, window and cooldown from 1 to 1440 minutes and a UTC digest hour from 0 to 23."
  }
  validation {
    condition = (
      length(var.security_activity.configs.categories) > 0 &&
      length(setsubtract(var.security_activity.configs.categories, ["iam", "authentication", "tampering", "network", "sensitive_data", "eks"])) == 0 &&
      alltrue([for port in var.security_activity.configs.sensitive_ports : floor(port) == port && port >= 1 && port <= 65535]) &&
      alltrue([for group in var.security_activity.configs.eks_audit_log_groups : can(regex("^/aws/eks/[a-zA-Z0-9_-]+/cluster$", group))]) &&
      (length(var.security_activity.configs.eks_audit_log_groups) == 0 || contains(var.security_activity.configs.categories, "eks")) &&
      alltrue([for region in var.security_activity.configs.source_regions : can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", region))])
    )
    error_message = "Choose valid activity categories, port numbers, source regions and EKS control plane log group names. Audit sources require the eks category."
  }
  validation {
    condition = alltrue([for rule in values(var.security_activity.configs.rules) :
      (rule.severity == null ? true : contains(["P1", "P2", "P3", "INFO"], rule.severity))
    ])
    error_message = "Use P1, P2, P3 or INFO for the priority of a rule."
  }
  validation {
    condition = alltrue([for entry in var.security_activity.configs.exceptions :
      can(regex("^(arn:[a-z0-9-]+:iam::[0-9]{12}:(role|user)/[a-zA-Z0-9_+=,.@/-]+|[a-z0-9.-]+[.]amazonaws[.]com([.]cn)?)$", entry.principal)) &&
      length(trimspace(entry.reason)) > 0
    ])
    error_message = "Each exception needs one rule ID, an exact IAM user or role ARN or AWS service principal, and a reason. Wildcards are forbidden."
  }
  validation {
    condition = alltrue([for channel, route in var.security_activity.configs.routes :
      can(regex("^[a-z][a-z0-9_-]{0,39}$", channel)) &&
      (contains(["slack", "teams", "opsgenie"], channel) ? route.topic_arn == null : can(regex("^arn:[a-z0-9-]+:sns:[a-z0-9-]+:[0-9]{12}:[a-zA-Z0-9_-]+$", route.topic_arn))) &&
      ((route.digest && length(route.digest_severities) > 0) || length(route.severities) > 0) &&
      length(setsubtract(setunion(route.severities, route.digest_severities), ["P1", "P2", "P3", "INFO"])) == 0 &&
      length(setsubtract(route.categories, var.security_activity.configs.categories)) == 0
    ])
    error_message = "Use slack, teams or opsgenie, or a named standard SNS topic ARN. Select valid severities or a digest and use enabled categories."
  }
  validation {
    condition = !var.security_activity.enabled || (var.security_activity.configs.forward_to_bus_arn == null ?
      length(var.security_activity.configs.routes) > 0 :
      length(var.security_activity.configs.routes) == 0 && length(var.security_activity.configs.eks_audit_log_groups) == 0 &&
      length(var.security_activity.configs.source_regions) == 0 && can(regex("^arn:[a-z0-9-]+:events:[a-z0-9-]+:[0-9]{12}:event-bus/default$", var.security_activity.configs.forward_to_bus_arn))
    )
    error_message = "An enabled monitor needs routes, or a remote default event bus for forwarding only. Audit subscriptions and source_regions belong on a processing instance."
  }
  validation {
    condition = try(
      length(setsubtract(keys(var.security_activity.extra_configs), ["rules"])) == 0 &&
      alltrue([for id in keys(try(var.security_activity.extra_configs.rules, {})) :
        alltrue([for key in keys(var.security_activity.extra_configs.rules[id]) :
          key == "severity" ? contains(["P1", "P2", "P3", "INFO"], var.security_activity.extra_configs.rules[id][key]) :
          contains(["enabled", "include_failures"], key) && contains([true, false], var.security_activity.extra_configs.rules[id][key])
        ])
      ]), false
    )
    error_message = "Only extra_configs.rules is supported. Each rule accepts enabled and include_failures booleans and a P1, P2, P3 or INFO severity."
  }
}
