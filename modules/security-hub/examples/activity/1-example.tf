module "security_hub" {
  source = "../.."

  name = "example-security-hub"

  # This example assumes an existing hub. It still creates a custom action.
  # In an existing module call, copy only the security_activity block.
  enable_security_hub                    = false
  enable_security_hub_finding_aggregator = false
  enabled_standards                      = []
  config                                 = { enabled = false }
  inspector                              = { enabled = false }

  security_activity = {
    enabled = true
    configs = {
      failure_topic_arn = var.failure_topic_arn
      routes = {
        security_operations = {
          topic_arn         = var.activity_topic_arn
          severities        = ["P1", "P2"]
          digest            = true
          digest_severities = ["P3", "INFO"]
        }
      }
      rules = {
        access_key = { severity = "P2", include_failures = false }
        waf_change = { severity = "INFO" }
      }
    }

    # Optional regional policy. Keep the other access_key settings.
    extra_configs = {
      rules = {
        access_key = { severity = "P1" }
      }
    }
  }
}
