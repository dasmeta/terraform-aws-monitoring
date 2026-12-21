locals {
  activity_catalog = jsondecode(file("${path.module}/activity/rules.json"))
  # Use the same resolved rule settings for EventBridge and the Lambda.
  activity_rule_overrides = try(var.security_activity.extra_configs.rules, {})
  activity_settings = merge(var.security_activity.configs, {
    rules = {
      for id in setunion(keys(var.security_activity.configs.rules), keys(local.activity_rule_overrides)) :
      id => merge(try(var.security_activity.configs.rules[id], {}), try(local.activity_rule_overrides[id], {}))
    }
  })

  activity_forwarding = var.security_activity.enabled && local.activity_settings.forward_to_bus_arn != null
  activity_enabled    = var.security_activity.enabled && !local.activity_forwarding
  activity_name       = "${substr(var.name, 0, 22)}-${substr(sha256("${var.name}-${local.activity_region}"), 0, 8)}-activity"
  activity_account    = data.aws_caller_identity.current.account_id
  activity_region     = data.aws_region.current.name
  activity_regions    = setunion(local.activity_settings.source_regions, [local.activity_region])
  activity_failure    = local.activity_settings.failure_topic_arn != null ? local.activity_settings.failure_topic_arn : local.delivery_failure_escalation_topic_arn
  activity_topics     = merge(local.activity_channel_topics, { for key, route in local.activity_settings.routes : key => route.topic_arn if route.topic_arn != null })
  # Check names before creating any topic. SNS creation is idempotent by name.
  activity_finding_topics = var.alarm_actions.enabled ? [
    local.sns_topic_name, "fallback-${local.sns_topic_name}", "${var.name}-high-severity-findings"
  ] : []
  activity_reserved_topics = concat(local.activity_finding_topics, var.alarm_actions.enabled ? ["${var.name}-delivery-failures-alerts"] : [])
  activity_route_names = [for channel, route in local.activity_settings.routes :
    route.topic_arn == null ? "${var.name}-activity-${channel}" : split(":", route.topic_arn)[5]
  ]
  activity_digest = local.activity_enabled && anytrue([for r in local.activity_settings.routes : r.digest])
  activity_rules = { for name, rule in local.activity_catalog : name => rule
    if var.security_activity.enabled && contains(local.activity_settings.categories, rule.category) &&
    try(local.activity_settings.rules[name].enabled, !try(rule.opt_in, false))
  }

  # Group filters by service category and read-only requirements. The same
  # event can still match multiple rules, so the router keys on CloudTrail ID.
  activity_groups = { for name, rule in local.activity_rules :
    "${contains(["identity_center", "iam_policy"], name) ? "permissions" : rule.category}-${rule.read_only ? "all" : "write"}" => rule.pattern...
    if rule.pattern != null
  }

  # EventBridge requires two or more alternatives inside $or.
  activity_patterns = { for name, patterns in local.activity_groups :
    name => distinct([for p in patterns : jsonencode(p)])
  }
  activity_event_patterns = { for key, patterns in local.activity_patterns :
    key => jsonencode(merge({
      account = [local.activity_account]
      region  = sort(tolist(local.activity_regions))
      }, jsondecode(length(patterns) == 1 ? patterns[0] : jsonencode({
        "$or" = [for pattern in patterns : jsondecode(pattern)]
      }))
    ))
  }
  activity_audit_enabled = local.activity_enabled && anytrue([for rule in local.activity_rules : rule.pattern == null])
  activity_config = base64gzip(jsonencode(merge(local.activity_settings, {
    exceptions = [for entry in local.activity_settings.exceptions : { rule = entry.rule, principal = entry.principal }]
    account    = local.activity_account
    regions    = local.activity_regions
    topics     = local.activity_topics
    region     = local.activity_region
    name       = local.activity_name
  })))
}

resource "aws_dynamodb_table" "activity" {
  count        = local.activity_enabled ? 1 : 0
  name         = local.activity_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"
  range_key    = "sk"

  attribute {
    name = "pk"
    type = "S"
  }
  attribute {
    name = "sk"
    type = "S"
  }
  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }
  server_side_encryption {
    enabled = true
  }

  lifecycle {
    precondition {
      condition     = length(local.activity_config) < 3900
      error_message = "The compressed activity configuration exceeds Lambda's environment limit. Reduce the number of routes, exceptions or rule overrides."
    }
    precondition {
      condition = length(local.activity_patterns) > 0 || (
        length(local.activity_settings.eks_audit_log_groups) > 0 &&
        anytrue([for rule in local.activity_rules : rule.pattern == null])
      )
      error_message = "Enable at least one activity event source."
    }
    precondition {
      condition = (
        alltrue([for arn in values(local.activity_topics) :
          startswith(arn, "arn:${data.aws_partition.activity[0].partition}:sns:${local.activity_region}:${local.activity_account}:")
        ]) &&
        length(distinct(local.activity_route_names)) == length(local.activity_route_names) &&
        length(setintersection(local.activity_route_names, local.activity_reserved_topics)) == 0
      )
      error_message = "Each destination needs a distinct regional SNS topic in this account, separate from finding and failure channels."
    }
  }
}

module "activity_router" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "6.8.0"
  count   = local.activity_enabled ? 1 : 0

  function_name = local.activity_name
  description   = "Classify selected account activity and send redacted alerts"
  runtime       = "python3.12"
  handler       = "handler.lambda_handler"
  source_path   = [for name in ["handler.py", "detection.py", "rules.json"] : "${path.module}/activity/${name}"]
  hash_extra    = "security-activity"
  timeout       = 90
  memory_size   = 256

  environment_variables = {
    ACTIVITY_CONFIG = local.activity_config
    ACTIVITY_TABLE  = aws_dynamodb_table.activity[0].name
  }
  cloudwatch_logs_retention_in_days = var.alarm_actions.log_group_retention_days
  dead_letter_target_arn            = aws_sqs_queue.activity[0].arn
  attach_dead_letter_policy         = true
  attach_policy_json                = true
  policy_json = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["dynamodb:GetItem", "dynamodb:Query", "dynamodb:UpdateItem", "dynamodb:PutItem"]
      Resource = aws_dynamodb_table.activity[0].arn
      }, {
      Effect   = "Allow"
      Action   = ["sns:Publish"]
      Resource = values(local.activity_topics)
    }]
  })
}

resource "aws_cloudwatch_event_rule" "activity" {
  for_each = local.activity_event_patterns

  name          = "${local.activity_name}-${each.key}"
  event_pattern = each.value
  state         = endswith(each.key, "-all") ? "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS" : "ENABLED"

  lifecycle {
    precondition {
      condition     = length(each.value) <= 2048
      error_message = "The activity pattern exceeds the default EventBridge quota of 2048 characters. Reduce source_regions or narrow the selected rules."
    }
    precondition {
      condition     = !local.activity_forwarding || (try(split(":", local.activity_settings.forward_to_bus_arn)[1] == data.aws_partition.activity[0].partition && split(":", local.activity_settings.forward_to_bus_arn)[4] == local.activity_account && split(":", local.activity_settings.forward_to_bus_arn)[3] != local.activity_region, false))
      error_message = "Forward only to a different region in the same AWS account."
    }
  }
}

resource "aws_cloudwatch_event_rule" "activity_digest" {
  count               = local.activity_digest ? 1 : 0
  name                = "${local.activity_name}-daily"
  schedule_expression = "cron(0 ${local.activity_settings.digest_hour_utc} * * ? *)"
}

locals {
  activity_sources = merge(aws_cloudwatch_event_rule.activity, { for rule in aws_cloudwatch_event_rule.activity_digest : "daily" => rule })
}

resource "aws_lambda_permission" "activity_events" {
  for_each      = { for key, rule in local.activity_sources : key => rule if local.activity_enabled }
  statement_id  = "AllowActivity-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = module.activity_router[0].lambda_function_name
  principal     = "events.amazonaws.com"
  source_arn    = each.value.arn
}

resource "aws_cloudwatch_event_target" "activity" {
  for_each  = local.activity_sources
  rule      = each.value.name
  target_id = "security-activity"
  arn       = local.activity_forwarding ? local.activity_settings.forward_to_bus_arn : module.activity_router[0].lambda_function_arn
  role_arn  = local.activity_forwarding ? aws_iam_role.activity_forward[0].arn : null

  retry_policy {
    maximum_event_age_in_seconds = 86400
    maximum_retry_attempts       = 185
  }
  dead_letter_config {
    arn = aws_sqs_queue.activity[0].arn
  }
  depends_on = [aws_lambda_permission.activity_events, aws_sqs_queue_policy.activity, aws_iam_role_policy.activity_forward, aws_sns_topic_subscription.activity_channel]
}

resource "aws_iam_role" "activity_forward" {
  count = local.activity_forwarding ? 1 : 0
  name  = substr("${local.activity_name}-${local.activity_region}", 0, 64)
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { ArnEquals = { "aws:SourceArn" = [for rule in aws_cloudwatch_event_rule.activity : rule.arn] } }
    }]
  })
}

resource "aws_iam_role_policy" "activity_forward" {
  count = local.activity_forwarding ? 1 : 0
  role  = aws_iam_role.activity_forward[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "events:PutEvents"
      Resource = local.activity_settings.forward_to_bus_arn
    }]
  })
}

data "aws_partition" "activity" {
  count = var.security_activity.enabled ? 1 : 0
}

resource "aws_lambda_permission" "activity_audit" {
  for_each = local.activity_audit_enabled ? local.activity_settings.eks_audit_log_groups : toset([])

  statement_id   = "AllowAudit-${substr(sha256(each.key), 0, 16)}"
  action         = "lambda:InvokeFunction"
  function_name  = module.activity_router[0].lambda_function_name
  principal      = "logs.${data.aws_partition.activity[0].dns_suffix}"
  source_account = local.activity_account
  source_arn     = "arn:${data.aws_partition.activity[0].partition}:logs:${local.activity_region}:${local.activity_account}:log-group:${each.key}:*"
}

resource "aws_cloudwatch_log_subscription_filter" "activity" {
  for_each = aws_lambda_permission.activity_audit

  name            = local.activity_name
  log_group_name  = each.key
  destination_arn = module.activity_router[0].lambda_function_arn
  filter_pattern  = "{ ($.stage = \"ResponseComplete\") && (($.verb = \"create\") || ($.verb = \"patch\") || ($.verb = \"update\") || ($.verb = \"delete\") || ($.verb = \"deletecollection\")) && ((($.objectRef.resource = \"configmaps\") && ($.objectRef.namespace = \"kube-system\")) || ($.objectRef.apiGroup = \"rbac.authorization.k8s.io\")) }"

  depends_on = [aws_sns_topic_subscription.activity_channel]
}
