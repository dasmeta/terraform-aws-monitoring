locals {
  comparison_operators = {
    gte : "GreaterThanOrEqualToThreshold",
    gt : "GreaterThanThreshold",
    lt : "LessThanThreshold",
    lte : "LessThanOrEqualToThreshold",
    ltlgtu : "LessThanLowerOrGreaterThanUpperThreshold",
    ltl : "LessThanLowerThreshold",
    gtu : "GreaterThanUpperThreshold"
  }

  statistics = {
    max : "Maximum",
    min : "Minimum",
    sum : "Sum",
    avg : "Average",
    count : "SampleCount"
  }

  client_name    = trimspace(var.client_name != null ? var.client_name : "") != "" ? var.client_name : "unknown"
  alarm_url_base = "https://${data.aws_region.project.name}.console.aws.amazon.com/cloudwatch/home?region=${data.aws_region.project.name}#alarmsV2:alarm/"

  alerts = [
    for alert in var.alerts : merge(alert, {
      alarm_description = join("\n", compact([
        try(trimspace(alert.description), "") != "" ? alert.description : "",
        "client - \"${local.client_name}\"",
        "account - \"${data.aws_caller_identity.project.account_id}\"",
        "source - \"${local.alarm_url_base}${replace(urlencode(alert.name), "+", "%20")}\""
      ]))
    })
  ]

  expression_alerts = {
    for name, alert in var.expression_alert : name => merge(alert, {
      alarm_description = join("\n", compact([
        try(trimspace(alert.description), "") != "" ? alert.description : "",
        "client - \"${local.client_name}\"",
        "account - \"${data.aws_caller_identity.project.account_id}\"",
        "source - \"${local.alarm_url_base}${replace(urlencode(name), "+", "%20")}\""
      ]))
    })
  }

  alert                = [for alert in local.alerts : alert if alert.log_based_metric != true && alert.anomaly_detection == false]
  alert_w_anomalydetec = [for alert in local.alerts : alert if alert.log_based_metric != true && alert.anomaly_detection != false]
  log_based_alert      = [for alert in local.alerts : alert if alert.log_based_metric == true]

  default_notification_actions = [
    "arn:aws:sns:${data.aws_region.project.name}:${data.aws_caller_identity.project.account_id}:${var.sns_topic}"
  ]
  alarm_actions             = var.notification_actions.alarm != null ? var.notification_actions.alarm : local.default_notification_actions
  ok_actions                = var.notification_actions.ok != null ? var.notification_actions.ok : local.default_notification_actions
  insufficient_data_actions = var.notification_actions.insufficient_data != null ? var.notification_actions.insufficient_data : local.default_notification_actions
}

module "cloudwatch_metric-alarm" {
  source  = "terraform-aws-modules/cloudwatch/aws//modules/metric-alarm"
  version = "5.7.2"

  for_each = { for alert in local.alert : "${alert.name}-${alert.source}" => alert }

  alarm_name          = each.value.name // replace(lower(each.value.name), " ", "-")
  alarm_description   = each.value.alarm_description
  comparison_operator = local.comparison_operators[each.value.equation]
  evaluation_periods  = each.value.evaluation_periods
  threshold_metric_id = each.value.anomaly_detection ? "e1" : null
  threshold           = each.value.anomaly_detection ? null : each.value.threshold
  treat_missing_data  = each.value.treat_missing_data != null ? each.value.treat_missing_data : "missing"

  metric_query = concat([
    {
      id          = "m1"
      return_data = each.value.fill_insufficient_data ? false : true

      account_id = each.value.account_id == null ? data.aws_caller_identity.project.account_id : each.value.account_id

      metric = [{
        dimensions  = each.value.filters
        metric_name = length(split("/", each.value.source)) == 3 ? split("/", each.value.source)[2] : split("/", each.value.source)[1]
        namespace   = length(split("/", each.value.source)) == 3 ? format("%s/%s", split("/", each.value.source)[0], split("/", each.value.source)[1]) : split("/", each.value.source)[0]
        period      = each.value.period
        stat        = local.statistics[each.value.statistic]
      }]
      }], each.value.fill_insufficient_data == true ? [{
      id          = "e1"
      expression  = "AVG(FILL(METRICS(), 0))"
      return_data = each.value.fill_insufficient_data ? true : false
    }] : []
  )

  alarm_actions             = var.enable_alarm_actions ? local.alarm_actions : null
  ok_actions                = var.enable_ok_actions ? local.ok_actions : null
  insufficient_data_actions = coalesce(each.value.enable_insufficient_data_actions, var.enable_insufficient_data_actions) ? local.insufficient_data_actions : null
}


# This module usage is more a hack, because anomaly detection only works on metrics
# in the same AWS account. So alerts with anomaly detection need to be created in the AWS
# account where the metrics are. This will probably lead to confusion, but a technical limitation.
module "cloudwatch_metric-alarm_with_anomalydetection" {
  source  = "terraform-aws-modules/cloudwatch/aws//modules/metric-alarm"
  version = "5.7.2"

  for_each = { for alert in local.alert_w_anomalydetec : "${alert.name}-${alert.source}" => alert }

  alarm_name          = each.value.name // replace(lower(each.value.name), " ", "-")
  alarm_description   = each.value.alarm_description
  comparison_operator = local.comparison_operators[each.value.equation]
  evaluation_periods  = 1
  threshold_metric_id = each.value.anomaly_detection ? "e1" : null
  threshold           = each.value.anomaly_detection ? null : each.value.threshold
  treat_missing_data  = each.value.treat_missing_data != null ? each.value.treat_missing_data : "missing"

  metric_query = concat([
    {
      id          = "m1"
      return_data = true

      account_id = each.value.account_id == null ? data.aws_caller_identity.project.account_id : each.value.account_id

      metric = [{
        dimensions  = each.value.filters
        metric_name = length(split("/", each.value.source)) == 3 ? split("/", each.value.source)[2] : split("/", each.value.source)[1]
        namespace   = length(split("/", each.value.source)) == 3 ? format("%s/%s", split("/", each.value.source)[0], split("/", each.value.source)[1]) : split("/", each.value.source)[0]
        period      = each.value.period
        stat        = local.statistics[each.value.statistic]
      }]
    }],
    [{
      id          = "e1"
      expression  = "ANOMALY_DETECTION_BAND(m1)"
      return_data = true
    }]
  )

  alarm_actions             = local.alarm_actions
  insufficient_data_actions = coalesce(each.value.enable_insufficient_data_actions, var.enable_insufficient_data_actions) ? local.insufficient_data_actions : null
}

module "cloudwatch_log-based-metric-alarm" {
  source  = "terraform-aws-modules/cloudwatch/aws//modules/metric-alarm"
  version = "5.7.2"

  for_each = { for alert in local.log_based_alert : "${alert.source}-${alert.name}" => alert }

  alarm_name          = each.value.name // replace(lower(each.value.name), " ", "-")
  alarm_description   = each.value.alarm_description
  comparison_operator = local.comparison_operators[each.value.equation]
  evaluation_periods  = 1
  threshold_metric_id = each.value.anomaly_detection ? "e1" : null
  threshold           = each.value.anomaly_detection ? null : each.value.threshold
  treat_missing_data  = each.value.treat_missing_data == null ? "notBreaching" : each.value.treat_missing_data

  metric_query = concat([
    {
      id          = "m1"
      return_data = true

      metric = [{
        dimensions  = each.value.filters
        metric_name = split("/", each.value.source)[1]
        namespace   = format("%s/%s", split("/", each.value.source)[0], data.aws_caller_identity.project.account_id)
        period      = each.value.period
        stat        = local.statistics[each.value.statistic]
      }]
    }],
    each.value.anomaly_detection ?
    [{
      id          = "e1"
      expression  = "ANOMALY_DETECTION_BAND(m1)"
      return_data = true
    }] : []
  )

  alarm_actions             = local.alarm_actions
  insufficient_data_actions = coalesce(each.value.enable_insufficient_data_actions, var.enable_insufficient_data_actions) ? local.insufficient_data_actions : null
}


module "external_health_check-alarms" {
  source  = "terraform-aws-modules/cloudwatch/aws//modules/metric-alarm"
  version = "5.7.2"

  for_each = {
    for alert in local.health_check_alerts :
    "${alert.source}-${alert.name}" => alert
  }

  alarm_name          = each.value.name //replace(lower(each.value.name), " ", "-")
  alarm_description   = each.value.alarm_description
  comparison_operator = local.comparison_operators[each.value.equation]
  evaluation_periods  = 1
  threshold           = each.value.threshold
  treat_missing_data  = each.value.treat_missing_data != null ? each.value.treat_missing_data : "missing"
  dimensions          = each.value.filters
  metric_name         = length(split("/", each.value.source)) == 3 ? split("/", each.value.source)[2] : split("/", each.value.source)[1]
  namespace           = length(split("/", each.value.source)) == 3 ? format("%s/%s", split("/", each.value.source)[0], split("/", each.value.source)[1]) : split("/", each.value.source)[0]
  period              = each.value.period
  statistic           = local.statistics[each.value.statistic]

  alarm_actions             = local.alarm_actions
  ok_actions                = local.ok_actions
  insufficient_data_actions = local.insufficient_data_actions
}

module "cloudwatch_expression-alarm" {
  source  = "terraform-aws-modules/cloudwatch/aws//modules/metric-alarm"
  version = "5.7.2"

  for_each = local.expression_alerts

  alarm_name          = each.key
  alarm_description   = each.value.alarm_description
  comparison_operator = local.comparison_operators[each.value.equation]
  threshold           = each.value.threshold
  evaluation_periods  = 1

  metric_query = each.value.metrics

  alarm_actions             = var.enable_alarm_actions ? local.alarm_actions : null
  ok_actions                = var.enable_ok_actions ? local.ok_actions : null
  insufficient_data_actions = var.enable_insufficient_data_actions ? local.insufficient_data_actions : null
}
