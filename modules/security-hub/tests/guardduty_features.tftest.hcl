mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { name = "eu-central-1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

mock_provider "archive" {}

override_module {
  target = module.activity_router
}

override_module {
  target = module.activity_opsgenie
}

variables {
  name                                   = "example-security"
  config                                 = { enabled = false }
  inspector                              = { enabled = false }
  enabled_standards                      = []
  enable_security_hub_finding_aggregator = false
}

run "no_detector_by_default" {
  command = plan
  assert {
    condition = (
      length(module.guardduty) == 0 &&
      length(aws_guardduty_detector_feature.this) == 0 &&
      length(aws_guardduty_malware_protection_plan.s3) == 0
    )
    error_message = "New GuardDuty resources must be opt-in."
  }
}

run "existing_detector_keeps_legacy_ownership" {
  command = plan
  variables {
    guardduty = {
      enabled                   = true
      enable_malware_protection = false
      filters = {
        sample = {
          action           = "NOOP"
          rank             = 1
          finding_criteria = { criterion = { severity = { greater_than_or_equal = 7 } } }
        }
      }
    }
  }
  assert {
    condition = (
      length(module.guardduty) == 1 &&
      module.guardduty[0].filters["sample"].action == "NOOP" &&
      length(aws_guardduty_detector_feature.this) == 0 &&
      length(aws_guardduty_malware_protection_plan.s3) == 0
    )
    error_message = "Legacy callers should retain their detector and filters without new resources."
  }
}

run "migrate_preserving_explicit_false_and_omitted_flags" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = {
        manage_detector_features     = true
        enable_kubernetes_protection = false
      }
    }
  }
  assert {
    condition = (
      length(aws_guardduty_detector_feature.this) == 3 &&
      aws_guardduty_detector_feature.this["EKS_AUDIT_LOGS"].status == "DISABLED" &&
      aws_guardduty_detector_feature.this["S3_DATA_EVENTS"].status == "ENABLED" &&
      aws_guardduty_detector_feature.this["EBS_MALWARE_PROTECTION"].status == "ENABLED"
    )
    error_message = "The three existing flags must transfer intact and no other settings should become managed."
  }
}

run "unified_runtime_and_optional_features" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = {
        manage_detector_features  = true
        enable_runtime_monitoring = true
        runtime_agent_management  = { eks = true, ec2 = false, ecs_fargate = true }
        enable_rds_protection     = true
        enable_lambda_protection  = false
        enable_malware_protection = false
        enable_s3_protection      = false
      }
    }
  }
  assert {
    condition = (
      length(aws_guardduty_detector_feature.this) == 6 &&
      !contains(keys(aws_guardduty_detector_feature.this), "EKS_RUNTIME_MONITORING") &&
      aws_guardduty_detector_feature.this["RUNTIME_MONITORING"].status == "ENABLED" &&
      aws_guardduty_detector_feature.this["RDS_LOGIN_EVENTS"].status == "ENABLED" &&
      aws_guardduty_detector_feature.this["LAMBDA_NETWORK_LOGS"].status == "DISABLED" &&
      aws_guardduty_detector_feature.this["EBS_MALWARE_PROTECTION"].status == "DISABLED" &&
      aws_guardduty_detector_feature.this["S3_DATA_EVENTS"].status == "DISABLED" &&
      { for a in aws_guardduty_detector_feature.this["RUNTIME_MONITORING"].additional_configuration : a.name => a.status } == {
        EKS_ADDON_MANAGEMENT         = "ENABLED"
        EC2_AGENT_MANAGEMENT         = "DISABLED"
        ECS_FARGATE_AGENT_MANAGEMENT = "ENABLED"
      }
    )
    error_message = "Only unified runtime should configure agents. Each enabled and disabled status must be respected."
  }
}

run "agent_opt_in_is_individual" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = {
        manage_detector_features  = true
        enable_runtime_monitoring = true
        runtime_agent_management  = { eks = true }
      }
    }
  }
  assert {
    condition     = one(aws_guardduty_detector_feature.this["RUNTIME_MONITORING"].additional_configuration).name == "EKS_ADDON_MANAGEMENT"
    error_message = "Omitting an agent must leave its configuration out of the request."
  }
}

run "s3_plans_are_independent" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = {
        enable_s3_protection = false
        s3_malware_protection = {
          "example-uploads" = {
            role_arn        = "arn:aws:iam::111122223333:role/security/scan-uploads"
            object_prefixes = ["incoming/"]
          }
          "example-backups" = { role_arn = "arn:aws:iam::111122223333:role/scan-backups" }
        }
      }
    }
  }
  assert {
    condition = (
      length(aws_guardduty_detector_feature.this) == 0 &&
      length(aws_guardduty_malware_protection_plan.s3) == 2 &&
      aws_guardduty_malware_protection_plan.s3["example-uploads"].role == "arn:aws:iam::111122223333:role/security/scan-uploads" &&
      one(aws_guardduty_malware_protection_plan.s3["example-uploads"].protected_resource[0].s3_bucket[0].object_prefixes) == "incoming/" &&
      aws_guardduty_malware_protection_plan.s3["example-backups"].protected_resource[0].s3_bucket[0].bucket_name == "example-backups" &&
      length(aws_guardduty_malware_protection_plan.s3["example-backups"].protected_resource[0].s3_bucket[0].object_prefixes) == 0
    )
    error_message = "Only selected buckets should be scanned using their respective permissions and prefixes."
  }
}

run "reject_unmanaged_flags" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = { enable_runtime_monitoring = false }
    }
  }
  expect_failures = [var.guardduty]
}

run "reject_agents_without_runtime" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = { manage_detector_features = true, enable_runtime_monitoring = false, runtime_agent_management = { ec2 = true } }
    }
  }
  expect_failures = [var.guardduty]
}

run "reject_disabled_detector" {
  command = plan
  variables {
    guardduty = {
      configs = { manage_detector_features = true }
    }
  }
  expect_failures = [var.guardduty]
}

run "reject_excessive_prefixes" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = {
        s3_malware_protection = {
          "example-uploads" = {
            role_arn        = "arn:aws:iam::111122223333:role/example"
            object_prefixes = ["a", "b", "c", "d", "e", "f"]
          }
        }
      }
    }
  }
  expect_failures = [var.guardduty]
}

run "reject_cross_account_scan_role" {
  command = plan
  variables {
    guardduty = {
      enabled = true
      configs = { s3_malware_protection = { "example-uploads" = { role_arn = "arn:aws:iam::444455556666:role/example" } } }
    }
  }
  expect_failures = [aws_guardduty_malware_protection_plan.s3["example-uploads"]]
}

run "mixed_detector_settings_preserve_legacy_values" {
  command = plan
  variables {
    guardduty = {
      enabled                      = true
      enable_kubernetes_protection = false
      enable_s3_protection         = true
      finding_publishing_frequency = "ONE_HOUR"
      filters                      = {}
      configs = {
        manage_detector_features     = true
        enable_kubernetes_protection = true
        enable_s3_protection         = false
        finding_publishing_frequency = "SIX_HOURS"
        filters                      = { example = { action = "NOOP" } }
      }
    }
  }
  assert {
    condition = (
      length(module.guardduty[0].filters) == 0 &&
      local.guardduty.finding_publishing_frequency == "ONE_HOUR" &&
      aws_guardduty_detector_feature.this["EKS_AUDIT_LOGS"].status == "DISABLED" &&
      aws_guardduty_detector_feature.this["S3_DATA_EVENTS"].status == "ENABLED"
    )
    error_message = "Existing explicit false, true, frequency and empty filter selections must win over grouped defaults."
  }
}

run "final_protection_and_agent_overrides" {
  command = plan
  variables {
    guardduty = {
      enabled                   = true
      enable_malware_protection = true
      configs = {
        manage_detector_features  = true
        enable_runtime_monitoring = true
        runtime_agent_management  = { eks = true, ec2 = true }
      }
      extra_configs = {
        enable_malware_protection = false
        runtime_agent_management  = { ec2 = false }
      }
    }
  }
  assert {
    condition = (
      aws_guardduty_detector_feature.this["EBS_MALWARE_PROTECTION"].status == "DISABLED" &&
      { for a in aws_guardduty_detector_feature.this["RUNTIME_MONITORING"].additional_configuration : a.name => a.status } == {
        EKS_ADDON_MANAGEMENT = "ENABLED"
        EC2_AGENT_MANAGEMENT = "DISABLED"
      }
    )
    error_message = "The final override must win without removing other runtime agents."
  }
}

run "reject_detector_ownership_override" {
  command = plan
  variables {
    guardduty = { enabled = true, extra_configs = { manage_detector_features = true } }
  }
  expect_failures = [var.guardduty]
}

run "reject_agent_override_without_runtime" {
  command = plan
  variables {
    guardduty = { enabled = true, extra_configs = { runtime_agent_management = { eks = true } } }
  }
  expect_failures = [var.guardduty]
}
