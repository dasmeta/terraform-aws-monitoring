module "alerts" {
  source = "../../"

  notification_actions = {
    alarm             = [var.support_topic_arn, var.incident_topic_arn]
    ok                = [var.support_topic_arn, var.incident_topic_arn]
    insufficient_data = [var.support_topic_arn]
  }

  alerts = [{
    name               = "example-tunnel-down"
    source             = "AWS/VPN/TunnelState"
    filters            = { TunnelIpAddress = "192.0.2.10" }
    statistic          = "min"
    equation           = "lt"
    threshold          = 1
    period             = 60
    evaluation_periods = 3
  }]
}
