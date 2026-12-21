resource "aws_sqs_queue" "activity" {
  count                     = var.security_activity.enabled ? 1 : 0
  name                      = "${local.activity_name}-failed"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true

  lifecycle {
    precondition {
      condition = try(
        can(regex("^arn:[a-z0-9-]+:sns:[a-z0-9-]+:[0-9]{12}:[a-zA-Z0-9_-]+$", local.activity_failure)) &&
        split(":", local.activity_failure)[1] == data.aws_partition.activity[0].partition &&
        split(":", local.activity_failure)[3] == local.activity_region &&
        split(":", local.activity_failure)[4] == local.activity_account &&
        !contains(concat(local.activity_route_names, local.activity_finding_topics), split(":", local.activity_failure)[5]),
        false
      )
      error_message = "Configure a separate regional failure_topic_arn in this account or enable alarm_actions for its existing failure topic."
    }
    # The existing failure topic shares the Teams notifier and may include email.
    precondition {
      condition = (
        (!contains(local.activity_channels, "teams") && length(var.alarm_actions.email_addresses) + length(var.alarm_actions.fallback_email_addresses) == 0) ||
        (local.activity_settings.failure_topic_arn == null ? false : local.activity_settings.failure_topic_arn != local.delivery_failure_escalation_topic_arn)
      )
      error_message = "Set a separate failure_topic_arn without email or the monitored Teams Lambda for activity delivery alarms."
    }
    precondition {
      condition     = !local.activity_forwarding || length(local.activity_patterns) > 0
      error_message = "Forwarding requires at least one selected CloudTrail rule."
    }
  }
}

resource "aws_sqs_queue_policy" "activity" {
  count     = var.security_activity.enabled ? 1 : 0
  queue_url = aws_sqs_queue.activity[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([{
      Effect    = "Deny"
      Principal = "*"
      Action    = "sqs:*"
      Resource  = aws_sqs_queue.activity[0].arn
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }], [for service, sources in {
      "events.amazonaws.com" = [for rule in local.activity_sources : rule.arn]
      "sns.amazonaws.com"    = values(local.activity_channel_topics)
      } : {
      Effect    = "Allow"
      Principal = { Service = service }
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.activity[0].arn
      Condition = { ArnEquals = { "aws:SourceArn" = sources } }
      } if length(sources) > 0]
    )
  })
}

locals {
  activity_health = merge(
    { for q in aws_sqs_queue.activity : "queue" => {
      namespace = "AWS/SQS", metric = "ApproximateNumberOfMessagesVisible", dimensions = { QueueName = q.name }
    } },
    { for key, rule in local.activity_sources : "dlq-${key}" => {
      namespace = "AWS/Events", metric = "InvocationsFailedToBeSentToDlq", dimensions = { RuleName = rule.name }
    } },
    { for key, name in merge(
      { for fn in module.activity_router : "router" => fn.lambda_function_name },
      { for key, sub in local.activity_channel_subscribers : key => sub.name }
      ) : "lambda-${key}" => {
      namespace = "AWS/Lambda", metric = "Errors", dimensions = { FunctionName = name }
    } },
    { for key, topic in aws_sns_topic.activity_channel : "sns-${key}" => {
      namespace = "AWS/SNS", metric = "NumberOfNotificationsFailed", dimensions = { TopicName = topic.name }
    } }
  )
}

resource "aws_cloudwatch_metric_alarm" "activity" {
  for_each            = local.activity_health
  alarm_name          = "${local.activity_name}-${substr(sha256(each.key), 0, 10)}-${each.value.metric}"
  alarm_description   = "Security activity delivery failed. Inspect the activity queue and service metrics."
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  dimensions          = each.value.dimensions
  statistic           = each.key == "queue" ? "Maximum" : "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [local.activity_failure]
}
