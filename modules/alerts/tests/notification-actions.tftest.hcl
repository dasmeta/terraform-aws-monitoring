mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { name = "eu-central-1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
}

variables {
  health_checks = [{ host = "example.com" }]
  alerts = [
    { name = "example-standard", source = "AWS/VPN/TunnelState", filters = {}, statistic = "min" },
    { name = "example-anomaly", source = "AWS/EC2/CPUUtilization", filters = {}, anomaly_detection = true },
    { name = "example-log", source = "LogBasedMetrics/example", filters = {}, log_based_metric = true }
  ]
  expression_alert = {
    "example-expression" = {
      equation  = "gt"
      threshold = 1
      metrics   = [{ id = "e1", expression = "1+1", return_data = true }]
    }
  }
}

run "legacy_defaults" {
  command = plan
}

run "null_fields" {
  command = plan
  variables {
    notification_actions = { alarm = null, ok = null, insufficient_data = null }
  }
}

run "independent_overrides" {
  command = plan
  variables {
    notification_actions = {
      alarm             = ["arn:aws:sns:eu-central-1:123456789012:example-support", "arn:aws:sns:eu-central-1:123456789012:example-incidents"]
      ok                = ["arn:aws:sns:eu-central-1:123456789012:example-recovery"]
      insufficient_data = ["arn:aws:sns:eu-central-1:123456789012:example-telemetry"]
    }
  }
}

run "partial_override" {
  command = plan
  variables {
    notification_actions = { alarm = ["arn:aws:sns:eu-central-1:123456789012:example-incidents"] }
  }
}

run "empty_lists" {
  command = plan
  variables {
    notification_actions = { alarm = [], ok = [], insufficient_data = [] }
  }
}

run "disabled_actions" {
  command = plan
  variables {
    notification_actions = {
      alarm             = ["arn:aws:sns:eu-central-1:123456789012:example-incidents"]
      ok                = ["arn:aws:sns:eu-central-1:123456789012:example-incidents"]
      insufficient_data = ["arn:aws:sns:eu-central-1:123456789012:example-telemetry"]
    }
    enable_alarm_actions             = false
    enable_ok_actions                = false
    enable_insufficient_data_actions = false
  }
}

run "per_alert_missing_override" {
  command = plan
  variables {
    enable_insufficient_data_actions = false
    notification_actions             = { insufficient_data = ["arn:aws:sns:eu-central-1:123456789012:example-telemetry"] }
    alerts = [
      { name = "example-standard", source = "AWS/VPN/TunnelState", filters = {}, enable_insufficient_data_actions = true },
      { name = "example-anomaly", source = "AWS/EC2/CPUUtilization", filters = {}, anomaly_detection = true, enable_insufficient_data_actions = true },
      { name = "example-log", source = "LogBasedMetrics/example", filters = {}, log_based_metric = true, enable_insufficient_data_actions = true }
    ]
  }
}

run "null_object" {
  command = plan
  variables {
    notification_actions = null
  }
}

run "custom_fallback" {
  command = plan
  variables {
    sns_topic = "example-custom-support"
  }
}

run "per_alert_missing_disabled" {
  command = plan
  variables {
    alerts = [
      { name = "example-standard", source = "AWS/VPN/TunnelState", filters = {}, enable_insufficient_data_actions = false },
      { name = "example-anomaly", source = "AWS/EC2/CPUUtilization", filters = {}, anomaly_detection = true, enable_insufficient_data_actions = false },
      { name = "example-log", source = "LogBasedMetrics/example", filters = {}, log_based_metric = true, enable_insufficient_data_actions = false }
    ]
  }
}
