# A finding or failure topic can also have email, SMS and other subscriptions.
# Reuse only the chat functions, with an independent topic for each channel.
locals {
  activity_channels = local.activity_enabled ? setintersection(
    toset(keys(local.activity_settings.routes)), toset(["slack", "teams", "opsgenie"])
  ) : toset([])
  activity_channel_topics = { for channel, topic in aws_sns_topic.activity_channel : channel => topic.arn }

  activity_slack_names = contains(local.activity_channels, "slack") && var.alarm_actions.enabled ? module.alarm_actions[0].slack_lambda_names : {}
  # This module already has one notifier per distinct Teams webhook, even when
  # Teams follows both finding streams. Its failure topic is never published to.
  activity_teams_names = contains(local.activity_channels, "teams") && var.alarm_actions.enabled ? module.security_failure_actions[0].teams_lambda_names : {}

  activity_channel_subscribers = merge(
    { for key, name in local.activity_slack_names : "slack-${key}" => { channel = "slack", name = name } },
    { for key, name in local.activity_teams_names : "teams-${key}" => { channel = "teams", name = name } },
    { for notifier in module.activity_opsgenie : "opsgenie" => { channel = "opsgenie", name = notifier.lambda_function_name } }
  )
}

data "aws_partition" "activity_delivery" {
  count = length(local.activity_channels) > 0 ? 1 : 0
}

resource "aws_sns_topic" "activity_channel" {
  for_each = local.activity_channels

  name = "${var.name}-activity-${each.key}"

  lifecycle {
    precondition {
      condition     = each.key != "slack" || (length(var.alarm_actions.slack_webhooks) > 0 && length(local.activity_slack_names) > 0)
      error_message = "The Slack activity route requires enabled alarm_actions with at least one Slack webhook."
    }
    precondition {
      condition = each.key != "teams" || (
        length(var.alarm_actions.teams_webhooks) + length(var.finding_delivery.teams_webhooks) > 0 &&
        length(local.activity_teams_names) > 0
      )
      error_message = "The Teams activity route requires enabled alarm_actions and a Teams webhook in alarm_actions or finding_delivery."
    }
    precondition {
      condition = each.key != "opsgenie" || (
        try(length(trimspace(var.finding_delivery.opsgenie_api_key)) > 0, false) &&
        contains(["https://api.opsgenie.com", "https://api.eu.opsgenie.com"], var.finding_delivery.opsgenie_api_url)
      )
      error_message = "Opsgenie activity alerts require a finding_delivery API key and a supported Opsgenie API URL. The Security Hub legacy webhook accepts findings only."
    }
  }
}

module "activity_opsgenie" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "6.8.0"
  count   = contains(local.activity_channels, "opsgenie") ? 1 : 0

  function_name = "${local.activity_name}-opsgenie"
  description   = "Deliver sanitized AWS security activity summaries to the Opsgenie Alert API"
  runtime       = "python3.12"
  handler       = "opsgenie.lambda_handler"
  source_path = [
    "${path.module}/activity/opsgenie.py",
    "${path.module}/functions/opsgenie_notifier.py",
    "${path.module}/functions/group_alert_format.py",
  ]
  hash_extra = "activity-opsgenie"
  timeout    = 120

  environment_variables = {
    OPSGENIE_API_KEY      = sensitive(var.finding_delivery.opsgenie_api_key)
    OPSGENIE_API_URL      = var.finding_delivery.opsgenie_api_url
    OPSGENIE_ALERT_PREFIX = var.finding_delivery.opsgenie_alert_prefix
    ACTIVITY_TOPIC_ARN    = aws_sns_topic.activity_channel["opsgenie"].arn
  }

  cloudwatch_logs_retention_in_days = var.alarm_actions.log_group_retention_days
  dead_letter_target_arn            = aws_sqs_queue.activity[0].arn
  attach_dead_letter_policy         = true
}

resource "aws_lambda_permission" "activity_channel" {
  for_each = local.activity_channel_subscribers

  statement_id  = "AllowActivitySNS${substr(sha256("${var.name}-${each.key}"), 0, 16)}"
  action        = "lambda:InvokeFunction"
  function_name = each.value.name
  principal     = "sns.amazonaws.com"
  source_arn    = local.activity_channel_topics[each.value.channel]
}

resource "aws_sns_topic_subscription" "activity_channel" {
  for_each = local.activity_channel_subscribers

  topic_arn      = local.activity_channel_topics[each.value.channel]
  protocol       = "lambda"
  endpoint       = "arn:${data.aws_partition.activity_delivery[0].partition}:lambda:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:function:${each.value.name}"
  redrive_policy = jsonencode({ deadLetterTargetArn = aws_sqs_queue.activity[0].arn })

  depends_on = [aws_lambda_permission.activity_channel, aws_sqs_queue_policy.activity]
}
