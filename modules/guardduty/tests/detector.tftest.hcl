mock_provider "aws" {}

run "standalone_defaults" {
  command = plan
  assert {
    condition = (
      aws_guardduty_detector.this.enable &&
      aws_guardduty_detector.this.finding_publishing_frequency == "FIFTEEN_MINUTES" &&
      aws_guardduty_detector.this.datasources[0].s3_logs[0].enable &&
      aws_guardduty_detector.this.datasources[0].kubernetes[0].audit_logs[0].enable &&
      aws_guardduty_detector.this.datasources[0].malware_protection[0].scan_ec2_instance_with_findings[0].ebs_volumes[0].enable
    )
    error_message = "Standalone detector and data source defaults must remain unchanged."
  }
}

run "standalone_custom_settings" {
  command = plan
  variables {
    enable_s3_protection         = false
    enable_kubernetes_protection = false
    enable_malware_protection    = false
    finding_publishing_frequency = "ONE_HOUR"
  }
  assert {
    condition = (
      aws_guardduty_detector.this.finding_publishing_frequency == "ONE_HOUR" &&
      !aws_guardduty_detector.this.datasources[0].s3_logs[0].enable &&
      !aws_guardduty_detector.this.datasources[0].kubernetes[0].audit_logs[0].enable &&
      !aws_guardduty_detector.this.datasources[0].malware_protection[0].scan_ec2_instance_with_findings[0].ebs_volumes[0].enable
    )
    error_message = "Standalone detector must still respect explicit overrides."
  }
}

run "standalone_grouped_settings" {
  command = plan
  variables {
    detector = {
      configs = {
        finding_publishing_frequency = "SIX_HOURS"
        enable_kubernetes_protection = false
        filters = {
          grouped = {
            action           = "NOOP"
            rank             = 1
            finding_criteria = { criterion = { severity = { greater_than_or_equal = 7 } } }
          }
        }
      }
    }
  }
  assert {
    condition = (
      aws_guardduty_detector.this.finding_publishing_frequency == "SIX_HOURS" &&
      aws_guardduty_detector.this.datasources[0].s3_logs[0].enable &&
      !aws_guardduty_detector.this.datasources[0].kubernetes[0].audit_logs[0].enable &&
      aws_guardduty_detector.this.datasources[0].malware_protection[0].scan_ec2_instance_with_findings[0].ebs_volumes[0].enable &&
      aws_guardduty_filter.this["grouped"].action == "NOOP" &&
      tonumber(one(one(aws_guardduty_filter.this["grouped"].finding_criteria).criterion).greater_than_or_equal) == 7
    )
    error_message = "Grouped settings must configure the filter and detector while preserving omitted defaults."
  }
}

run "legacy_inputs_override_grouped_settings" {
  command = plan
  variables {
    detector = {
      configs = {
        finding_publishing_frequency = "SIX_HOURS"
        enable_s3_protection         = true
        enable_kubernetes_protection = false
        enable_malware_protection    = true
        filters = {
          grouped = {
            action           = "NOOP"
            rank             = 1
            finding_criteria = { criterion = { severity = { greater_than_or_equal = 7 } } }
          }
        }
      }
    }
    finding_publishing_frequency = "FIFTEEN_MINUTES"
    enable_s3_protection         = false
    enable_kubernetes_protection = true
    enable_malware_protection    = false
    filters                      = {}
  }
  assert {
    condition = (
      aws_guardduty_detector.this.finding_publishing_frequency == "FIFTEEN_MINUTES" &&
      !aws_guardduty_detector.this.datasources[0].s3_logs[0].enable &&
      aws_guardduty_detector.this.datasources[0].kubernetes[0].audit_logs[0].enable &&
      !aws_guardduty_detector.this.datasources[0].malware_protection[0].scan_ec2_instance_with_findings[0].ebs_volumes[0].enable &&
      length(aws_guardduty_filter.this) == 0
    )
    error_message = "Explicit legacy flags, frequency and an empty filter map must override grouped values."
  }
}

run "scalar_overrides_preserve_legacy_filters" {
  command = plan
  variables {
    detector = {
      configs = {
        finding_publishing_frequency = "SIX_HOURS"
        enable_s3_protection         = true
      }
      extra_configs = {
        finding_publishing_frequency = "ONE_HOUR"
        enable_s3_protection         = false
        enable_kubernetes_protection = true
        enable_malware_protection    = false
      }
    }
    finding_publishing_frequency = "FIFTEEN_MINUTES"
    enable_kubernetes_protection = false
    filters = {
      legacy = {
        action           = "NOOP"
        rank             = 1
        finding_criteria = { criterion = { severity = { greater_than_or_equal = 7 } } }
      }
    }
  }
  assert {
    condition = (
      aws_guardduty_detector.this.finding_publishing_frequency == "ONE_HOUR" &&
      !aws_guardduty_detector.this.datasources[0].s3_logs[0].enable &&
      aws_guardduty_detector.this.datasources[0].kubernetes[0].audit_logs[0].enable &&
      !aws_guardduty_detector.this.datasources[0].malware_protection[0].scan_ec2_instance_with_findings[0].ebs_volumes[0].enable &&
      aws_guardduty_filter.this["legacy"].action == "NOOP"
    )
    error_message = "Allowed scalar overrides must win without losing legacy filters."
  }
}

run "delegate_feature_management" {
  command = plan
  variables {
    detector = { configs = { manage_legacy_datasources = false } }
  }
  assert {
    condition     = aws_guardduty_detector.this.enable && !local.detector.manage_legacy_datasources
    error_message = "Transferring feature management must keep the existing detector enabled."
  }
}

run "reject_ownership_override" {
  command = plan
  variables {
    detector = { extra_configs = { manage_legacy_datasources = false } }
  }
  expect_failures = [var.detector]
}

run "reject_filters_override" {
  command = plan
  variables {
    detector = { extra_configs = { filters = {} } }
  }
  expect_failures = [var.detector]
}

run "reject_invalid_frequency_override" {
  command = plan
  variables {
    detector = { extra_configs = { finding_publishing_frequency = "DAILY" } }
  }
  expect_failures = [var.detector]
}

run "reject_string_protection_override" {
  command = plan
  variables {
    detector = { extra_configs = { enable_s3_protection = "false" } }
  }
  expect_failures = [var.detector]
}
