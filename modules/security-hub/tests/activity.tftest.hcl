# Mock AWS and exercise the actual Lambda and notification modules in local plans.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { name = "eu-central-1" }
  }
  mock_data "aws_partition" {
    defaults = { id = "aws", partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:eu-central-1:111122223333:example-activity-dlq"
      id  = "https://sqs.eu-central-1.amazonaws.com/111122223333/example-activity-dlq"
    }
  }
}

variables {
  name                                   = "example-security"
  enable_security_hub                    = false
  enable_security_hub_finding_aggregator = false
  config                                 = { enabled = false }
  inspector                              = { enabled = false }
  enabled_standards                      = []
}

run "disabled_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_cloudwatch_event_rule.activity) == 0 &&
      length(aws_cloudwatch_event_rule.activity_digest) == 0 &&
      length(aws_cloudwatch_event_target.activity) == 0 &&
      length(aws_cloudwatch_log_subscription_filter.activity) == 0 &&
      length(aws_sqs_queue.activity) == 0 && length(aws_cloudwatch_metric_alarm.activity) == 0 &&
      length(aws_dynamodb_table.activity) == 0 &&
      length(aws_iam_role.activity_forward) == 0 &&
      length(aws_sns_topic.activity_channel) == 0 &&
      length(aws_sns_topic_subscription.activity_channel) == 0 &&
      length(module.activity_router) == 0 && length(module.activity_opsgenie) == 0
    )
    error_message = "Existing callers must not create activity resources."
  }
}

run "external_sns_only_and_default_event_filtering" {
  command = plan
  variables {
    name = "example-security-monitoring-long-name"
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes            = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }

  assert {
    condition = (
      length(module.activity_router) == 1 && length(module.activity_opsgenie) == 0 &&
      length(aws_dynamodb_table.activity) == 1 && aws_dynamodb_table.activity[0].billing_mode == "PAY_PER_REQUEST" &&
      length(aws_sns_topic.activity_channel) == 0 && length(aws_sns_topic_subscription.activity_channel) == 0 &&
      length(aws_cloudwatch_event_rule.activity_digest) == 0 &&
      length(aws_cloudwatch_log_subscription_filter.activity) == 0 &&
      local.activity_failure == "arn:aws:sns:eu-central-1:111122223333:example-failure" &&
      aws_cloudwatch_metric_alarm.activity["queue"].namespace == "AWS/SQS" &&
      aws_cloudwatch_metric_alarm.activity["lambda-router"].metric_name == "Errors" &&
      alltrue([for alarm in aws_cloudwatch_metric_alarm.activity : contains(alarm.alarm_actions, local.activity_failure)]) &&
      local.activity_topics.existing == "arn:aws:sns:eu-central-1:111122223333:example-security" &&
      contains(keys(local.activity_rules), "access_key") &&
      alltrue([for id in ["secret_read", "object_read", "cross_account_role"] : !contains(keys(local.activity_rules), id)]) &&
      aws_cloudwatch_event_rule.activity["iam-write"].state == "ENABLED" &&
      alltrue([for rule in aws_cloudwatch_event_rule.activity :
        length(rule.name) <= 64 && length(rule.event_pattern) <= 2048 &&
        jsondecode(rule.event_pattern).account[0] == "111122223333" &&
        jsondecode(rule.event_pattern).region[0] == "eu-central-1" &&
        !can(regex("GetSecretValue|GetObject|aws[.]sts", rule.event_pattern))
      ]) &&
      alltrue([for target in aws_cloudwatch_event_target.activity :
        length(target.dead_letter_config) == 1 &&
        one(target.retry_policy).maximum_retry_attempts > 0
      ])
    )
    error_message = "External SNS routing must reuse the named topic and exclude noisy reads until selected."
  }
}

run "explicit_read_only_rules_and_scoped_exception" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        categories        = ["sensitive_data"]
        source_regions    = ["us-east-1"]
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes            = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
        rules             = { secret_read = { severity = "P2" }, bucket_policy = { enabled = false } }
        exceptions = [{
          rule      = "secret_read"
          principal = "arn:aws:iam::111122223333:role/example-reader"
          reason    = "Approved scheduled read"
        }]
      }
    }
  }
  assert {
    condition = (
      aws_cloudwatch_event_rule.activity["sensitive_data-all"].state == "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS" &&
      strcontains(aws_cloudwatch_event_rule.activity["sensitive_data-all"].event_pattern, "GetSecretValue") &&
      contains(jsondecode(aws_cloudwatch_event_rule.activity["sensitive_data-all"].event_pattern).region, "us-east-1") &&
      !contains(keys(local.activity_rules), "bucket_policy") &&
      !contains(keys(local.activity_rules), "access_key")
    )
    error_message = "Read-only management events need the extended EventBridge state and explicit category and rule filtering."
  }
}

run "independent_chat_opsgenie_audit_and_daily_digest" {
  command = plan
  variables {
    alarm_actions = {
      enabled        = true
      teams_webhooks = [sensitive("https://example.invalid/teams")]
      slack_webhooks = [{
        instance_key = "security"
        channel      = "example"
        username     = "example"
        hook_url     = sensitive("https://example.invalid/slack")
      }]
    }
    finding_delivery = { opsgenie_api_key = sensitive("example-api-key") }
    security_activity = {
      enabled = true
      configs = {
        categories           = ["eks"]
        eks_audit_log_groups = ["/aws/eks/example/cluster"]
        digest_hour_utc      = 17
        failure_topic_arn    = "arn:aws:sns:eu-central-1:111122223333:independent-health"
        routes = {
          slack    = { severities = [], digest = true }
          teams    = { severities = ["P2", "P3"] }
          opsgenie = { severities = ["P1"] }
        }
      }
    }
  }
  assert {
    condition = (
      length(aws_sns_topic.activity_channel) == 3 &&
      length(aws_sns_topic_subscription.activity_channel) == 3 &&
      length(aws_lambda_permission.activity_channel) == 3 &&
      contains(keys(aws_cloudwatch_event_target.activity), "daily") &&
      aws_cloudwatch_metric_alarm.activity["sns-teams"].metric_name == "NumberOfNotificationsFailed" &&
      aws_cloudwatch_metric_alarm.activity["lambda-opsgenie"].metric_name == "Errors" &&
      alltrue([for sub in aws_sns_topic_subscription.activity_channel :
        sub.protocol == "lambda"
      ]) &&
      length(module.activity_opsgenie) == 1 && length(module.finding_router) == 0 &&
      aws_cloudwatch_event_rule.activity_digest[0].schedule_expression == "cron(0 17 * * ? *)" &&
      length(aws_cloudwatch_log_subscription_filter.activity) == 1 &&
      strcontains(aws_cloudwatch_log_subscription_filter.activity["/aws/eks/example/cluster"].filter_pattern, "rbac.authorization.k8s.io") &&
      aws_lambda_permission.activity_audit["/aws/eks/example/cluster"].source_account == "111122223333"
    )
    error_message = "Only selected chat and Opsgenie functions should receive activity, with dedicated audit input and one daily schedule."
  }
}

run "forwarding_has_no_local_processing_or_notifications" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        categories         = ["iam"]
        forward_to_bus_arn = "arn:aws:events:us-east-1:111122223333:event-bus/default"
        failure_topic_arn  = "arn:aws:sns:eu-central-1:111122223333:example-failure"
      }
    }
  }
  assert {
    condition = (
      length(module.activity_router) == 0 && length(aws_dynamodb_table.activity) == 0 &&
      length(aws_sns_topic.activity_channel) == 0 && length(aws_lambda_permission.activity_events) == 0 &&
      length(aws_cloudwatch_event_rule.activity_digest) == 0 && length(aws_sqs_queue.activity) == 1 &&
      length(aws_iam_role.activity_forward) == 1 &&
      aws_cloudwatch_event_target.activity["iam-write"].arn == var.security_activity.configs.forward_to_bus_arn &&
      jsondecode(aws_iam_role_policy.activity_forward[0].policy).Statement[0].Resource == var.security_activity.configs.forward_to_bus_arn
    )
    error_message = "Forwarders should have only the selected bus as a delivery target and keep their own failure queue."
  }
}

run "reject_wildcard_principal" {
  command = plan
  variables {
    security_activity = { configs = { exceptions = [{ rule = "iam_user", principal = "arn:aws:iam::111122223333:role/*", reason = "Automation" }] } }
  }
  expect_failures = [var.security_activity]
}

run "reject_undocumented_exception" {
  command = plan
  variables {
    security_activity = { configs = { exceptions = [{ rule = "iam_user", principal = "lambda.amazonaws.com", reason = "  " }] } }
  }
  expect_failures = [var.security_activity]
}

run "reject_invalid_threshold" {
  command = plan
  variables {
    security_activity = { configs = { failed_login_threshold = 0 } }
  }
  expect_failures = [var.security_activity]
}

run "reject_unknown_rule" {
  command = plan
  variables {
    security_activity = { configs = { rules = { typo = {} } } }
  }
  expect_failures = [output.security_activity]
}

run "reject_mixed_forwarding" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        forward_to_bus_arn = "arn:aws:events:us-east-1:111122223333:event-bus/default"
        failure_topic_arn  = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes             = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  expect_failures = [var.security_activity]
}

run "reject_missing_failure_topic" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        routes = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  expect_failures = [aws_sqs_queue.activity]
}

run "reject_duplicate_destinations" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes = {
          primary   = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" }
          secondary = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" }
        }
      }
    }
  }
  expect_failures = [aws_dynamodb_table.activity]
}

run "reject_cross_account_topic" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes            = { other = { topic_arn = "arn:aws:sns:eu-central-1:444455556666:example-security" } }
      }
    }
  }
  expect_failures = [aws_dynamodb_table.activity]
}

run "reject_recursive_failure_topic" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security"
        routes            = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  expect_failures = [aws_sqs_queue.activity]
}

run "reject_missing_chat_notifier" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-failure"
        routes            = { slack = {} }
      }
    }
  }
  expect_failures = [aws_sns_topic.activity_channel]
}

run "reject_malformed_failure_topic" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:invalid.fifo"
        routes            = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  expect_failures = [aws_sqs_queue.activity]
}

run "reject_email_on_default_failure_path" {
  command = plan
  variables {
    alarm_actions = { enabled = true, email_addresses = ["example@example.invalid"] }
    security_activity = {
      enabled = true
      configs = {
        routes = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  expect_failures = [aws_sqs_queue.activity]
}

run "disabled_kubernetes_rules_create_no_audit_subscriptions" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn    = "arn:aws:sns:eu-central-1:111122223333:independent-health"
        categories           = ["eks"]
        eks_audit_log_groups = ["/aws/eks/example/cluster"]
        rules                = { aws_auth = { enabled = false }, kubernetes_rbac = { enabled = false } }
        routes               = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-security" } }
      }
    }
  }
  assert {
    condition     = length(aws_cloudwatch_log_subscription_filter.activity) == 0 && length(aws_cloudwatch_event_rule.activity) == 1
    error_message = "Only EKS management events should remain when both Kubernetes rules are disabled."
  }
}

run "reject_activity_on_existing_finding_stream" {
  command = plan
  variables {
    alarm_actions = { enabled = true, topic_name = "example-findings", email_addresses = ["example@example.invalid"] }
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:independent-health"
        routes            = { existing = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:example-findings" } }
      }
    }
  }
  expect_failures = [aws_dynamodb_table.activity]
}

run "sns_with_daily_counts" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:delivery-health"
        routes = {
          security_operations = {
            topic_arn         = "arn:aws:sns:eu-central-1:111122223333:account-activity"
            severities        = ["P1", "P2"]
            digest            = true
            digest_severities = ["P3", "INFO"]
          }
        }
      }
    }
  }
  assert {
    condition = (
      length(aws_cloudwatch_event_rule.activity) == 8 &&
      length(aws_cloudwatch_event_rule.activity_digest) == 1 &&
      length(aws_cloudwatch_metric_alarm.activity) == 11 &&
      length(aws_sns_topic.activity_channel) == 0 &&
      local.activity_topics.security_operations == "arn:aws:sns:eu-central-1:111122223333:account-activity"
    )
    error_message = "SNS delivery with a daily digest should collect eight event groups, schedule one daily summary and reuse the existing topic."
  }
}

run "reject_unknown_exception_rule" {
  command = plan
  variables {
    security_activity = { configs = {
      exceptions = [{ rule = "unknown", principal = "lambda.amazonaws.com", reason = "Scheduled job" }]
    } }
  }
  expect_failures = [output.security_activity]
}

run "merge_activity_rule_fields" {
  command = plan
  variables {
    security_activity = {
      enabled = true
      configs = {
        failure_topic_arn = "arn:aws:sns:eu-central-1:111122223333:delivery-health"
        routes            = { security = { topic_arn = "arn:aws:sns:eu-central-1:111122223333:account-activity" } }
        rules = {
          access_key  = { severity = "P2", include_failures = true }
          secret_read = { enabled = false }
        }
      }
      extra_configs = { rules = { access_key = { severity = "P1" }, bucket_policy = { enabled = false } } }
    }
  }
  assert {
    condition = (
      local.activity_settings.rules.access_key.severity == "P1" &&
      local.activity_settings.rules.access_key.include_failures &&
      !contains(keys(local.activity_rules), "secret_read") &&
      !contains(keys(local.activity_rules), "bucket_policy")
    )
    error_message = "Rule overrides must preserve other fields and rules, including explicit opt-outs."
  }
}

run "reject_activity_route_override" {
  command = plan
  variables {
    security_activity = { extra_configs = { routes = {} } }
  }
  expect_failures = [var.security_activity]
}

run "reject_invalid_activity_override" {
  command = plan
  variables {
    security_activity = { extra_configs = { rules = { access_key = { enabled = "no" } } } }
  }
  expect_failures = [var.security_activity]
}
